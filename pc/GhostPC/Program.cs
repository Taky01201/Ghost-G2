// Ghost PC: open it, and the Ghost OS app on the iPhone (and so the glasses) can connect to this PC over Tailscale.
// The window shows the Tailscale address and the pairing code; closing the window keeps Ghost PC in the tray.
using Microsoft.Win32;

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
        var server = new GhostServer(state);
        server.StartAsync().GetAwaiter().GetResult();
        Application.Run(new MainForm(state, server));
        server.StopAsync().GetAwaiter().GetResult();
    }
}

sealed class MainForm : Form
{
    readonly GhostState state;
    readonly GhostServer server;
    readonly Label address = new() { AutoSize = true, Font = new Font("Segoe UI", 11) };
    readonly Label code = new() { AutoSize = true, Font = new Font("Consolas", 26, FontStyle.Bold) };
    readonly Label phones = new() { AutoSize = true, Font = new Font("Segoe UI", 10) };
    readonly Label error = new() { AutoSize = true, ForeColor = Color.Firebrick, MaximumSize = new Size(420, 0) };
    readonly TextBox name = new() { Width = 200 };
    readonly CheckBox autostart = new() { Text = "Start with Windows", AutoSize = true };
    readonly PictureBox lens = new() { Width = 576, Height = 288, BackColor = Color.Black, Margin = new Padding(0, 8, 0, 0) };
    readonly Label lensInfo = new() { AutoSize = true, ForeColor = Color.Gray };
    readonly Label update = new() { AutoSize = true, ForeColor = Color.Gray, MaximumSize = new Size(420, 0), Margin = new Padding(0, 12, 0, 0) };
    DateTime lensShown;
    readonly NotifyIcon tray = new() { Icon = AppIcon, Text = "GhostProject", Visible = true };
    static readonly Icon AppIcon = Icon.ExtractAssociatedIcon(Application.ExecutablePath) ?? SystemIcons.Application;
    bool quitting;

    const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";

    public MainForm(GhostState state, GhostServer server)
    {
        this.state = state;
        this.server = server;
        Text = $"GhostProject {GhostState.Version}";
        Icon = AppIcon;
        FormBorderStyle = FormBorderStyle.FixedSingle;
        MaximizeBox = false;
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;
        Padding = new Padding(16);

        var panel = new FlowLayoutPanel { FlowDirection = FlowDirection.TopDown, AutoSize = true, WrapContents = false };
        panel.Controls.Add(new Label { Text = "GhostProject", AutoSize = true, Font = new Font("Segoe UI", 16, FontStyle.Bold) });
        panel.Controls.Add(lens);        // what the glasses show right now (sent by the phone)
        panel.Controls.Add(lensInfo);
        panel.Controls.Add(address);
        panel.Controls.Add(new Label { Text = "Pairing code (iPhone: Ghost OS → Settings → Computers):", AutoSize = true, Margin = new Padding(0, 12, 0, 0) });
        panel.Controls.Add(code);
        panel.Controls.Add(phones);
        var nameRow = new FlowLayoutPanel { AutoSize = true, Margin = new Padding(0, 12, 0, 0) };
        nameRow.Controls.Add(new Label { Text = "Name on the glasses:", AutoSize = true, Margin = new Padding(0, 6, 6, 0) });
        name.Text = state.Config.Name;
        name.Leave += (_, _) => SaveName();
        name.KeyDown += (_, e) => { if (e.KeyCode == Keys.Enter) SaveName(); };
        nameRow.Controls.Add(name);
        panel.Controls.Add(nameRow);
        autostart.Checked = Registry.CurrentUser.OpenSubKey(RunKey)?.GetValue("GhostPC") != null;
        if (autostart.Checked) SetAutostart(true);   // the exe was renamed to GhostProject.exe: refresh the path
        autostart.CheckedChanged += (_, _) => SetAutostart(autostart.Checked);
        panel.Controls.Add(autostart);
        var forget = new Button { Text = "Forget all phones", AutoSize = true, Margin = new Padding(0, 8, 0, 0) };
        forget.Click += (_, _) =>
        {
            foreach (var d in state.Config.Devices.ToList()) state.Forget(d.Name);
            Refresh();
        };
        panel.Controls.Add(forget);
        panel.Controls.Add(update);   // self-update from GitHub (Updater.cs)
        var check = new Button { Text = "Check for updates now", AutoSize = true };
        check.Click += (_, _) => Updater.CheckNow();
        panel.Controls.Add(check);
        panel.Controls.Add(error);
        Controls.Add(panel);

        tray.DoubleClick += (_, _) => ShowWindow();
        var menu = new ContextMenuStrip();
        menu.Items.Add("Open GhostProject", null, (_, _) => ShowWindow());
        menu.Items.Add("Quit", null, (_, _) => { quitting = true; Close(); });
        tray.ContextMenuStrip = menu;

        var timer = new System.Windows.Forms.Timer { Interval = 250 };
        timer.Tick += (_, _) => Refresh();
        timer.Start();
        Refresh();
        Updater.Start(() => BeginInvoke(() => { quitting = true; Close(); }));
    }

    void SaveName()
    {
        var n = name.Text.Trim();
        if (n.Length == 0 || n == state.Config.Name) return;
        state.Config.Name = n;
        state.Save();
    }

    void ShowWindow()
    {
        Show();
        WindowState = FormWindowState.Normal;
        Activate();
    }

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        // The X keeps Ghost PC running in the tray (the glasses stay connected). Quit = tray menu.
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

    new void Refresh()
    {
        if (LensFrame.Updated != lensShown)
        {
            lensShown = LensFrame.Updated;
            var old = lens.Image;
            lens.Image = LensFrame.Render();
            old?.Dispose();
        }
        lensInfo.Text = lensShown == default ? "Glasses preview: nothing received yet (Ghost OS sends it while connected)."
            : $"Glasses preview from {LensFrame.From}, {lensShown:HH:mm:ss}";
        var ts = GhostState.TailscaleAddress();
        address.Text = ts != null
            ? $"Tailscale address: {ts}   (port {state.Config.Port})"
            : "Tailscale is not running on this PC. Install / log in at tailscale.com.";
        code.Text = state.PairingCode;
        var now = DateTime.UtcNow;
        phones.Text = state.Config.Devices.Count == 0
            ? "No phone paired yet."
            : string.Join("\n", state.Config.Devices.Select(d =>
                d.Name + ": " + (state.LastSeen.TryGetValue(d.Name, out var t) && now - t < TimeSpan.FromSeconds(10)
                    ? "CONNECTED"
                    : "paired, not connected")));
        update.Text = Updater.Status;
        error.Text = state.ServerError != null ? "Server problem: " + state.ServerError : "";
    }

    static void SetAutostart(bool on)
    {
        using var key = Registry.CurrentUser.CreateSubKey(RunKey);
        if (on) key.SetValue("GhostPC", $"\"{Application.ExecutablePath}\"");
        else key.DeleteValue("GhostPC", false);
    }
}
