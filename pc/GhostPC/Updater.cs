// Self-update from GitHub (Taki, 2026-11-29: "if I update on the laptop, the PC should get it").
// 20 s after start and then every 6 hours (or "Check for updates now"): git fetch in the repo this exe was built from.
// New commits + no local edits → git pull --ff-only. If pc/GhostPC changed, a small script waits for Ghost PC to
// quit, runs dotnet build, and starts it again. Never touches a working copy with local edits or local commits.
// Log: %APPDATA%\GhostPC\update.log
using System.Diagnostics;

namespace GhostPC;

static class Updater
{
    public static string Status { get; private set; } = "Updates: not checked yet.";
    static readonly string Dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "GhostPC");
    static readonly string LogPath = Path.Combine(Dir, "update.log");
    static readonly SemaphoreSlim busy = new(1, 1);
    static Action? quit;

    /// `quitForRestart` closes Ghost PC (called on the UI thread) so the update script can rebuild and restart it.
    public static void Start(Action quitForRestart)
    {
        quit = quitForRestart;
        Task.Run(async () =>
        {
            await Task.Delay(TimeSpan.FromSeconds(20));
            while (true)
            {
                await CheckAsync();
                await Task.Delay(TimeSpan.FromHours(6));
            }
        });
    }

    public static void CheckNow() => Task.Run(CheckAsync);

    static async Task CheckAsync()
    {
        if (!await busy.WaitAsync(0)) return;
        try { Check(); }
        catch (Exception e) { Set("Update check failed: " + e.Message); }
        finally { busy.Release(); }
    }

    static void Check()
    {
        var repo = FindRepo();
        if (repo == null) { Set("Updates: this copy isn't inside the git repo, update by hand."); return; }
        Set("Updates: checking GitHub...");
        var fetch = Git(repo, "fetch", "--quiet", "origin");
        if (fetch.code != 0) { Set("Updates: can't reach GitHub (internet / GitHub login?)."); Log("fetch: " + fetch.output); return; }
        var head = Git(repo, "rev-parse", "HEAD").output.Trim();
        var up = Git(repo, "rev-parse", "@{u}");
        if (up.code != 0) { Set("Updates: this branch has no GitHub branch to follow."); return; }
        var upstream = up.output.Trim();
        var shortUp = upstream[..Math.Min(7, upstream.Length)];
        if (head == upstream) { Set($"Up to date ({shortUp}), checked {DateTime.Now:HH:mm}."); return; }
        if (Git(repo, "merge-base", "--is-ancestor", "HEAD", "@{u}").code != 0)
        { Set("Updates: this PC has its own commits, not updating."); return; }
        if (Git(repo, "status", "--porcelain", "--untracked-files=no").output.Trim().Length > 0)
        { Set("Updates: files edited on this PC, not updating (commit or undo them first)."); return; }
        var changed = Git(repo, "diff", "--name-only", "HEAD", "@{u}", "--", "pc/GhostPC").output.Trim();
        var pull = Git(repo, "pull", "--ff-only", "--quiet");
        if (pull.code != 0) { Set("Updates: git pull failed (see update.log)."); Log("pull: " + pull.output); return; }
        Log($"pulled {head[..7]} → {shortUp}; Ghost PC files changed: {(changed.Length > 0 ? changed.Replace('\n', ' ') : "none")}");
        if (changed.Length == 0) { Set($"Code updated to {shortUp} (no Ghost PC change), {DateTime.Now:HH:mm}."); return; }

        var project = Path.Combine(repo, "pc", "GhostPC");
        var exe = Application.ExecutablePath;
        if (!exe.StartsWith(Path.Combine(project, "bin"), StringComparison.OrdinalIgnoreCase))
        { Set($"Code updated to {shortUp}. This Ghost PC runs from another folder: rebuild it by hand."); return; }
        Set($"Updating to {shortUp}: Ghost PC restarts in a few seconds...");
        RestartWithBuild(project, exe);
    }

    static void RestartWithBuild(string project, string exe)
    {
        Directory.CreateDirectory(Dir);
        var pid = Environment.ProcessId;
        var script = Path.Combine(Dir, "update.cmd");
        File.WriteAllText(script, $"""
            @echo off
            rem Written by Ghost PC's updater: wait for Ghost PC to quit, rebuild it, start it again.
            :wait
            tasklist /FI "PID eq {pid}" | find "{pid}" >nul && (timeout /t 1 /nobreak >nul & goto wait)
            cd /d "{project}"
            echo [%date% %time%] dotnet build >> "{LogPath}"
            dotnet build -c Release >> "{LogPath}" 2>&1
            echo [%date% %time%] build exit %errorlevel%, starting Ghost PC >> "{LogPath}"
            start "" "{exe}"
            """);
        Process.Start(new ProcessStartInfo("cmd.exe", $"/c \"{script}\"")
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            WorkingDirectory = Dir,
        });
        quit?.Invoke();
    }

    /// The repo = the first folder above this exe that has a .git folder.
    static string? FindRepo()
    {
        var d = new DirectoryInfo(AppContext.BaseDirectory);
        while (d != null)
        {
            if (Directory.Exists(Path.Combine(d.FullName, ".git"))) return d.FullName;
            d = d.Parent;
        }
        return null;
    }

    static (int code, string output) Git(string repo, params string[] args)
    {
        var psi = new ProcessStartInfo("git")
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
        };
        psi.ArgumentList.Add("-C");
        psi.ArgumentList.Add(repo);
        foreach (var a in args) psi.ArgumentList.Add(a);
        psi.Environment["GIT_TERMINAL_PROMPT"] = "0";   // never hang on a password prompt in the background
        psi.Environment["GCM_INTERACTIVE"] = "never";
        using var p = Process.Start(psi) ?? throw new Exception("git not found");
        var outTask = p.StandardOutput.ReadToEndAsync();
        var errTask = p.StandardError.ReadToEndAsync();
        if (!p.WaitForExit(120_000)) { try { p.Kill(); } catch { } return (-1, "git timed out"); }
        return (p.ExitCode, outTask.Result + errTask.Result);
    }

    static void Set(string s)
    {
        Status = s;
        Log(s);
        Activity.Add("update: " + s);
    }

    static void Log(string s)
    {
        try
        {
            Directory.CreateDirectory(Dir);
            File.AppendAllText(LogPath, $"[{DateTime.Now:yyyy-MM-dd HH:mm:ss}] {s}{Environment.NewLine}");
        }
        catch { }
    }
}
