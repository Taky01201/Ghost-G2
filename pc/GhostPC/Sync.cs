// Documents, ChatGPT and To-do on the PC (0.10.0, Taki: "can't you make it that I can do the same from PC? Upload
// files, talk to the same ChatGPT..."). The iPhone stays the owner of the data (and the only place with the OpenAI
// key): it sends Ghost PC a copy whenever something changes (POST /sync/state), and picks up what was done on the PC
// as commands (/hello says pending > 0 → GET /sync/commands → it runs them → POST /sync/done). In memory only.
using System.Text.Json.Nodes;

namespace GhostPC;

public sealed record SyncDoc(string Id, string Name, int Chars, DateTime Added);
public sealed record SyncTurn(string Role, string Content, List<string> Files, int Images);
public sealed record SyncConvo(string Id, string Title, DateTime Updated, bool Pending, string Error, List<SyncTurn> Turns);
public sealed record SyncTodo(string Id, string Text, bool Done);
public sealed record SyncCommand(string Id, string Type, string Label, JsonObject Body, DateTime Created);

public static class PhoneSync
{
    static readonly object Gate = new();
    static readonly List<SyncCommand> Queue = new();
    static int next;

    public static List<SyncDoc> Docs { get; private set; } = new();
    public static List<SyncConvo> Convos { get; private set; } = new();
    public static List<SyncTodo> Todos { get; private set; } = new();
    /// When the iPhone last sent its state (local time), and from which phone.
    public static DateTime Updated { get; private set; }
    public static string From { get; private set; } = "";
    /// Bumped on every state; pages rebuild their lists only when it changes.
    public static int Version { get; private set; }
    public static string? LastError { get; private set; }

    public static int Pending { get { lock (Gate) return Queue.Count; } }
    public static List<SyncCommand> PendingCommands() { lock (Gate) return Queue.ToList(); }

    /// Shown on the pages: "iPhone synced 4 s ago" / "waiting for the iPhone".
    public static string StatusLine()
    {
        var p = Pending;
        var tail = p > 0 ? $" · {p} waiting for the iPhone" : "";
        if (Updated == default) return "Waiting for the iPhone: open GhostProject on it (Tailscale on)." + tail;
        var ago = DateTime.Now - Updated;
        return $"From {From}, synced {(ago.TotalSeconds < 90 ? $"{(int)ago.TotalSeconds} s" : $"{(int)ago.TotalMinutes} min")} ago{tail}";
    }

    public static string Enqueue(string type, string label, JsonObject body)
    {
        lock (Gate)
        {
            var id = $"c{++next}-{DateTime.Now:HHmmss}";
            body["id"] = id;
            body["type"] = type;
            Queue.Add(new SyncCommand(id, type, label, body, DateTime.Now));
            Activity.Add($"→ iPhone: {label}");
            return id;
        }
    }

    public static JsonObject Commands()
    {
        var arr = new JsonArray();
        lock (Gate) foreach (var c in Queue) arr.Add(JsonNode.Parse(c.Body.ToJsonString()));
        return new JsonObject { ["commands"] = arr };
    }

    public static void Done(JsonNode? body)
    {
        var ids = body?["ids"]?.AsArray().Select(x => (string?)x).Where(x => x != null).ToHashSet() ?? new HashSet<string?>();
        lock (Gate)
        {
            foreach (var c in Queue.Where(c => ids.Contains(c.Id)).ToList())
            {
                var err = (string?)body?["errors"]?[c.Id];
                Activity.Add(err == null ? $"iPhone did: {c.Label}" : $"iPhone couldn't: {c.Label}: {err}");
                if (err != null) LastError = $"{c.Label}: {err}";
                Queue.Remove(c);
            }
        }
    }

    public static void SetState(JsonNode? root, string from)
    {
        static DateTime D(JsonNode? n) => DateTime.TryParse((string?)n, out var t) ? t.ToLocalTime() : default;
        static string S(JsonNode? n) => (string?)n ?? "";
        static int I(JsonNode? n) { try { return n?.GetValue<int>() ?? 0; } catch { return 0; } }
        static bool B(JsonNode? n) { try { return n?.GetValue<bool>() ?? false; } catch { return false; } }

        var docs = (root?["docs"]?.AsArray() ?? new JsonArray())
            .Select(d => new SyncDoc(S(d?["id"]), S(d?["name"]), I(d?["chars"]), D(d?["added"]))).ToList();
        var convos = (root?["convos"]?.AsArray() ?? new JsonArray()).Select(c => new SyncConvo(
            S(c?["id"]), S(c?["title"]), D(c?["updated"]), B(c?["pending"]), S(c?["error"]),
            (c?["turns"]?.AsArray() ?? new JsonArray()).Select(t => new SyncTurn(S(t?["role"]), S(t?["content"]),
                (t?["files"]?.AsArray() ?? new JsonArray()).Select(f => (string?)f ?? "").ToList(), I(t?["images"]))).ToList())).ToList();
        var todos = (root?["todos"]?.AsArray() ?? new JsonArray())
            .Select(t => new SyncTodo(S(t?["id"]), S(t?["text"]), B(t?["done"]))).ToList();
        lock (Gate)
        {
            if (Updated == default) Activity.Add($"iPhone sync: {docs.Count} documents, {convos.Count} chats, {todos.Count} to-dos");
            Docs = docs;
            Convos = convos;
            Todos = todos;
            Updated = DateTime.Now;
            From = from;
            Version++;
        }
    }
}
