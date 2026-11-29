// Ghost PC: open it, and the GhostProject app on the iPhone (and so the glasses) can connect to this PC over Tailscale.
// Redesign 0.9.0: a dark window with the apps menu on the left (like the phone app), pages on the right.
// Closing the window keeps Ghost PC in the tray.
namespace GhostPC;

static class Program
{
    [STAThread]
    static void Main()
    {
        using var single = new Mutex(true, "GhostPC-single-instance", out var first);
        if (!first)
        {
            MessageBox.Show("GhostProject is already running (see the tray, next to the clock).", "GhostProject");
            return;
        }
        ApplicationConfiguration.Initialize();
        var state = new GhostState();
        T.InitScale(state.Config.TextSize);
        var server = new GhostServer(state);
        server.StartAsync().GetAwaiter().GetResult();
        Activity.Add(state.ServerError == null ? $"server listening on :{state.Config.Port}" : "server problem: " + state.ServerError);
        Application.Run(new MainForm(state));
        server.StopAsync().GetAwaiter().GetResult();
    }
}

sealed class MainForm : Form
{
    readonly GhostState state;
    readonly Panel side = new() { Dock = DockStyle.Left, Width = T.Sc(230), BackColor = T.Side };
    readonly Panel content = new() { Dock = DockStyle.Fill, BackColor = T.Bg };
    readonly List<(NavItem item, GhostPage page)> apps = new();
    readonly Label sideStatus = T.L("", 10, T.Label, w: 210, h: 48);
    readonly Label brand = T.L("GHOST_OS█", 24, T.Hi, x: 62, y: 16);
    readonly NotifyIcon tray = new() { Icon = AppIcon, Text = "GhostProject", Visible = true };
    static readonly Icon AppIcon = Icon.ExtractAssociatedIcon(Application.ExecutablePath) ?? SystemIcons.Application;
    GhostPage? current;
    bool quitting;
    readonly Dictionary<string, bool> wasConnected = new();

    public MainForm(GhostState state)
    {
        this.state = state;
        Text = $"GhostProject // PC node · v{GhostState.Version}";
        Icon = AppIcon;
        FormBorderStyle = FormBorderStyle.Sizable;   // 0.9.1: resize, maximize, F11 = full screen
        MaximizeBox = true;
        ClientSize = new Size(T.Sc(1180), T.Sc(700));
        MinimumSize = Size;
        KeyPreview = true;
        if (state.Config.Maximized) WindowState = FormWindowState.Maximized;
        BackColor = T.Bg;
        StartPosition = FormStartPosition.CenterScreen;

        Controls.Add(content);
        Controls.Add(side);
        side.Paint += (_, e) => { using var p = new Pen(T.Line); e.Graphics.DrawLine(p, side.Width - 1, 0, side.Width - 1, side.Height); };

        var burger = T.B("≡", 14, 14, 38, 38);
        burger.Font = T.F(20);
        burger.Click += (_, _) => Collapse(side.Width > T.Sc(100));
        side.Controls.Add(burger);
        side.Controls.Add(brand);
        side.Controls.Add(new Panel { Location = new Point(0, T.Sc(64)), Size = new Size(T.Sc(230), 1), BackColor = T.Line2 });

        var tailscale = new TailscalePage(state);
        Add("⌂", "Home", new HomePage(state, () => Open(tailscale)));
        Add("▤", "Documents", new DocsPage());
        Add("▭", "ChatGPT", new ChatPage());
        Add("√", "To-do", new TodoPage());
        Add(">_", "Claude", new ClaudePage());
        Add("↗", "Trading", new TradingPage());
        Add("⋮", "Tailscale", tailscale);
        var transfer = Add("⇅", "File transfer", new InfoPage("// APP 07", "FILE TRANSFER", "MODULE NOT LOADED",
            "error 0x404: file_transfer: not built yet\nComing later: phone ⇄ laptop ⇄ home PC, over Tailscale.\n[░░░░░░░░░░░░░░░░] 0%█", true));
        transfer.Soon = true;
        var system = Add("⚙", "System", new SystemPage(state, Quit, Restart));

        int y = T.Sc(76);
        foreach (var (item, _) in apps)
        {
            if (item == system) continue;
            item.Location = new Point(0, y);
            y += T.Sc(42);
        }
        system.Location = new Point(0, ClientSize.Height - T.Sc(100));
        system.Anchor = AnchorStyles.Left | AnchorStyles.Bottom;
        sideStatus.Location = new Point(T.Sc(14), ClientSize.Height - T.Sc(54));
        sideStatus.Anchor = AnchorStyles.Left | AnchorStyles.Bottom;
        side.Controls.Add(new Panel
        {
            Location = new Point(0, ClientSize.Height - T.Sc(104)), Size = new Size(T.Sc(230), 1), BackColor = T.Line2,
            Anchor = AnchorStyles.Left | AnchorStyles.Bottom,
        });
        side.Controls.Add(sideStatus);

        tray.DoubleClick += (_, _) => ShowWindow();
        var menu = new ContextMenuStrip();
        menu.Items.Add("Open GhostProject", null, (_, _) => ShowWindow());
        menu.Items.Add("Quit", null, (_, _) => Quit());
        tray.ContextMenuStrip = menu;

        Open(apps[0].page);
        var timer = new System.Windows.Forms.Timer { Interval = 500 };
        timer.Tick += (_, _) => Tick();
        timer.Start();
        Updater.Start(() => BeginInvoke(Quit));
    }

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        T.DarkTitleBar(Handle);
    }

    // F11 = full screen (no frame, over the taskbar), Esc / F11 = back.
    FormWindowState beforeFull;
    bool full;

    protected override void OnKeyDown(KeyEventArgs e)
    {
        if (e.KeyCode == Keys.F11 || (e.KeyCode == Keys.Escape && full))
        {
            ToggleFull();
            e.Handled = true;
        }
        base.OnKeyDown(e);
    }

    void ToggleFull()
    {
        full = !full;
        if (full)
        {
            beforeFull = WindowState;
            WindowState = FormWindowState.Normal;   // needed so the frameless maximize covers the taskbar
            FormBorderStyle = FormBorderStyle.None;
            WindowState = FormWindowState.Maximized;
        }
        else
        {
            FormBorderStyle = FormBorderStyle.Sizable;
            WindowState = beforeFull;
            T.DarkTitleBar(Handle);
        }
    }

    protected override void OnResizeEnd(EventArgs e) { base.OnResizeEnd(e); RememberMaximized(); }

    protected override void OnSizeChanged(EventArgs e) { base.OnSizeChanged(e); RememberMaximized(); }

    void RememberMaximized()
    {
        if (full || WindowState == FormWindowState.Minimized || !IsHandleCreated) return;
        bool max = WindowState == FormWindowState.Maximized;
        if (max == state.Config.Maximized) return;
        state.Config.Maximized = max;
        state.Save();
    }

    NavItem Add(string glyph, string name, GhostPage page)
    {
        var item = new NavItem { Text = name, Glyph = glyph, Width = T.Sc(230) };
        item.Click += (_, _) => Open(page);
        side.Controls.Add(item);
        apps.Add((item, page));
        return item;
    }

    void Open(GhostPage page)
    {
        if (current == page) return;
        content.Controls.Clear();
        content.Controls.Add(page);
        current = page;
        foreach (var (item, p) in apps) { item.Selected = p == page; item.Invalidate(); }
        page.RefreshData();
    }

    void Collapse(bool collapse)
    {
        side.Width = T.Sc(collapse ? 66 : 230);
        brand.Visible = !collapse;
        sideStatus.Visible = !collapse;
        foreach (var (item, _) in apps) item.Width = side.Width;
        side.Invalidate();
    }

    void Tick()
    {
        current?.RefreshData();
        var now = DateTime.UtcNow;
        foreach (var d in state.Config.Devices)   // phones coming and going → the activity log
        {
            bool on = state.LastSeen.TryGetValue(d.Name, out var t) && now - t < TimeSpan.FromSeconds(10);
            if (wasConnected.TryGetValue(d.Name, out var was) && was != on) Activity.Add($"{d.Name} {(on ? "connected" : "went away")}");
            wasConnected[d.Name] = on;
        }
        int online = wasConnected.Values.Count(v => v);
        var ip = GhostState.TailscaleAddress();
        sideStatus.Text = $"NODE {state.Config.Name.ToUpperInvariant()}\n{ip ?? "no tailscale"}:{state.Config.Port}\n" +
                          (state.ServerError == null ? $"● LISTENING · {online} phone{(online == 1 ? "" : "s")}" : "○ SERVER DOWN");
        sideStatus.ForeColor = state.ServerError == null && ip != null ? T.Label : T.Warn;
        foreach (var (item, page) in apps)
        {
            string badge = page switch
            {
                TradingPage => TradingModule.Status() == "live" ? "LIVE" : "",
                DocsPage => PhoneSync.Updated == default ? "" : PhoneSync.Docs.Count.ToString(),
                ChatPage => PhoneSync.Convos.Any(c => c.Pending) ? "● busy" : (PhoneSync.Updated == default ? "" : PhoneSync.Convos.Count.ToString()),
                TodoPage => PhoneSync.Todos.Count(t => !t.Done) is var n && n > 0 ? $"{n} open" : "",
                TailscalePage => ip != null ? "UP" : "OFF",
                _ => "",
            };
            if (badge != item.Badge) { item.Badge = badge; item.Invalidate(); }
        }
    }

    void ShowWindow()
    {
        Show();
        WindowState = FormWindowState.Normal;
        Activate();
    }

    /// Start again (after a text size change): a small script waits for this process to end, then starts the exe.
    public void Restart()
    {
        var dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "GhostPC");
        Directory.CreateDirectory(dir);
        var pid = Environment.ProcessId;
        var script = Path.Combine(dir, "restart.cmd");
        File.WriteAllText(script, $"""
            @echo off
            :wait
            tasklist /FI "PID eq {pid}" | find "{pid}" >nul && (timeout /t 1 /nobreak >nul & goto wait)
            start "" "{Application.ExecutablePath}"
            """);
        System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("cmd.exe", $"/c \"{script}\"")
        {
            UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = dir,
        });
        Quit();
    }

    void Quit()
    {
        quitting = true;
        Close();
    }

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        // The X keeps Ghost PC running in the tray (the glasses stay connected). Quit = tray menu or System.
        if (!quitting && e.CloseReason == CloseReason.UserClosing)
        {
            e.Cancel = true;
            Hide();
            tray.ShowBalloonTip(2000, "GhostProject", "Still running here. Right-click → Quit to stop it.", ToolTipIcon.Info);
            return;
        }
        tray.Visible = false;
        base.OnFormClosing(e);
    }
}
