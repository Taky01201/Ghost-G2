// Ghost PC core: settings, pairing, and the private web API the Ghost OS iPhone app talks to.
//
// Security: answers ONLY Tailscale addresses (100.64.0.0/10) and this PC itself (127.0.0.1), and every
// request except /pair needs a token. A phone gets its token once, by sending the 6-digit pairing code shown
// in the Ghost PC window. Tokens are kept in %APPDATA%\GhostPC\config.json (this PC only).
using System.Collections.Concurrent;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.Extensions.Logging;

namespace GhostPC;

public sealed class PairedDevice
{
    public string Name { get; set; } = "";
    public string Token { get; set; } = "";
    public DateTime Paired { get; set; }
}

public sealed class GhostConfig
{
    /// Shown on the glasses ("LAPTOP", "HOME PC").
    public string Name { get; set; } = Environment.MachineName;
    public int Port { get; set; } = 7777;
    /// The window was maximized when it was last closed / hidden (0.9.1).
    public bool Maximized { get; set; }
    /// Text size on top of the screen's scaling: 1 = normal, 1.15 = large, 1.3 = extra large (0.10.0).
    public float TextSize { get; set; } = 1f;
    public List<PairedDevice> Devices { get; set; } = new();
}

public sealed class GhostState
{
    public const string Version = "0.10.0";
    static readonly string Dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "GhostPC");
    static readonly string File = Path.Combine(Dir, "config.json");
    static readonly JsonSerializerOptions Json = new() { WriteIndented = true };

    readonly object gate = new();
    public GhostConfig Config { get; private set; }
    /// The code a new phone types once. A new one after every successful pairing.
    public string PairingCode { get; private set; } = NewCode();
    /// When each paired phone last asked something (UTC).
    public ConcurrentDictionary<string, DateTime> LastSeen { get; } = new();
    public string? ServerError { get; set; }

    public GhostState()
    {
        Directory.CreateDirectory(Dir);
        try { Config = JsonSerializer.Deserialize<GhostConfig>(System.IO.File.ReadAllText(File)) ?? new GhostConfig(); }
        catch { Config = new GhostConfig(); }
    }

    public void Save()
    {
        lock (gate) System.IO.File.WriteAllText(File, JsonSerializer.Serialize(Config, Json));
    }

    static string NewCode() => RandomNumberGenerator.GetInt32(0, 1_000_000).ToString("D6");

    public string? Pair(string code, string deviceName)
    {
        string token;
        lock (gate)
        {
            if (code.Trim() != PairingCode) return null;
            token = Convert.ToHexString(RandomNumberGenerator.GetBytes(24)).ToLowerInvariant();
            Config.Devices.RemoveAll(d => d.Name == deviceName);
            Config.Devices.Add(new PairedDevice { Name = deviceName, Token = token, Paired = DateTime.UtcNow });
            PairingCode = NewCode();
        }
        Save();
        return token;
    }

    public PairedDevice? Device(string? token) =>
        string.IsNullOrEmpty(token) ? null : Config.Devices.FirstOrDefault(d => d.Token == token);

    public void Forget(string deviceName)
    {
        lock (gate) Config.Devices.RemoveAll(d => d.Name == deviceName);
        LastSeen.TryRemove(deviceName, out _);
        Save();
    }

    /// This PC's Tailscale address (100.x.y.z), or null when Tailscale isn't running.
    public static string? TailscaleAddress()
    {
        foreach (var nic in NetworkInterface.GetAllNetworkInterfaces())
        {
            if (nic.OperationalStatus != OperationalStatus.Up) continue;
            foreach (var a in nic.GetIPProperties().UnicastAddresses)
                if (a.Address.AddressFamily == AddressFamily.InterNetwork && IsTailscale(a.Address)) return a.Address.ToString();
        }
        return null;
    }

    /// 100.64.0.0/10: the addresses Tailscale gives its devices.
    public static bool IsTailscale(IPAddress ip)
    {
        if (ip.IsIPv4MappedToIPv6) ip = ip.MapToIPv4();
        if (ip.AddressFamily != AddressFamily.InterNetwork) return false;
        var b = ip.GetAddressBytes();
        return b[0] == 100 && (b[1] & 0xC0) == 64;
    }
}

/// What a module shows in the glasses' list. Step 1: only placeholders.
public sealed record ModuleInfo(string Id, string Title, string Status);

public sealed class GhostServer
{
    readonly GhostState state;
    WebApplication? app;
    /// When each Tailscale address last talked to us (the Tailscale page shows "GhostProject connected").
    public static readonly ConcurrentDictionary<string, DateTime> SeenIps = new();
    /// Requests worth a line in the window's log (not the constant /hello, /lens, /trading, /claude/messages polls).
    static readonly string[] Logged = { "/pair", "/claude/new", "/claude/send", "/files/list", "/claude/sessions" };

    public GhostServer(GhostState state) { this.state = state; }

    public List<ModuleInfo> Modules() => new()
    {
        new("trading", "TradingBuddy", TradingModule.Status()),
        new("files", "Files", "coming soon"),
        new("claude", "Claude", ClaudeModule.Status()),
    };

    public async Task StartAsync()
    {
        try
        {
            var builder = WebApplication.CreateSlimBuilder();
            builder.Logging.ClearProviders();
            builder.WebHost.ConfigureKestrel(o => o.ListenAnyIP(state.Config.Port));
            app = builder.Build();

            // Only Tailscale and this PC itself.
            app.Use(async (ctx, next) =>
            {
                var ip = ctx.Connection.RemoteIpAddress;
                if (ip == null || !(IPAddress.IsLoopback(ip) || GhostState.IsTailscale(ip)))
                {
                    ctx.Response.StatusCode = 403;
                    return;
                }
                var addr = (ip.IsIPv4MappedToIPv6 ? ip.MapToIPv4() : ip).ToString();
                SeenIps[addr] = DateTime.UtcNow;
                var path = ctx.Request.Path.Value ?? "";
                await next();
                if (Logged.Contains(path)) Activity.Add($"{ctx.Request.Method} {path} ← {addr} · {ctx.Response.StatusCode}");
            });

            app.MapPost("/pair", async (HttpContext ctx) =>
            {
                var body = await JsonSerializer.DeserializeAsync<Dictionary<string, string>>(ctx.Request.Body) ?? new();
                var token = state.Pair(body.GetValueOrDefault("code") ?? "", body.GetValueOrDefault("device") ?? "iPhone");
                if (token == null) return Results.Json(new { error = "Wrong code. Use the code shown in the Ghost PC window." }, statusCode: 401);
                state.LastSeen[body.GetValueOrDefault("device") ?? "iPhone"] = DateTime.UtcNow;
                return Results.Json(new { token, name = state.Config.Name, version = GhostState.Version });
            });

            app.MapGet("/hello", (HttpContext ctx) =>
            {
                var device = Authorized(ctx);
                if (device == null) return Results.Json(new { error = "Not paired. Pair again with the code in Ghost PC." }, statusCode: 401);
                state.LastSeen[device.Name] = DateTime.UtcNow;
                return Results.Json(new
                {
                    name = state.Config.Name, version = GhostState.Version, modules = Modules(),
                    pending = PhoneSync.Pending,                      // commands from the PC's Documents / ChatGPT / To-do
                    needState = PhoneSync.Updated == default,         // "send me your documents, chats and to-dos"
                });
            });

            app.MapPost("/sync/state", async (HttpContext ctx) =>
            {
                var device = Authorized(ctx);
                if (device == null) return Results.Json(new { error = "Not paired." }, statusCode: 401);
                state.LastSeen[device.Name] = DateTime.UtcNow;
                PhoneSync.SetState(await System.Text.Json.Nodes.JsonNode.ParseAsync(ctx.Request.Body), device.Name);
                return Results.Json(new { ok = true });
            });

            app.MapGet("/sync/commands", (HttpContext ctx) =>
            {
                var device = Authorized(ctx);
                if (device == null) return Results.Json(new { error = "Not paired." }, statusCode: 401);
                return Results.Text(PhoneSync.Commands().ToJsonString(), "application/json");
            });

            app.MapPost("/sync/done", async (HttpContext ctx) =>
            {
                var device = Authorized(ctx);
                if (device == null) return Results.Json(new { error = "Not paired." }, statusCode: 401);
                PhoneSync.Done(await System.Text.Json.Nodes.JsonNode.ParseAsync(ctx.Request.Body));
                return Results.Json(new { ok = true });
            });

            app.MapGet("/trading", (HttpContext ctx) =>
            {
                var device = Authorized(ctx);
                if (device == null) return Results.Json(new { error = "Not paired." }, statusCode: 401);
                state.LastSeen[device.Name] = DateTime.UtcNow;
                return Results.Json(TradingModule.Snapshot());
            });

            app.MapGet("/claude/sessions", (HttpContext ctx) =>
            {
                var device = Authorized(ctx);
                if (device == null) return Results.Json(new { error = "Not paired." }, statusCode: 401);
                state.LastSeen[device.Name] = DateTime.UtcNow;
                return Results.Json(new { sessions = ClaudeModule.Sessions() });
            });

            app.MapGet("/claude/messages", (HttpContext ctx) =>
            {
                var device = Authorized(ctx);
                if (device == null) return Results.Json(new { error = "Not paired." }, statusCode: 401);
                state.LastSeen[device.Name] = DateTime.UtcNow;
                int.TryParse(ctx.Request.Query["since"], out var since);
                return Results.Json(ClaudeModule.Messages(ctx.Request.Query["id"].ToString(), since));
            });

            app.MapPost("/lens", async (HttpContext ctx) =>
            {
                var device = Authorized(ctx);
                if (device == null) return Results.Json(new { error = "Not paired." }, statusCode: 401);
                state.LastSeen[device.Name] = DateTime.UtcNow;
                LensFrame.Update(await System.Text.Json.Nodes.JsonNode.ParseAsync(ctx.Request.Body), device.Name);
                return Results.Json(new { ok = true });
            });

            app.MapGet("/files/list", (HttpContext ctx) =>
            {
                var device = Authorized(ctx);
                if (device == null) return Results.Json(new { error = "Not paired." }, statusCode: 401);
                state.LastSeen[device.Name] = DateTime.UtcNow;
                return Results.Json(FilesModule.List(ctx.Request.Query["path"].ToString()));
            });

            app.MapPost("/claude/new", async (HttpContext ctx) =>
            {
                var device = Authorized(ctx);
                if (device == null) return Results.Json(new { error = "Not paired." }, statusCode: 401);
                var body = await JsonSerializer.DeserializeAsync<Dictionary<string, string>>(ctx.Request.Body) ?? new();
                return Results.Json(ClaudeModule.New(body.GetValueOrDefault("cwd") ?? ""));
            });

            app.MapPost("/claude/send", async (HttpContext ctx) =>
            {
                var device = Authorized(ctx);
                if (device == null) return Results.Json(new { error = "Not paired." }, statusCode: 401);
                var body = await JsonSerializer.DeserializeAsync<Dictionary<string, string>>(ctx.Request.Body) ?? new();
                var error = ClaudeModule.Send(body.GetValueOrDefault("id") ?? "", body.GetValueOrDefault("text") ?? "");
                return error == null ? Results.Json(new { ok = true }) : Results.Json(new { error }, statusCode: 409);
            });

            await app.StartAsync();
            state.ServerError = null;
        }
        catch (Exception e)
        {
            state.ServerError = e.Message;
        }
    }

    PairedDevice? Authorized(HttpContext ctx)
    {
        var auth = ctx.Request.Headers.Authorization.ToString();
        return auth.StartsWith("Bearer ") ? state.Device(auth[7..]) : null;
    }

    public async Task StopAsync()
    {
        if (app != null) await app.StopAsync();
    }
}
