// The Tailscale app in Ghost PC: this node + every device of the tailnet (from `tailscale status --json`, read only),
// whether each runs Ghost (a PC answers on :7777, a phone has talked to us lately), and `tailscale ping`.
using System.Diagnostics;
using System.Text.Json;

namespace GhostPC;

public sealed record TsDevice(string Name, string Os, string Ip, bool Online, DateTime? LastSeen, bool Self, string Via);

public sealed record TsStatus(string Backend, string Version, string? Error, List<TsDevice> Devices);

static class TailscaleInfo
{
    static readonly HttpClient Http = new() { Timeout = TimeSpan.FromMilliseconds(1500) };

    /// tailscale.exe from PATH (where its installer puts it), else the default install folder.
    static (int code, string output) Run(string args, int timeoutMs = 8000)
    {
        foreach (var exe in new[] { "tailscale", Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Tailscale", "tailscale.exe") })
        {
            try
            {
                var psi = new ProcessStartInfo(exe, args)
                {
                    UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true,
                };
                using var p = Process.Start(psi);
                if (p == null) continue;
                var o = p.StandardOutput.ReadToEndAsync();
                var e = p.StandardError.ReadToEndAsync();
                if (!p.WaitForExit(timeoutMs)) { try { p.Kill(); } catch { } return (-1, "timed out"); }
                return (p.ExitCode, o.Result + e.Result);
            }
            catch { }
        }
        return (-1, "tailscale.exe not found");
    }

    public static TsStatus Status()
    {
        var (code, output) = Run("status --json");
        if (code != 0 && !output.TrimStart().StartsWith("{")) return new TsStatus("?", "", output.Trim(), new());
        try
        {
            using var doc = JsonDocument.Parse(output);
            var root = doc.RootElement;
            var list = new List<TsDevice>();
            if (root.TryGetProperty("Self", out var self)) list.Add(Device(self, true));
            if (root.TryGetProperty("Peer", out var peers) && peers.ValueKind == JsonValueKind.Object)
                foreach (var p in peers.EnumerateObject()) list.Add(Device(p.Value, false));
            var version = root.TryGetProperty("Version", out var v) ? (v.GetString() ?? "").Split('-')[0] : "";
            var backend = root.TryGetProperty("BackendState", out var b) ? b.GetString() ?? "?" : "?";
            return new TsStatus(backend, version, null, list.OrderByDescending(d => d.Self).ThenByDescending(d => d.Online).ToList());
        }
        catch (Exception e) { return new TsStatus("?", "", e.Message, new()); }
    }

    static TsDevice Device(JsonElement e, bool self)
    {
        string S(string k) => e.TryGetProperty(k, out var x) && x.ValueKind == JsonValueKind.String ? x.GetString() ?? "" : "";
        var ip = e.TryGetProperty("TailscaleIPs", out var ips) && ips.ValueKind == JsonValueKind.Array
            ? ips.EnumerateArray().Select(x => x.GetString() ?? "").FirstOrDefault(x => x.Contains('.')) ?? "" : "";
        var online = e.TryGetProperty("Online", out var o) && o.ValueKind == JsonValueKind.True;
        DateTime? seen = DateTime.TryParse(S("LastSeen"), out var t) && t.Year > 2000 ? t.ToLocalTime() : null;
        var name = S("HostName");
        if (S("OS").Equals("iOS", StringComparison.OrdinalIgnoreCase) && name == "localhost") name = "iPhone";
        var via = S("CurAddr").Length > 0 ? "direct" : (S("Relay").Length > 0 ? "relay " + S("Relay") : "");
        return new TsDevice(name, S("OS"), ip, online || self, seen, self, via);
    }

    /// "Ghost PC" when a computer answers on :7777 (401 without a token is still Ghost PC), else "".
    public static async Task<string> ProbeGhostPc(string ip, int port)
    {
        try
        {
            using var r = await Http.GetAsync($"http://{ip}:{port}/hello");
            return (int)r.StatusCode is 200 or 401 or 403 ? "Ghost PC" : "";
        }
        catch { return ""; }
    }

    public static string Ping(string ip)
    {
        var (_, output) = Run($"ping -c 1 --timeout 5s {ip}", 9000);
        return output.Trim().Split('\n').LastOrDefault(l => l.Trim().Length > 0)?.Trim() ?? "no answer";
    }
}
