// Claude on the glasses. Shows your Claude Code conversations live (even with the terminal closed) by reading
// the files Claude Code writes (%USERPROFILE%\.claude\projects\<project>\<session>.jsonl), and sends a prompt into
// a conversation with `claude -p --resume <session>` (it continues the SAME file; tested 2026-11-27).
// Permission mode = bypassPermissions, the same as Taki's terminal (his choice, 2026-11-27).
// The prompt goes in through stdin, so nothing in it can be mistaken for a command-line option.
using System.Collections.Concurrent;
using System.Diagnostics;
using System.Text;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace GhostPC;

public sealed record ClaudeMessage(string Role, string Text);

public static class ClaudeModule
{
    static readonly string Projects = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".claude", "projects");

    /// What we know about one session file; only the bytes added since last time are read.
    sealed class Session
    {
        public string Path = "";
        public long Offset;
        public string Pending = "";
        public List<ClaudeMessage> Messages = new();
        public string? Title;
        public string? FirstPrompt;
        public string? Cwd;
    }

    static readonly ConcurrentDictionary<string, Session> Cache = new();
    static readonly ConcurrentDictionary<string, Process> Running = new();
    static readonly ConcurrentDictionary<string, string> LastError = new();
    /// New conversations started from the glasses: session id → folder. The file appears with the first prompt.
    static readonly ConcurrentDictionary<string, string> NewSessions = new();

    /// Start a new conversation in a folder (the glasses' "START CLAUDE HERE"). Nothing runs until the first prompt.
    public static object New(string cwd)
    {
        if (string.IsNullOrWhiteSpace(cwd) || !Directory.Exists(cwd)) return new { error = "That folder doesn't exist." };
        var id = Guid.NewGuid().ToString();
        NewSessions[id] = cwd;
        return new { id, cwd, folder = System.IO.Path.GetFileName(cwd.TrimEnd('\\', '/')), trusted = Trusted(cwd) };
    }

    /// Has Claude Code's "Do you trust the files in this folder?" been answered yes for this folder (or a parent)?
    /// Read from %USERPROFILE%\.claude.json (projects → hasTrustDialogAccepted). Ghost never writes that file.
    public static bool Trusted(string cwd)
    {
        try
        {
            var file = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".claude.json");
            using var fs = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            var root = JsonNode.Parse(fs);
            var projects = root?["projects"]?.AsObject();
            if (projects == null) return false;
            string Norm(string p) => p.Replace('\\', '/').TrimEnd('/').ToLowerInvariant();
            var want = Norm(cwd);
            foreach (var (path, value) in projects)
            {
                if (value?["hasTrustDialogAccepted"]?.GetValue<bool>() != true) continue;
                var p = Norm(path);
                if (want == p || want.StartsWith(p + "/")) return true;
            }
        }
        catch { }
        return false;
    }

    public static string Status() => Directory.Exists(Projects) ? "live" : "no Claude Code on this PC";

    static IEnumerable<FileInfo> SessionFiles() =>
        Directory.Exists(Projects)
            ? new DirectoryInfo(Projects).EnumerateDirectories().SelectMany(d => d.EnumerateFiles("*.jsonl"))
            : Enumerable.Empty<FileInfo>();

    static FileInfo? FindFile(string id) => SessionFiles().FirstOrDefault(f => System.IO.Path.GetFileNameWithoutExtension(f.Name) == id);

    /// The newest conversations (last 7 days), newest first.
    public static List<object> Sessions()
    {
        var list = new List<object>();
        foreach (var f in SessionFiles().Where(f => DateTime.Now - f.LastWriteTime < TimeSpan.FromDays(7))
                     .OrderByDescending(f => f.LastWriteTime).Take(10))
        {
            var id = System.IO.Path.GetFileNameWithoutExtension(f.Name);
            var s = Load(id, f);
            if (s.Messages.Count == 0) continue;
            list.Add(new
            {
                id,
                title = s.Title ?? s.FirstPrompt ?? "(no title)",
                project = s.Cwd != null ? System.IO.Path.GetFileName(s.Cwd.TrimEnd('\\', '/')) : f.Directory?.Name,
                updated = f.LastWriteTime.ToString("yyyy-MM-dd HH:mm"),
                busy = Busy(id, f),
                count = s.Messages.Count,
            });
        }
        return list;
    }

    /// Messages from index `since` on (the phone keeps the earlier ones). count = total.
    public static object Messages(string id, int since)
    {
        var f = FindFile(id);
        if (f == null && NewSessions.ContainsKey(id))   // a new conversation before its first answer
            return new
            {
                id, title = (string?)null, count = 0, messages = new List<object>(), busy = Running.ContainsKey(id),
                running = Running.ContainsKey(id), error = LastError.TryGetValue(id, out var e0) ? e0 : null,
            };
        if (f == null) return new { error = "No such conversation." };
        var s = Load(id, f);
        since = Math.Clamp(since, 0, s.Messages.Count);
        return new
        {
            id, title = s.Title ?? s.FirstPrompt, count = s.Messages.Count,
            messages = s.Messages.Skip(since).Select(m => new { role = m.Role, text = m.Text }).ToList(),
            busy = Busy(id, f), running = Running.ContainsKey(id),
            error = LastError.TryGetValue(id, out var e) ? e : null,
        };
    }

    /// Busy = Ghost runs Claude on it right now, or the file changed in the last 10 s (the terminal is working).
    static bool Busy(string id, FileInfo f) =>
        Running.ContainsKey(id) || DateTime.Now - f.LastWriteTime < TimeSpan.FromSeconds(10);

    /// Send a prompt into a conversation. Returns an error text, or null when it started.
    public static string? Send(string id, string text)
    {
        text = text.Trim();
        if (text.Length == 0) return "Empty prompt.";
        var f = FindFile(id);
        if (Running.ContainsKey(id)) return "Claude is still answering the last prompt.";
        bool isNew = f == null && NewSessions.ContainsKey(id);
        if (f == null && !isNew) return "No such conversation.";
        if (f != null && DateTime.Now - f.LastWriteTime < TimeSpan.FromSeconds(10))
            return "Claude is busy in the terminal right now. Wait until it's done.";
        var exe = FindClaude();
        if (exe == null) return "Claude Code isn't installed for this Windows user (no claude.cmd).";
        string cwd;
        if (isNew) cwd = NewSessions[id];
        else
        {
            var s = Load(id, f!);
            cwd = s.Cwd != null && Directory.Exists(s.Cwd) ? s.Cwd : Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        }

        var psi = new ProcessStartInfo
        {
            FileName = exe,
            WorkingDirectory = cwd,
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8,
        };
        // A new conversation: `claude --dangerously-skip-permissions` in that folder with our id; else continue it.
        var args = isNew
            ? new[] { "-p", "--session-id", id, "--dangerously-skip-permissions", "--output-format", "json" }
            : new[] { "-p", "--resume", id, "--permission-mode", "bypassPermissions", "--output-format", "json" };
        foreach (var a in args) psi.ArgumentList.Add(a);
        // Use the claude.ai login, like the terminal: an ANTHROPIC_API_KEY variable would win over it (Taki's Windows
        // user has an old, rejected one: "Invalid API key", 2026-11-27). Variables of a parent Claude Code session
        // (CLAUDECODE, CLAUDE_CODE_*, CLAUDE_PID...) must not leak in either.
        foreach (var k in psi.Environment.Keys.ToList())
            if (k == "ANTHROPIC_API_KEY" || k.StartsWith("CLAUDE", StringComparison.OrdinalIgnoreCase)) psi.Environment.Remove(k);

        LastError.TryRemove(id, out _);
        Process p;
        try { p = Process.Start(psi)!; }
        catch (Exception e) { return "Couldn't start Claude: " + e.Message; }
        Running[id] = p;
        p.StandardInput.Write(text);
        p.StandardInput.Close();
        var errTask = p.StandardError.ReadToEndAsync();
        var outTask = p.StandardOutput.ReadToEndAsync();
        _ = Task.Run(async () =>
        {
            try
            {
                await p.WaitForExitAsync();
                var output = await outTask;
                var err = await errTask;
                try
                {
                    var r = JsonNode.Parse(output);
                    if (r?["is_error"]?.GetValue<bool>() == true) LastError[id] = (string?)r["result"] ?? "Claude reported an error.";
                }
                catch
                {
                    if (p.ExitCode != 0) LastError[id] = Short(err.Length > 0 ? err : output, 200);
                }
            }
            finally { Running.TryRemove(id, out _); }
        });
        return null;
    }

    static string? FindClaude()
    {
        var npm = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "npm", "claude.cmd");
        if (File.Exists(npm)) return npm;
        foreach (var dir in (Environment.GetEnvironmentVariable("PATH") ?? "").Split(';'))
        {
            foreach (var name in new[] { "claude.exe", "claude.cmd" })
            {
                try { var p = System.IO.Path.Combine(dir.Trim(), name); if (File.Exists(p)) return p; } catch { }
            }
        }
        return null;
    }

    static Session Load(string id, FileInfo f)
    {
        var s = Cache.GetOrAdd(id, _ => new Session { Path = f.FullName });
        lock (s)
        {
            if (f.Length < s.Offset) { s.Offset = 0; s.Pending = ""; s.Messages.Clear(); }   // file replaced
            if (f.Length == s.Offset) return s;
            using var fs = new FileStream(f.FullName, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            fs.Seek(s.Offset, SeekOrigin.Begin);
            var bytes = new byte[f.Length - s.Offset];
            int read = 0;
            while (read < bytes.Length) { int n = fs.Read(bytes, read, bytes.Length - read); if (n <= 0) break; read += n; }
            s.Offset += read;
            var chunk = s.Pending + Encoding.UTF8.GetString(bytes, 0, read);
            var lines = chunk.Split('\n');
            s.Pending = lines[^1];   // an unfinished last line: next time
            for (int i = 0; i < lines.Length - 1; i++) Parse(s, lines[i]);
            return s;
        }
    }

    static readonly Regex Tags = new(@"<(system-reminder|local-command-caveat|command-message|command-args|local-command-stdout)>.*?</\1>", RegexOptions.Singleline);

    static void Parse(Session s, string line)
    {
        if (line.Length < 2) return;
        JsonNode? d;
        try { d = JsonNode.Parse(line); } catch { return; }
        if (d == null) return;
        var type = (string?)d["type"];
        if (type == "ai-title") { s.Title = (string?)d["aiTitle"] ?? s.Title; return; }
        if (type != "user" && type != "assistant") return;
        if (d["isSidechain"]?.GetValue<bool>() == true || d["isMeta"]?.GetValue<bool>() == true) return;
        s.Cwd ??= (string?)d["cwd"];
        var content = d["message"]?["content"];
        if (type == "user")
        {
            // Tool OUTPUT comes back as "tool_result" blocks inside a user message: show it (last lines).
            if (content is JsonArray blocks)
            {
                foreach (var r in blocks.Where(x => (string?)x?["type"] == "tool_result"))
                {
                    var rc = r?["content"];
                    string output = rc is JsonValue ? (string?)rc ?? "" : string.Join("\n", (rc?.AsArray() ?? new JsonArray())
                        .Where(x => (string?)x?["type"] == "text").Select(x => (string?)x?["text"] ?? ""));
                    output = Tags.Replace(output, "").TrimEnd();
                    if (output.Length == 0) output = "(no output)";
                    var lines = output.Replace("\r", "").Split('\n');
                    if (lines.Length > 15) output = $"... ({lines.Length - 15} more lines above)\n" + string.Join("\n", lines[^15..]);
                    if (output.Length > 1500) output = "..." + output[^1500..];
                    bool failed = r?["is_error"]?.GetValue<bool>() == true;
                    s.Messages.Add(new ClaudeMessage("result", (failed ? "✗ " : "") + output));
                }
            }
            string text;
            if (content is JsonValue) text = (string?)content ?? "";
            else text = string.Join("\n", (content?.AsArray() ?? new JsonArray())
                .Where(x => (string?)x?["type"] == "text").Select(x => (string?)x?["text"] ?? ""));
            text = Tags.Replace(text, "").Trim();
            if (text.Length == 0 || text.StartsWith("<")) return;   // notifications, slash-command wrappers
            s.FirstPrompt ??= Short(text, 60);
            s.Messages.Add(new ClaudeMessage("user", text));
            return;
        }
        foreach (var blk in content?.AsArray() ?? new JsonArray())
        {
            var bt = (string?)blk?["type"];
            if (bt == "text")
            {
                var t = ((string?)blk?["text"] ?? "").Trim();
                if (t.Length > 0) s.Messages.Add(new ClaudeMessage("assistant", t));
            }
            else if (bt == "tool_use")
            {
                // The whole step, like the terminal shows it: what it does + the exact command / file.
                var name = (string?)blk?["name"] ?? "tool";
                var input = blk?["input"];
                var desc = (string?)input?["description"];
                var cmd = (string?)input?["command"];
                var detail = cmd != null ? "$ " + cmd
                    : (string?)input?["file_path"] ?? (string?)input?["path"] ?? (string?)input?["pattern"]
                      ?? (string?)input?["url"] ?? (string?)input?["query"] ?? (string?)input?["prompt"] ?? "";
                var text = "▸ " + name + (desc != null ? ": " + desc : "") + (detail.Length > 0 ? "\n" + Short(detail, 600) : "");
                s.Messages.Add(new ClaudeMessage("tool", text));
            }
        }
    }

    static string Short(string s, int n) => s.Length <= n ? s : s[..n] + "...";
}
