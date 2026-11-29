// The pages of the Ghost PC window (redesign 0.9.0). Smallest content area 950 x 700; 0.9.1: the window can be
// maximized / full screen (F11), and every page lays itself out again for its size (Relayout).
using System.Text.Json.Nodes;
using Microsoft.Win32;

namespace GhostPC;

// MARK: Home

sealed class HomePage : GhostPage
{
    readonly GhostState state;
    readonly PictureBox lens = new() { Location = new Point(1, 1), Size = new Size(T.Sc(576), T.Sc(288)), BackColor = Color.Black, SizeMode = PictureBoxSizeMode.Zoom };
    readonly Card lensCard, pair, ts, upd, logCard;
    readonly Card[] tiles = new Card[4];
    readonly Label lensInfo = T.L("", 10, T.Hi, x: 360, y: 20, w: 240);
    readonly Label code = T.L("", 40, T.Hi, x: 12, y: 28, w: 280, h: 46);
    readonly Label node = T.L("", 12, T.Text, x: 12, y: 30, w: 284, h: 18);
    readonly Label phones = T.L("", 12, T.Text, x: 12, y: 50, w: 284, h: 44);
    readonly Label update = T.L("", 11, T.Sub, x: 12, y: 30, w: 284, h: 30);
    readonly Label[] tileValue = new Label[4];
    readonly Label[] tileSub = new Label[4];
    readonly Label log = T.L("", 11, T.Text, x: 12, y: 30, w: 878, h: 168);
    DateTime lensShown;

    public HomePage(GhostState state, Action openTailscale)
    {
        this.state = state;
        Controls.Add(T.L("> LENS_MIRROR 576×288", 10, T.Label, x: 24, y: 20));
        Controls.Add(lensInfo);
        lensInfo.TextAlign = ContentAlignment.TopRight;
        lensCard = new Card(24, 40, 578, 290) { Border = T.Sub };
        lensCard.Controls.Add(lens);
        Controls.Add(lensCard);

        pair = new Card(618, 40, 308, 96);
        pair.Controls.Add(T.L("PAIRING CODE", 10, T.Label, x: 12, y: 10));
        pair.Controls.Add(code);
        Controls.Add(pair);

        ts = new Card(618, 146, 308, 120);
        ts.Controls.Add(T.L("TAILSCALE", 10, T.Label, x: 12, y: 10));
        ts.Controls.Add(node);
        ts.Controls.Add(phones);
        var open = T.L("> open Tailscale app", 11, T.Sub, x: 12, y: 98);
        open.Cursor = Cursors.Hand;
        open.Click += (_, _) => openTailscale();
        ts.Controls.Add(open);
        Controls.Add(ts);

        upd = new Card(618, 276, 308, 104);
        upd.Controls.Add(T.L("UPDATES", 10, T.Label, x: 12, y: 10));
        upd.Controls.Add(update);
        var check = T.B("> CHECK NOW", 12, 64, 130, 30);
        check.Click += (_, _) => Updater.CheckNow();
        upd.Controls.Add(check);
        Controls.Add(upd);

        string[] titles = { "MOD::TRADING", "MOD::CLAUDE", "MOD::FILES", "MOD::PHONES" };
        for (int i = 0; i < 4; i++)
        {
            var c = tiles[i] = new Card(24 + i * 228, 396, 218, 84);
            c.Controls.Add(T.L(titles[i], 10, T.Label, x: 12, y: 10));
            tileValue[i] = T.L("", 22, T.Hi, x: 12, y: 28, w: 200, h: 28);
            tileSub[i] = T.L("", 10, T.Sub, x: 12, y: 60, w: 200, h: 16);
            c.Controls.Add(tileValue[i]);
            c.Controls.Add(tileSub[i]);
            Controls.Add(c);
        }

        logCard = new Card(24, 494, 902, 182) { BackColor = Color.FromArgb(2, 2, 2), Border = T.Line2 };
        logCard.Controls.Add(T.L($"root@{Environment.MachineName.ToLowerInvariant()}:~/ghost$ tail -f ghostpc.log", 11, T.Label, x: 12, y: 10));
        logCard.Controls.Add(log);
        Controls.Add(logCard);
        Relayout();
    }

    protected override void OnResize(EventArgs e) { base.OnResize(e); Relayout(); }

    /// Lens as big as fits (2:1) on the left, the three cards on the right, tiles, then the log to the bottom.
    void Relayout()
    {
        if (logCard == null) return;
        int W = Math.Max(Width, T.Sc(950)), H = Math.Max(Height, T.Sc(700));
        int m = T.Sc(24), rc = T.Sc(W >= T.Sc(1300) ? 380 : 308);
        int lensW = W - 2 * m - T.Sc(16) - rc, lensH = lensW / 2;
        int maxH = H - T.Sc(40 + 2 + 16 + 84 + 14 + 170 + 24);   // keep room for the tiles and a log
        if (lensH > maxH) { lensH = maxH; lensW = lensH * 2; }
        lensW = Math.Max(lensW, T.Sc(578));
        lensH = Math.Max(lensH, T.Sc(289));
        lensCard.SetBounds(m, T.Sc(40), lensW, lensH + 2);
        lens.SetBounds(1, 1, lensW - 2, lensH);
        lensInfo.Left = m + lensW - lensInfo.Width;
        int rx = W - m - rc;
        pair.SetBounds(rx, T.Sc(40), rc, T.Sc(96));
        ts.SetBounds(rx, T.Sc(146), rc, T.Sc(120));
        upd.SetBounds(rx, T.Sc(276), rc, T.Sc(104));
        foreach (var l in new[] { node, phones, update }) l.Width = rc - m;
        int ty = Math.Max(T.Sc(40) + lensH + 2 + T.Sc(16), T.Sc(396)), gap = T.Sc(10), tw = (W - 2 * m - 3 * gap) / 4;
        for (int i = 0; i < 4; i++)
        {
            tiles[i].SetBounds(m + i * (tw + gap), ty, tw, T.Sc(84));
            tileValue[i].Width = tileSub[i].Width = tw - T.Sc(18);
        }
        int ly = ty + T.Sc(84 + 14);
        logCard.SetBounds(m, ly, W - 2 * m, Math.Max(T.Sc(120), H - ly - m));
        log.Size = new Size(logCard.Width - m, logCard.Height - T.Sc(40));
        Invalidate();
    }

    public override void RefreshData()
    {
        if (LensFrame.Updated != lensShown)
        {
            lensShown = LensFrame.Updated;
            var old = lens.Image;
            lens.Image = LensFrame.Render();
            old?.Dispose();
        }
        bool live = lensShown != default && DateTime.Now - lensShown < TimeSpan.FromSeconds(40);
        lensInfo.Text = lensShown == default ? "○ nothing received yet" : (live ? "● LIVE · " : "○ last · ") + LensFrame.From;
        lensInfo.ForeColor = live ? T.Hi : T.Dim;
        code.Text = state.PairingCode[..3] + " " + state.PairingCode[3..];

        var ip = GhostState.TailscaleAddress();
        node.Text = ip != null ? $"{state.Config.Name} · {ip}" : "Tailscale is not running here";
        node.ForeColor = ip != null ? T.Text : T.Warn;
        var now = DateTime.UtcNow;
        phones.Text = state.Config.Devices.Count == 0 ? "No phone paired yet." : string.Join("\n", state.Config.Devices.Take(3).Select(d =>
            d.Name + ": " + (state.LastSeen.TryGetValue(d.Name, out var t) && now - t < TimeSpan.FromSeconds(10) ? "CONNECTED" : "not connected")));
        update.Text = Updater.Status;

        var trading = TradingModule.Status();
        tileValue[0].Text = trading == "live" ? "LIVE" : "OFF";
        tileSub[0].Text = trading == "live" ? "TradingBuddy · read only" : trading;
        var claude = ClaudeModule.Status();
        tileValue[1].Text = claude == "live" ? "READY" : "OFF";
        tileSub[1].Text = claude == "live" ? "Claude Code found" : claude;
        tileValue[2].Text = "ON";
        tileSub[2].Text = "browse from the glasses";
        int connected = state.Config.Devices.Count(d => state.LastSeen.TryGetValue(d.Name, out var t) && now - t < TimeSpan.FromSeconds(10));
        tileValue[3].Text = $"{connected}/{state.Config.Devices.Count}";
        tileSub[3].Text = "paired phones online";

        log.Text = string.Join("\n", Activity.Last(Math.Max(4, log.Height / T.Sc(17) - 1))) + "\n█";
    }
}

// MARK: Tailscale

sealed class TailscalePage : GhostPage
{
    readonly GhostState state;
    readonly Label nodeName = T.L("", 26, T.Hi, x: 12, y: 28, w: 270, h: 32);
    readonly Label nodeSub = T.L("", 11, T.Sub, x: 12, y: 62, w: 270, h: 16);
    readonly Label server = T.L("", 26, T.Hi, x: 12, y: 28, w: 270, h: 32);
    readonly Label serverSub = T.L("", 11, T.Sub, x: 12, y: 62, w: 270, h: 16);
    readonly Label tsState = T.L("", 26, T.Hi, x: 12, y: 28, w: 270, h: 32);
    readonly Label tsSub = T.L("", 11, T.Sub, x: 12, y: 62, w: 270, h: 16);
    readonly List<(Label name, Label ip, Label status, Label ghost, Button ping)> rows = new();
    readonly Label log = T.L("", 11, T.Text, x: 12, y: 30, w: 878, h: 100);
    readonly List<string> logLines = new();
    TsStatus? status;
    readonly Dictionary<string, string> ghost = new();
    DateTime lastPoll = DateTime.MinValue;
    bool polling;
    readonly Button refresh;
    readonly Card[] cards3 = new Card[3];
    readonly Label[] heads = new Label[5];
    readonly Panel rule = new() { Location = new Point(T.Sc(24), T.Sc(214)), Size = new Size(T.Sc(902), 1), BackColor = T.Line };
    readonly Card logCard;
    static readonly int[] BaseX = { 36, 270, 420, 560, 800 };
    const int MaxRows = 16;

    public TailscalePage(GhostState state)
    {
        this.state = state;
        Controls.Add(T.L("// APP · TAILNET", 10, T.Label, x: 24, y: 16));
        Controls.Add(T.L("TAILSCALE", 30, T.Hi, x: 22, y: 30));
        refresh = T.B("⟳ REFRESH", 806, 30, 120);
        refresh.Click += (_, _) => lastPoll = DateTime.MinValue;
        Controls.Add(refresh);

        (string title, Label v, Label s)[] cards = { ("THIS NODE", nodeName, nodeSub), ("GHOST SERVER", server, serverSub), ("TAILSCALE", tsState, tsSub) };
        for (int i = 0; i < 3; i++)
        {
            var c = cards3[i] = new Card(24 + i * 304, 84, 294, 90) { Border = i == 0 ? T.Sub : T.Line };
            c.Controls.Add(T.L(cards[i].title, 10, T.Label, x: 12, y: 10));
            c.Controls.Add(cards[i].v);
            c.Controls.Add(cards[i].s);
            Controls.Add(c);
        }

        int[] cx = { 36, 270, 420, 560, 800 };
        string[] head = { "DEVICE", "ADDRESS", "STATUS", "GHOST", "" };
        for (int i = 0; i < 5; i++) Controls.Add(heads[i] = T.L(head[i], 10, T.Label, x: cx[i], y: 194));
        Controls.Add(rule);
        for (int r = 0; r < MaxRows; r++)
        {
            int y = 224 + r * 38;
            var row = (T.L("", 13, T.Hi, x: cx[0], y: y, w: 230, h: 20), T.L("", 12, T.Sub, x: cx[1], y: y, w: 145, h: 20),
                T.L("", 12, T.Hi, x: cx[2], y: y, w: 135, h: 20), T.L("", 12, T.Text, x: cx[3], y: y, w: 235, h: 20),
                T.B("PING", cx[4], y - 6, 70, 28));
            row.Item5.Font = T.F(10);
            row.Item5.Visible = false;
            int idx = r;
            row.Item5.Click += (_, _) => DoPing(idx);
            Controls.AddRange(new Control[] { row.Item1, row.Item2, row.Item3, row.Item4, row.Item5 });
            rows.Add(row);
        }

        logCard = new Card(24, 534, 902, 142) { BackColor = Color.FromArgb(2, 2, 2), Border = T.Line2 };
        logCard.Controls.Add(T.L($"root@{Environment.MachineName.ToLowerInvariant()}:~$ tailscale ping", 11, T.Label, x: 12, y: 10));
        logCard.Controls.Add(log);
        Controls.Add(logCard);
        Relayout();
    }

    protected override void OnResize(EventArgs e) { base.OnResize(e); Relayout(); }

    int visibleRows = 7;

    void Relayout()
    {
        if (logCard == null) return;
        int W = Math.Max(Width, T.Sc(950)), H = Math.Max(Height, T.Sc(700)), m = T.Sc(24);
        float k = (W - 2f * m) / T.Sc(902);
        refresh.Left = W - m - refresh.Width;
        int gap = T.Sc(10), cw = (W - 2 * m - 2 * gap) / 3;
        for (int i = 0; i < 3; i++)
        {
            cards3[i].SetBounds(m + i * (cw + gap), T.Sc(84), cw, T.Sc(90));
            foreach (Control c in cards3[i].Controls) c.Width = cw - m;
        }
        int[] cx = BaseX.Select(x => m + (int)((T.Sc(x) - m) * k)).ToArray();
        for (int i = 0; i < 5; i++) heads[i].Left = cx[i];
        rule.Width = W - 2 * m;
        logCard.SetBounds(m, H - T.Sc(166), W - 2 * m, T.Sc(142));
        log.Width = logCard.Width - m;
        visibleRows = Math.Clamp((logCard.Top - T.Sc(10 + 224)) / T.Sc(38), 1, MaxRows);
        for (int r = 0; r < rows.Count; r++)
        {
            var (name, ip, st, gh, ping) = rows[r];
            int g10 = T.Sc(10);
            name.Left = cx[0]; name.Width = cx[1] - cx[0] - g10;
            ip.Left = cx[1]; ip.Width = cx[2] - cx[1] - g10;
            st.Left = cx[2]; st.Width = cx[3] - cx[2] - g10;
            gh.Left = cx[3]; gh.Width = cx[4] - cx[3] - g10;
            ping.Left = cx[4];
        }
        ShowRows();
        Invalidate();
    }

    public override void RefreshData()
    {
        if (!polling && DateTime.Now - lastPoll > TimeSpan.FromSeconds(10))
        {
            polling = true;
            lastPoll = DateTime.Now;
            Task.Run(async () =>
            {
                var s = TailscaleInfo.Status();
                var probes = new Dictionary<string, string>();
                foreach (var d in s.Devices.Where(d => d.Online && !d.Self && !d.Os.Equals("iOS", StringComparison.OrdinalIgnoreCase) && d.Ip.Length > 0))
                    probes[d.Ip] = await TailscaleInfo.ProbeGhostPc(d.Ip, state.Config.Port);
                BeginInvoke(() =>
                {
                    status = s;
                    foreach (var kv in probes) ghost[kv.Key] = kv.Value;
                    polling = false;
                    ShowRows();
                });
            });
        }
    }

    void ShowRows()
    {
        var s = status;
        if (s == null) return;
        var self = s.Devices.FirstOrDefault(d => d.Self);
        nodeName.Text = self?.Name.ToUpperInvariant() ?? "?";
        nodeSub.Text = self != null ? $"{self.Ip} · {self.Os}" : (s.Error ?? "");
        server.Text = state.ServerError == null ? $":{state.Config.Port} OPEN" : "SERVER DOWN";
        server.ForeColor = state.ServerError == null ? T.Hi : T.Warn;
        serverSub.Text = state.ServerError ?? "answers only the tailnet";
        tsState.Text = s.Error != null ? "NOT FOUND" : s.Backend.ToUpperInvariant();
        tsState.ForeColor = s.Backend == "Running" ? T.Hi : T.Warn;
        tsSub.Text = s.Error ?? $"v{s.Version}";

        var now = DateTime.UtcNow;
        for (int r = 0; r < rows.Count; r++)
        {
            var (name, ip, st, gh, ping) = rows[r];
            if (r >= s.Devices.Count || r >= visibleRows) { name.Text = ip.Text = st.Text = gh.Text = ""; ping.Visible = false; continue; }
            var d = s.Devices[r];
            name.Text = d.Name + (d.Self ? " (this PC)" : "");
            ip.Text = d.Ip;
            st.Text = d.Online ? "● online" : "○ " + Ago(d.LastSeen);
            st.ForeColor = d.Online ? T.Hi : T.Warn;
            if (d.Self) gh.Text = "Ghost PC " + GhostState.Version;
            else if (d.Os.Equals("iOS", StringComparison.OrdinalIgnoreCase))
                gh.Text = GhostServer.SeenIps.TryGetValue(d.Ip, out var t) && now - t < TimeSpan.FromSeconds(15) ? "GhostProject connected" : "-";
            else gh.Text = ghost.GetValueOrDefault(d.Ip, d.Online ? "…" : "-") is var g && g.Length > 0 ? g : "no Ghost PC";
            ping.Visible = !d.Self && d.Online;
        }
        log.Text = string.Join("\n", logLines.TakeLast(5)) + "\n█";
    }

    static string Ago(DateTime? t)
    {
        if (t == null) return "offline";
        var d = DateTime.Now - t.Value;
        return "offline " + (d.TotalMinutes < 60 ? $"{(int)d.TotalMinutes}m" : d.TotalHours < 48 ? $"{(int)d.TotalHours}h" : $"{(int)d.TotalDays}d");
    }

    void DoPing(int r)
    {
        var s = status;
        if (s == null || r >= s.Devices.Count) return;
        var d = s.Devices[r];
        logLines.Add($"ping {d.Name} ({d.Ip}) ...");
        ShowRows();
        Task.Run(() =>
        {
            var result = TailscaleInfo.Ping(d.Ip);
            BeginInvoke(() => { logLines.Add(result); ShowRows(); });
        });
    }
}

// MARK: Claude

sealed class ClaudePage : GhostPage
{
    readonly Label status = T.L("", 12, T.Sub, x: 24, y: 76, w: 900);
    readonly Label list = T.L("", 13, T.Text, x: 12, y: 12, w: 878, h: 520);
    readonly Card card = new(24, 104, 902, 572);
    DateTime last = DateTime.MinValue;

    public ClaudePage()
    {
        Controls.Add(T.L("// APP · CLAUDE CODE", 10, T.Label, x: 24, y: 16));
        Controls.Add(T.L("CLAUDE", 30, T.Hi, x: 22, y: 30));
        Controls.Add(status);
        card.Controls.Add(list);
        Controls.Add(card);
    }

    protected override void OnResize(EventArgs e)
    {
        base.OnResize(e);
        card.Size = new Size(Math.Max(Width, T.Sc(950)) - T.Sc(48), Math.Max(Height, T.Sc(700)) - T.Sc(128));
        list.Size = new Size(card.Width - T.Sc(24), card.Height - T.Sc(24));
        status.Width = card.Width;
    }

    public override void RefreshData()
    {
        if (DateTime.Now - last < TimeSpan.FromSeconds(3)) return;
        last = DateTime.Now;
        status.Text = ClaudeModule.Status() == "live"
            ? "Conversations of the last 7 days on this PC. Read and answer them on the glasses: Apps → PC → Claude."
            : ClaudeModule.Status();
        try
        {
            var arr = System.Text.Json.JsonSerializer.SerializeToNode(ClaudeModule.Sessions())?.AsArray() ?? new JsonArray();
            list.Text = arr.Count == 0 ? "No conversations yet." : string.Join("\n\n", arr.Select(s =>
                ((bool?)s?["busy"] == true ? "● " : "  ") + Trim((string?)s?["title"] ?? "", 70) + "\n    " +
                (string?)s?["project"] + " · " + (string?)s?["updated"] + " · " + (int?)s?["count"] + " messages"));
        }
        catch (Exception e) { list.Text = e.Message; }
    }

    static string Trim(string s, int n) => s.Length <= n ? s : s[..(n - 1)] + "…";
}

// MARK: Trading

sealed class TradingPage : GhostPage
{
    readonly Label status = T.L("", 12, T.Sub, x: 24, y: 76, w: 900);
    readonly Label list = T.L("", 14, T.Text, x: 12, y: 12, w: 878, h: 520);
    readonly Card card = new(24, 104, 902, 572);
    DateTime last = DateTime.MinValue;

    public TradingPage()
    {
        Controls.Add(T.L("// APP · TRADINGBUDDY (read only)", 10, T.Label, x: 24, y: 16));
        Controls.Add(T.L("TRADING", 30, T.Hi, x: 22, y: 30));
        Controls.Add(status);
        card.Controls.Add(list);
        Controls.Add(card);
    }

    protected override void OnResize(EventArgs e)
    {
        base.OnResize(e);
        card.Size = new Size(Math.Max(Width, T.Sc(950)) - T.Sc(48), Math.Max(Height, T.Sc(700)) - T.Sc(128));
        list.Size = new Size(card.Width - T.Sc(24), card.Height - T.Sc(24));
        status.Width = card.Width;
    }

    public override void RefreshData()
    {
        if (DateTime.Now - last < TimeSpan.FromSeconds(2)) return;
        last = DateTime.Now;
        var st = TradingModule.Status();
        status.Text = st == "live" ? "NinjaTrader is running. Ghost only reads TradingBuddy's files." : st;
        status.ForeColor = st == "live" ? T.Sub : T.Warn;
        try
        {
            var snap = System.Text.Json.JsonSerializer.SerializeToNode(TradingModule.Snapshot());
            var accounts = snap?["accounts"]?.AsArray() ?? new JsonArray();
            list.Text = accounts.Count == 0 ? "No accounts today." : string.Join("\n\n", accounts.Select(a =>
            {
                double today = 0;
                try { today = a?["today"]?.GetValue<double>() ?? 0; } catch { }
                var locked = (string?)a?["locked"];
                return $"{(string?)a?["name"],-24} {today,10:+0;-0;0} $   {(int?)a?["trades"]} trades · {(int?)a?["wins"]}W {(int?)a?["losses"]}L"
                       + (string.IsNullOrEmpty(locked) ? "" : $"\n    LOCKED: {locked}");
            }));
        }
        catch (Exception e) { list.Text = e.Message; }
    }
}

// MARK: pages for apps that live on the iPhone, and File transfer

sealed class InfoPage : GhostPage
{
    readonly Card card;
    readonly Label text;

    public InfoPage(string tag, string title, string head, string body, bool warn)
    {
        Controls.Add(T.L(tag, 10, T.Label, x: 24, y: 16));
        Controls.Add(T.L(title, 30, T.Hi, x: 22, y: 30));
        card = new Card(24, 470, 902, 150) { Border = warn ? T.Warn : T.Line, BackColor = warn ? Color.FromArgb(14, 9, 3) : T.Panel };
        card.Controls.Add(T.L(head, 24, warn ? T.Warn : T.Hi, x: 16, y: 16));
        card.Controls.Add(text = T.L(body, 12, T.Sub, x: 16, y: 56, w: 860, h: 80));
        Controls.Add(card);
    }

    protected override void OnResize(EventArgs e)
    {
        base.OnResize(e);
        if (card == null) return;
        card.SetBounds(T.Sc(24), Math.Max(Height, T.Sc(700)) - T.Sc(230), Math.Max(Width, T.Sc(950)) - T.Sc(48), T.Sc(150));
        text.Width = card.Width - T.Sc(32);
    }
}

// MARK: System

sealed class SystemPage : GhostPage
{
    const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    readonly GhostState state;
    readonly TextBox name = new() { Location = new Point(T.Sc(260), T.Sc(104)), Width = T.Sc(300), BackColor = T.Panel, ForeColor = T.Hi, BorderStyle = BorderStyle.FixedSingle, Font = T.F(14) };
    readonly CheckBox autostart = new() { Text = "Start with Windows", Location = new Point(T.Sc(36), T.Sc(150)), AutoSize = true, ForeColor = T.Text, BackColor = Color.Transparent, Font = T.F(13) };
    readonly Label info = T.L("", 12, T.Sub, x: 36, y: 330, w: 880, h: 120);

    public SystemPage(GhostState state, Action quit, Action restart)
    {
        this.state = state;
        Controls.Add(T.L("// SYS_CONFIG", 10, T.Label, x: 24, y: 16));
        Controls.Add(T.L("SYSTEM", 30, T.Hi, x: 22, y: 30));
        Controls.Add(T.L("Name on the glasses:", 13, T.Text, x: 36, y: 107));
        name.Text = state.Config.Name;
        name.Leave += (_, _) => SaveName();
        name.KeyDown += (_, e) => { if (e.KeyCode == Keys.Enter) SaveName(); };
        Controls.Add(name);
        autostart.Checked = Registry.CurrentUser.OpenSubKey(RunKey)?.GetValue("GhostPC") != null;
        if (autostart.Checked) SetAutostart(true);   // refresh the path (the exe may have moved)
        autostart.CheckedChanged += (_, _) => SetAutostart(autostart.Checked);
        Controls.Add(autostart);

        var forget = T.B("FORGET ALL PHONES", 36, 200, 200);
        forget.Click += (_, _) =>
        {
            if (MessageBox.Show("Unpair every phone? They need the pairing code again.", "GhostProject", MessageBoxButtons.YesNo) != DialogResult.Yes) return;
            foreach (var d in state.Config.Devices.ToList()) state.Forget(d.Name);
            Activity.Add("all phones forgotten");
        };
        Controls.Add(forget);
        var logBtn = T.B("OPEN UPDATE LOG", 250, 200, 180);
        logBtn.Click += (_, _) =>
        {
            var path = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "GhostPC", "update.log");
            if (File.Exists(path)) System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("notepad.exe", $"\"{path}\"") { UseShellExecute = true });
        };
        Controls.Add(logBtn);
        var quitBtn = T.B("QUIT GHOST PC", 444, 200, 160);
        quitBtn.ForeColor = T.Warn;
        quitBtn.FlatAppearance.BorderColor = T.Warn;
        quitBtn.Click += (_, _) => quit();
        Controls.Add(quitBtn);
        // Text size (0.10.0): on top of the screen's scaling; needs a restart (every size is set when the window is made).
        Controls.Add(T.L("Text size:", 13, T.Text, x: 36, y: 262));
        (string label, float v)[] sizes = { ("NORMAL", 1f), ("LARGE", 1.15f), ("EXTRA LARGE", 1.3f) };
        int bx = 180;
        foreach (var (label, v) in sizes)
        {
            bool on = Math.Abs(state.Config.TextSize - v) < 0.01f;
            var b = T.B(label, bx, 254, label.Length * 11 + 30, 34, filled: on);
            bx += label.Length * 11 + 40;
            b.Click += (_, _) =>
            {
                if (Math.Abs(state.Config.TextSize - v) < 0.01f) return;
                state.Config.TextSize = v;
                state.Save();
                if (MessageBox.Show("Restart Ghost PC now to use the new text size?", "GhostProject", MessageBoxButtons.YesNo) == DialogResult.Yes) restart();
            };
            Controls.Add(b);
        }
        Controls.Add(T.L("(limited by the screen size: the window must still fit)", 10, T.Label, x: bx, y: 264));
        Controls.Add(T.L("[DEBUG]", 10, T.Label, x: 36, y: 300));
        Controls.Add(info);
    }

    public override void RefreshData()
    {
        info.Text = $"Ghost PC {GhostState.Version} · port {state.Config.Port} (tailnet + this PC only) · UI scale {T.S:0.00}\n" +
                    $"Paired phones: {state.Config.Devices.Count}\n" +
                    $"Settings: %APPDATA%\\GhostPC\\config.json\n" +
                    $"Running from: {Application.ExecutablePath}\n" +
                    (state.ServerError != null ? "Server problem: " + state.ServerError : "Server OK");
    }

    void SaveName()
    {
        var n = name.Text.Trim();
        if (n.Length == 0 || n == state.Config.Name) return;
        state.Config.Name = n;
        state.Save();
        Activity.Add("name on the glasses: " + n);
    }

    static void SetAutostart(bool on)
    {
        using var key = Registry.CurrentUser.CreateSubKey(RunKey);
        if (on) key.SetValue("GhostPC", $"\"{Application.ExecutablePath}\"");
        else key.DeleteValue("GhostPC", false);
    }
}
