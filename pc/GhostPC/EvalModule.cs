// TradingBuddy's EVAL panel numbers + today's NEWS list, for the glasses (part of GET /trading). READ-ONLY.
//  - Eval: a 1:1 port of TradingBuddy's calcFundedStats (src/components/FundedAccount.tsx): the account's funded
//    settings (settings.json → tj_funded_configs), payouts (tj_payouts) and ALL the account's trades from the journal
//    database (trading_journal.db, read with Windows' own winsqlite3.dll, on a temp copy). NinjaTrader account →
//    journal account through tj_tradovate_accounts.
//  - News: a port of TradingBuddy's calendarToday (src/lib/newsData.ts): today's High + Medium events of every
//    currency and today's bank holidays, holidays first, then by time; from news.json in the journal data folder.
using System.Globalization;
using System.Runtime.InteropServices;
using System.Text.Json.Nodes;

namespace GhostPC;

public static class EvalModule
{
    // ---------- minimal SQLite (winsqlite3.dll ships with Windows 10/11) ----------
    [DllImport("winsqlite3.dll", CharSet = CharSet.Ansi)] static extern int sqlite3_open_v2(string filename, out IntPtr db, int flags, IntPtr vfs);
    [DllImport("winsqlite3.dll")] static extern int sqlite3_close(IntPtr db);
    [DllImport("winsqlite3.dll", CharSet = CharSet.Ansi)] static extern int sqlite3_prepare_v2(IntPtr db, string sql, int nByte, out IntPtr stmt, IntPtr tail);
    [DllImport("winsqlite3.dll")] static extern int sqlite3_step(IntPtr stmt);
    [DllImport("winsqlite3.dll")] static extern int sqlite3_finalize(IntPtr stmt);
    [DllImport("winsqlite3.dll")] static extern long sqlite3_column_int64(IntPtr stmt, int col);
    [DllImport("winsqlite3.dll")] static extern double sqlite3_column_double(IntPtr stmt, int col);
    [DllImport("winsqlite3.dll")] static extern IntPtr sqlite3_column_text(IntPtr stmt, int col);
    const int SQLITE_ROW = 100, SQLITE_OPEN_READONLY = 1;

    public sealed record Trade(long Account, string Date, string Time, double PL, string Notes);

    static (DateTime stamp, List<Trade> trades) cache = (DateTime.MinValue, new());

    static List<Trade> Trades(string dataDir)
    {
        var file = Path.Combine(dataDir, "trading_journal.db");
        if (!File.Exists(file)) return new();
        var stamp = File.GetLastWriteTimeUtc(file);
        if (stamp == cache.stamp) return cache.trades;
        var tmp = Path.Combine(Path.GetTempPath(), "ghost-journal-copy.db");
        var list = new List<Trade>();
        try
        {
            using (var src = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            using (var dst = File.Create(tmp)) src.CopyTo(dst);
            if (sqlite3_open_v2(tmp, out var db, SQLITE_OPEN_READONLY, IntPtr.Zero) != 0) return cache.trades;
            try
            {
                if (sqlite3_prepare_v2(db, "SELECT account_id, date, time, profit_loss, COALESCE(notes,'') FROM trades ORDER BY date, time, id", -1, out var st, IntPtr.Zero) == 0)
                {
                    while (sqlite3_step(st) == SQLITE_ROW)
                        list.Add(new Trade(sqlite3_column_int64(st, 0), Str(st, 1), Str(st, 2), sqlite3_column_double(st, 3), Str(st, 4)));
                    sqlite3_finalize(st);
                }
            }
            finally { sqlite3_close(db); }
            cache = (stamp, list);
        }
        catch { }
        finally { try { File.Delete(tmp); } catch { } }
        return cache.trades;
    }

    static string Str(IntPtr st, int col)
    {
        var p = sqlite3_column_text(st, col);
        return p == IntPtr.Zero ? "" : Marshal.PtrToStringUTF8(p) ?? "";
    }

    // ---------- settings.json values ----------
    static JsonNode? Value(JsonNode? settings, string key)
    {
        var v = settings?["values"]?[key];
        if (v is JsonValue s && s.TryGetValue<string>(out var str)) { try { return JsonNode.Parse(str); } catch { return null; } }
        return v;
    }

    static double N(JsonNode? n) { try { return n?.GetValue<double>() ?? 0; } catch { return double.TryParse(n?.ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var d) ? d : 0; } }
    static double? NOpt(JsonNode? n) => n == null ? null : N(n);
    static bool B(JsonNode? n) { try { return n?.GetValue<bool>() ?? false; } catch { return false; } }

    /// Eval / funded numbers for NinjaTrader account names (only accounts with funded settings).
    public static Dictionary<string, object> Eval(string dataDir, IEnumerable<string> ntAccounts)
    {
        var result = new Dictionary<string, object>();
        JsonNode? settings;
        try { settings = JsonNode.Parse(File.ReadAllText(Path.Combine(dataDir, "settings.json"))); } catch { return result; }
        var links = Value(settings, "tj_tradovate_accounts");
        var configs = Value(settings, "tj_funded_configs");
        var payouts = Value(settings, "tj_payouts")?.AsArray() ?? new JsonArray();
        var trades = Trades(dataDir);
        foreach (var nt in ntAccounts)
        {
            var accId = (long)N(links?[nt]?["accountId"]);
            var cfg = configs?[accId.ToString(CultureInfo.InvariantCulture)];
            if (accId == 0 || cfg == null) continue;
            var acTrades = trades.Where(t => t.Account == accId).ToList();
            var paid = payouts.Where(p => (long)N(p?["accountId"]) == accId).Select(p => (date: (string?)p?["date"] ?? "", amount: N(p?["amount"]))).ToList();
            try { result[nt] = Stats(cfg, acTrades, paid); } catch { }
        }
        return result;
    }

    /// Port of calcFundedStats (the parts the panel shows).
    static object Stats(JsonNode cfg, List<Trade> t, List<(string date, double amount)> payouts)
    {
        var attempts = cfg["attempts"]?.AsArray();
        var attempt = attempts != null && attempts.Count > 0 ? attempts[^1] : null;
        double startBalance = NOpt(attempt?["startBalance"]) ?? N(cfg["startingBalance"]);
        string phase = (string?)cfg["phase"] ?? "eval", type = (string?)cfg["type"] ?? "eod";
        double totalPayouts = payouts.Sum(p => p.amount);
        double attemptPL = t.Sum(x => x.PL);
        double tradeBalance = startBalance + attemptPL;
        double currentBalance = tradeBalance - totalPayouts;
        double totalProfit = currentBalance - startBalance;

        // ATH incl. logged floating highs
        double running = startBalance, ath = startBalance, before = startBalance;
        foreach (var x in t)
        {
            running += x.PL;
            if (running > ath) ath = running;
            var m = System.Text.RegularExpressions.Regex.Match(x.Notes, @"__FLOAT_HIGH__([\d.]+)");
            if (m.Success && double.TryParse(m.Groups[1].Value, NumberStyles.Float, CultureInfo.InvariantCulture, out var fh) && before + fh > ath) ath = before + fh;
            before = running;
        }
        double? trailingAmount = NOpt(cfg["trailingAmount"]), cap = NOpt(cfg["trailingStopCap"]), brokerFloor = NOpt(cfg["brokerFloor"]);
        double CapFloor(double f) => cap is > 0 ? Math.Min(f, cap.Value) : f;
        double trailingSL = 0;
        if (trailingAmount is > 0)
        {
            trailingSL = CapFloor((ath - totalPayouts) - trailingAmount.Value);
            if (brokerFloor is > 0)
            {
                double bal = startBalance, peak = bal;
                foreach (var x in t) { bal += x.PL; if (bal > peak) peak = bal; }
                trailingSL = CapFloor(Math.Max(brokerFloor.Value, (peak - totalPayouts) - trailingAmount.Value));
            }
        }
        double? trailingRemaining = trailingAmount is > 0 ? currentBalance - trailingSL : null;

        string today = DateTime.Now.ToString("yyyy-MM-dd");
        double startOfDay = startBalance + t.Where(x => string.CompareOrdinal(x.Date, today) < 0).Sum(x => x.PL);
        double todayPL = t.Where(x => x.Date == today).Sum(x => x.PL);

        // EOD drawdown
        var dates = t.Select(x => x.Date).Distinct().Where(d => string.CompareOrdinal(d, today) <= 0).OrderBy(d => d, StringComparer.Ordinal).ToList();
        double OpenOf(string d) => startBalance + t.Where(x => string.CompareOrdinal(x.Date, d) < 0).Sum(x => x.PL);
        double athOpen = startBalance;
        foreach (var d in dates) athOpen = Math.Max(athOpen, OpenOf(d));
        athOpen = Math.Max(athOpen, startOfDay);
        double? eodLimit = NOpt(cfg["eodDrawdownLimit"]), eodCap = NOpt(cfg["eodStopCap"]);
        double? eodBlow = eodLimit is > 0 ? (eodCap is > 0 ? Math.Min((athOpen - totalPayouts) - eodLimit.Value, eodCap.Value) : (athOpen - totalPayouts) - eodLimit.Value) : null;
        double? eodRemaining = null;
        if (eodLimit is > 0 && eodBlow != null)
        {
            eodRemaining = (startOfDay + todayPL - totalPayouts) - eodBlow.Value;
            foreach (var d in dates.Where(d => string.CompareOrdinal(d, today) < 0))
            {
                double open = OpenOf(d), floor = open - eodLimit.Value;
                if (eodCap is > 0) floor = Math.Min(floor, eodCap.Value);
                double r = open;
                foreach (var x in t.Where(x => x.Date == d)) { r += x.PL; if (r <= floor) { eodRemaining = -1; break; } }
                if (eodRemaining == -1) break;
            }
        }
        double? dailyRemaining = B(cfg["dailyLossEnabled"]) && N(cfg["dailyLossLimit"]) > 0 ? N(cfg["dailyLossLimit"]) + Math.Min(0, todayPL) : null;

        // consistency (eval: vs target; funded: this payout cycle)
        string lastPayout = phase == "funded" ? payouts.Select(p => p.date).DefaultIfEmpty("").Max() ?? "" : "";
        var cycle = lastPayout.Length > 0 ? t.Where(x => string.CompareOrdinal(x.Date, lastPayout) > 0).ToList() : t;
        var byDate = cycle.GroupBy(x => x.Date).Select(g => g.Sum(x => x.PL)).ToList();
        double maxDay = byDate.Count > 0 ? byDate.Max() : 0;
        double? target = NOpt(cfg["profitTarget"]), pct = NOpt(cfg["consistencyPct"]);
        double consistencyBase = phase == "eval" ? (target ?? 0) : Math.Max(0, cycle.Sum(x => x.PL));
        bool consistencyOn = B(cfg["consistencyEnabled"]) && pct is > 0 && consistencyBase > 0;
        double? consistencyLimit = consistencyOn ? consistencyBase * (pct!.Value / 100) : null;
        bool consistencyWarning = consistencyLimit != null && maxDay > consistencyLimit;

        bool blown = type == "eod" ? eodRemaining is <= 0 : trailingRemaining is <= 0;
        double? effectiveTarget = target == null ? null
            : phase == "eval" && consistencyWarning && pct is > 0 ? Math.Max(target.Value, maxDay / (pct.Value / 100)) : target;
        bool passed = phase == "eval" && !blown && effectiveTarget != null && totalProfit >= effectiveTarget;
        double R(double v) => Math.Round(v, 2);
        return new
        {
            phase, type, balance = R(currentBalance), profit = R(totalProfit), today = R(todayPL),
            target = effectiveTarget is double et ? R(et) : (double?)null,
            toPass = effectiveTarget is double e2 ? R(Math.Max(0, e2 - totalProfit)) : (double?)null,
            drawdownLeft = type == "eod" ? (eodRemaining is double er ? R(er) : (double?)null) : (trailingRemaining is double tr ? R(tr) : (double?)null),
            dailyLeft = dailyRemaining is double dr ? R(dr) : (double?)null,
            bestDay = R(maxDay), consistencyLimit = consistencyLimit is double cl ? R(cl) : (double?)null, consistencyWarning,
            passed, blown,
        };
    }

    /// Today's news list, like TradingBuddy's news panel.
    public static List<object> NewsToday(string dataDir)
    {
        var list = new List<object>();
        JsonNode? root;
        try
        {
            using var fs = new FileStream(Path.Combine(dataDir, "news.json"), FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            root = JsonNode.Parse(fs);
        }
        catch { return list; }
        var today = DateTime.Now.Date;
        var events = new List<(bool holiday, DateTime at, string time, string impact, string country, string title)>();
        foreach (var e in root?["calendar"]?.AsArray() ?? new JsonArray())
        {
            var impact = (string?)e?["impact"] ?? "";
            var date = (string?)e?["date"] ?? "";
            if (!DateTimeOffset.TryParse(date, CultureInfo.InvariantCulture, DateTimeStyles.None, out var at)) continue;
            if (impact == "Holiday")
            {
                if (date.Length >= 10 && date[..10] == today.ToString("yyyy-MM-dd"))
                    events.Add((true, at.LocalDateTime, "ALL DAY", impact, (string?)e?["country"] ?? "", (string?)e?["title"] ?? ""));
                continue;
            }
            if (impact != "High" && impact != "Medium") continue;
            if (at.LocalDateTime.Date != today) continue;
            events.Add((false, at.LocalDateTime, at.LocalDateTime.ToString("HH:mm"), impact, (string?)e?["country"] ?? "", (string?)e?["title"] ?? ""));
        }
        foreach (var e in events.OrderBy(x => x.holiday ? 0 : 1).ThenBy(x => x.at))
            list.Add(new { time = e.time, impact = e.impact, country = e.country, title = e.title, past = !e.holiday && e.at < DateTime.Now });
        return list;
    }
}
