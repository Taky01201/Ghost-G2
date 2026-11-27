// TradingBuddy on the glasses: READS what NinjaTrader's TradingBuddy add-on and the journal already write.
// Nothing here talks to NinjaTrader or touches orders. Files (Documents\Trading Journal\NinjaTrader\):
//   live\state.json     add-on, up to 4x/s in a trade (1/min when flat): accounts (realized/unrealized, lock reason),
//                       open trades (floating net, R, stops/targets), quotes
//   *.json, imported\*.json   one file per closed trade (fills, fees) → today's net P&L per account, the same way
//                       the journal counts it: net of fees; when NinjaTrader reports $0 fees, feePerSide x contracts
//   panel\auto-state.txt  the journal's market conditions (RULE / NOW lines: regime, volatility, speed, news, time)
//   <journal data folder>\market-diary\cards\<date>.jsonl   the journal's Market Conditions card, one line per minute
//                       while its recorder runs (bias, regime, HTF regime/bias, ATR speed, news, volatility, day start...)
//                       Data folder: %APPDATA%\trading-journal\datapath.txt if it exists, else %APPDATA%\trading-journal\data
using System.Globalization;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace GhostPC;

public static class TradingModule
{
    static readonly string Root = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), "Trading Journal", "NinjaTrader");

    public static string Status()
    {
        var state = Path.Combine(Root, "live", "state.json");
        if (!File.Exists(state)) return "no TradingBuddy add-on on this PC";
        return IsRunning(ReadState(), out _) ? "live" : "NinjaTrader closed";
    }

    static JsonNode? ReadState()
    {
        try { return JsonNode.Parse(ReadShared(Path.Combine(Root, "live", "state.json"))); } catch { return null; }
    }

    /// The add-on rewrites files constantly: read without locking them.
    static string ReadShared(string path)
    {
        using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        using var sr = new StreamReader(fs);
        return sr.ReadToEnd();
    }

    static bool IsRunning(JsonNode? state, out DateTime updatedUtc)
    {
        updatedUtc = DateTime.MinValue;
        if (state == null) return false;
        if (DateTime.TryParse((string?)state["utc"], CultureInfo.InvariantCulture,
                DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal, out var u)) updatedUtc = u;
        // The add-on writes at least once a minute while NinjaTrader runs.
        return state["running"]?.GetValue<bool>() == true && DateTime.UtcNow - updatedUtc < TimeSpan.FromMinutes(3);
    }

    public static object Snapshot()
    {
        var state = ReadState();
        bool running = IsRunning(state, out var updated);
        double feePerSide = Num(state?["feePerSide"]);

        // Today's closed trades per account (from the per-trade files).
        var today = DateTime.Now.Date;
        var closed = new Dictionary<string, (double net, int n, int wins, int losses)>();
        var seen = new HashSet<string>();
        foreach (var dir in new[] { Root, Path.Combine(Root, "imported") })
        {
            if (!Directory.Exists(dir)) continue;
            foreach (var f in Directory.EnumerateFiles(dir, "*.json"))
            {
                if (File.GetLastWriteTime(f).Date < today.AddDays(-1)) continue;   // old files: skip quickly
                try
                {
                    var t = JsonNode.Parse(ReadShared(f));
                    var id = (string?)t?["id"];
                    if (t == null || id == null || !seen.Add(id)) continue;
                    var exits = t["exits"]?.AsArray();
                    if (exits == null || exits.Count == 0) continue;
                    if (!DateTime.TryParse((string?)exits[^1]?["time"], CultureInfo.InvariantCulture, DateTimeStyles.None, out var at)
                        || at.Date != today) continue;
                    double net = TradeNet(t, feePerSide);
                    var acc = (string?)t["account"] ?? "?";
                    var c = closed.GetValueOrDefault(acc);
                    closed[acc] = (c.net + net, c.n + 1, c.wins + (net > 0 ? 1 : 0), c.losses + (net < 0 ? 1 : 0));
                }
                catch { /* a file being written right now: next time */ }
            }
        }

        var names = AccountNames();
        // TradingBuddy's eval panel numbers for every account NinjaTrader lists or that traded today
        var allNt = (state?["accounts"]?.AsArray() ?? new JsonArray()).Select(a => (string?)a?["name"] ?? "").Concat(closed.Keys).Distinct().ToList();
        var evals = EvalModule.Eval(JournalData(), allNt);
        string Nice(string id) => names.GetValueOrDefault(id, id);
        var accounts = new List<object>();
        var open = new List<object>();
        if (state != null)
        {
            foreach (var a in state["accounts"]?.AsArray() ?? new JsonArray())
            {
                var name = (string?)a?["name"] ?? "?";
                var c = closed.GetValueOrDefault(name);
                bool hasPosition = (a?["positions"]?.AsArray().Count ?? 0) > 0;
                var lockReason = (string?)a?["lock"];
                // Never backtest / playback accounts. Sim101 always; others only when they traded today or are
                // in a position (Taki, 2026-11-27). The lock is usually the same for every account (e.g. the regime
                // rule), so it doesn't pick accounts; the glasses show it once.
                if (IsBacktest(name)) { closed.Remove(name); continue; }
                bool always = name.Equals("Sim101", StringComparison.OrdinalIgnoreCase);
                if (!always && c.n == 0 && !hasPosition) continue;
                accounts.Add(new
                {
                    name = Nice(name), today = Math.Round(c.net, 2), trades = c.n, c.wins, c.losses,
                    unrealized = Math.Round(Num(a?["unrealizedPnL"]), 2), locked = lockReason,
                    eval = evals.GetValueOrDefault(name),
                });
                closed.Remove(name);
            }
            foreach (var t in state["trades"]?.AsArray() ?? new JsonArray())
            {
                if (t == null) continue;
                open.Add(new
                {
                    account = Nice((string?)t["account"] ?? "?"), instrument = (string?)t["instrument"], direction = (string?)t["direction"],
                    qty = (int)Num(t["qty"]), avgEntry = Num(t["avgEntry"]), last = Num(t["last"]),
                    net = Math.Round(Num(t["floatingNet"]), 2), r = Math.Round(Num(t["rMultiple"]), 2),
                    stop = LastPrice(t["stops"]), target = LastPrice(t["targets"]),
                });
            }
        }
        // Accounts with trades today that the add-on doesn't list right now (NinjaTrader closed, ...).
        foreach (var (name, c) in closed.Where(kv => !IsBacktest(kv.Key)))
            accounts.Add(new { name = Nice(name), today = Math.Round(c.net, 2), trades = c.n, c.wins, c.losses, unrealized = 0.0, locked = (string?)null, eval = evals.GetValueOrDefault(name) });

        return new
        {
            ninjaTrader = running ? "running" : "closed",
            updated = updated == DateTime.MinValue ? null : updated.ToLocalTime().ToString("HH:mm:ss"),
            accounts, open, conditions = Conditions(), card = Card(), news = EvalModule.NewsToday(JournalData()),
        };
    }

    static bool IsBacktest(string account) =>
        account.StartsWith("Playback", StringComparison.OrdinalIgnoreCase) || account.StartsWith("Backtest", StringComparison.OrdinalIgnoreCase);

    /// The journal's data folder (where it keeps the market diary).
    static string JournalData()
    {
        var app = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "trading-journal");
        try
        {
            var pointer = Path.Combine(app, "datapath.txt");
            if (File.Exists(pointer))
            {
                var p = File.ReadAllText(pointer).Trim();
                if (p.Length > 0 && Directory.Exists(p)) return p;
            }
        }
        catch { }
        return Path.Combine(app, "data");
    }

    /// The newest Market Conditions card the journal's recorder wrote today (one JSON line per minute), or null.
    static JsonNode? Card()
    {
        var file = Path.Combine(JournalData(), "market-diary", "cards", DateTime.Now.ToString("yyyy-MM-dd") + ".jsonl");
        if (!File.Exists(file)) return null;
        try
        {
            var lines = ReadShared(file).Split('\n', StringSplitOptions.RemoveEmptyEntries);
            for (int i = lines.Length - 1; i >= 0; i--)
            {
                try
                {
                    var card = JsonNode.Parse(lines[i]);
                    if (card == null) continue;
                    if (DateTime.TryParse((string?)card["at"], CultureInfo.InvariantCulture,
                            DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal, out var at))
                        card["ageSeconds"] = (int)(DateTime.UtcNow - at).TotalSeconds;
                    return card;
                }
                catch { /* a line cut off while being written */ }
            }
        }
        catch { }
        return null;
    }

    /// The journal's names for NinjaTrader accounts ("LDF05...001" → "50k Lucid Daily Funded 01"), from the panel file.
    static Dictionary<string, string> AccountNames()
    {
        var map = new Dictionary<string, string>();
        try
        {
            foreach (var raw in ReadShared(Path.Combine(Root, "panel", "checklist.txt")).Split('\n'))
            {
                var p = raw.TrimEnd('\r').Split('\t');
                if (p.Length >= 3 && p[0] == "ACCOUNT" && p[2].Length > 0) map[p[1]] = p[2];
            }
        }
        catch { }
        return map;
    }

    /// Net of one closed trade: price difference x point value, minus fees (NinjaTrader's, or the per-side setting).
    static double TradeNet(JsonNode t, double feePerSide)
    {
        double pv = Num(t["pointValue"]);
        int dir = (string?)t["direction"] == "short" ? -1 : 1;
        double cash = 0;
        int contracts = 0;
        foreach (var e in t["entries"]?.AsArray() ?? new JsonArray()) { cash -= dir * Num(e?["price"]) * Num(e?["qty"]); contracts += (int)Num(e?["qty"]); }
        foreach (var e in t["exits"]?.AsArray() ?? new JsonArray()) { cash += dir * Num(e?["price"]) * Num(e?["qty"]); contracts += (int)Num(e?["qty"]); }
        double fees = Num(t["fees"]);
        if (fees <= 0) fees = feePerSide * contracts;
        return cash * pv - fees;
    }

    /// The working stop / target price (the last move of the newest one that isn't cancelled).
    static double? LastPrice(JsonNode? orders)
    {
        double? price = null;
        foreach (var o in orders?.AsArray() ?? new JsonArray())
        {
            if (o == null || o["cancelled"]?.GetValue<bool>() == true || o["filled"]?.GetValue<bool>() == true) continue;
            price = Num(o["last"]);
        }
        return price;
    }

    /// The journal's market conditions: one per RULE line ("RULE key score Label: VALUE — Good").
    static List<object> Conditions()
    {
        var file = Path.Combine(Root, "panel", "auto-state.txt");
        var list = new List<object>();
        if (!File.Exists(file)) return list;
        string[] lines;
        try { lines = ReadShared(file).Split('\n'); } catch { return list; }
        long at = 0;
        var now = new Dictionary<string, string>();
        foreach (var raw in lines)
        {
            var p = raw.TrimEnd('\r').Split('\t');
            if (p.Length >= 2 && p[0] == "AT") long.TryParse(p[1], out at);
            if (p.Length >= 3 && p[0] == "NOW") now[p[1]] = p[2];
        }
        bool fresh = at > 0 && DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() - at < 10 * 60 * 1000;
        var shortNames = new Dictionary<string, string>
        {
            ["regime"] = "REGIME", ["htfRegime"] = "HTF", ["vol"] = "VOL", ["speed"] = "SPEED",
            ["news"] = "NEWS", ["weekday"] = "DAY", ["time"] = "TIME",
        };
        foreach (var raw in lines)
        {
            var p = raw.TrimEnd('\r').Split('\t');
            if (p.Length < 4 || p[0] != "RULE") continue;
            var key = p[1];
            var value = now.GetValueOrDefault(key, "-");
            string verdict = p[2] == "1" ? "good" : p[2] == "0" ? "bad" : p[2] == "-" ? "unknown" : "neutral";
            list.Add(new { key, label = shortNames.GetValueOrDefault(key, key.ToUpperInvariant()), value = value == "-" ? "?" : value, verdict, fresh });
        }
        return list;
    }

    static double Num(JsonNode? n)
    {
        if (n == null) return 0;
        try { return n.GetValue<double>(); } catch { }
        return double.TryParse(n.ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var d) ? d : 0;
    }
}
