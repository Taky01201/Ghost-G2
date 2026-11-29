// Ghost PC look (redesign 0.9.0, same as the phone app 0.29.0): near black, grey (not green, not white), monospace,
// square 1 px borders, the binary skull faint in the corner, scanlines, amber = warnings.
// Design: https://claude.ai/artifact/NQityGai5tNqppDd3r3Kbn ("v2 PC" boards).
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

namespace GhostPC;

static class T
{
    public static readonly Color Bg = Color.FromArgb(5, 5, 5);
    public static readonly Color Side = Color.FromArgb(8, 8, 8);
    public static readonly Color Panel = Color.FromArgb(18, 18, 18);
    public static readonly Color Line = Color.FromArgb(58, 58, 58);
    public static readonly Color Line2 = Color.FromArgb(38, 38, 38);
    public static readonly Color Text = Color.FromArgb(181, 181, 181);
    public static readonly Color Hi = Color.FromArgb(189, 189, 189);
    public static readonly Color Label = Color.FromArgb(124, 124, 124);
    public static readonly Color Sub = Color.FromArgb(148, 148, 148);
    public static readonly Color Dim = Color.FromArgb(119, 119, 119);
    public static readonly Color Warn = Color.FromArgb(255, 181, 71);
    public static readonly Color OnHi = Color.FromArgb(10, 10, 10);

    static readonly string Mono = PickFont("Cascadia Mono", "Consolas");

    /// UI scale (0.10.0, Taki: "text is small af"): the screen's scaling (150% on his laptop) x the chosen text size,
    /// capped so the smallest window (1180 x 700 at scale 1) still fits the screen. Every size goes through Sc().
    public static float S { get; private set; } = 1f;
    public static int Sc(float v) => (int)Math.Round(v * S);

    public static void InitScale(float textSize)
    {
        float dpi = 1f;
        try { using var g = Graphics.FromHwnd(IntPtr.Zero); dpi = g.DpiX / 96f; } catch { }
        var wa = Screen.PrimaryScreen?.WorkingArea ?? new Rectangle(0, 0, 1920, 1080);
        float fit = Math.Min((wa.Width - 20) / 1196f, (wa.Height - 10) / 745f);
        S = Math.Max(1f, Math.Min(dpi * textSize, fit));
    }

    public static Font F(float px, FontStyle style = FontStyle.Regular) => new(Mono, px * S, style, GraphicsUnit.Pixel);

    static string PickFont(params string[] names)
    {
        foreach (var n in names)
        {
            using var f = new Font(n, 12);
            if (f.Name.Equals(n, StringComparison.OrdinalIgnoreCase)) return n;
        }
        return FontFamily.GenericMonospace.Name;
    }

    /// The skull (embedded icon-source.png), grey and faint, made once.
    public static readonly Image? Skull = MakeSkull();

    static Image? MakeSkull()
    {
        try
        {
            using var s = typeof(T).Assembly.GetManifestResourceStream("skull.png");
            if (s == null) return null;
            using var src = Image.FromStream(s);
            var bmp = new Bitmap(620, 620);
            using var g = Graphics.FromImage(bmp);
            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
            const float a = 0.08f;   // faint
            var gray = new ColorMatrix(new[]
            {
                new[] { 0.3f, 0.3f, 0.3f, 0, 0 }, new[] { 0.59f, 0.59f, 0.59f, 0, 0 }, new[] { 0.11f, 0.11f, 0.11f, 0, 0 },
                new[] { 0f, 0, 0, a, 0 }, new[] { 0f, 0, 0, 0, 1 },
            });
            using var ia = new ImageAttributes();
            ia.SetColorMatrix(gray);
            g.DrawImage(src, new Rectangle(0, 0, 620, 620), 0, 0, src.Width, src.Height, GraphicsUnit.Pixel, ia);
            return bmp;
        }
        catch { return null; }
    }

    /// Windows 11 dark title bar.
    public static void DarkTitleBar(IntPtr hwnd)
    {
        try { int on = 1; DwmSetWindowAttribute(hwnd, 20, ref on, sizeof(int)); } catch { }
    }

    [DllImport("dwmapi.dll")]
    static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);

    public static Label L(string text, float px, Color color, FontStyle style = FontStyle.Regular, int x = 0, int y = 0, int w = 0, int h = 0)
    {
        var l = new Label { Text = text, Font = F(px, style), ForeColor = color, BackColor = Color.Transparent, Location = new Point(Sc(x), Sc(y)) };
        if (w > 0) { l.AutoSize = false; l.Size = new Size(Sc(w), h > 0 ? Sc(h) : Sc(px * 1.5f + 4)); }
        else l.AutoSize = true;
        return l;
    }

    public static Button B(string text, int x, int y, int w, int h = 34, bool filled = false)
    {
        var b = new Button
        {
            Text = text, Location = new Point(Sc(x), Sc(y)), Size = new Size(Sc(w), Sc(h)), FlatStyle = FlatStyle.Flat, Font = F(12, filled ? FontStyle.Bold : FontStyle.Regular),
            ForeColor = filled ? OnHi : Hi, BackColor = filled ? Hi : Panel, Cursor = Cursors.Hand, TabStop = true,
        };
        b.FlatAppearance.BorderColor = filled ? Hi : Line;
        b.FlatAppearance.MouseOverBackColor = filled ? Color.FromArgb(210, 210, 210) : Color.FromArgb(30, 30, 30);
        return b;
    }
}

/// A page: near-black background, the skull bottom right, scanlines. Child labels are transparent over it.
class GhostPage : Panel
{
    public GhostPage()
    {
        DoubleBuffered = true;
        BackColor = T.Bg;
        Dock = DockStyle.Fill;
    }

    /// Called twice a second while the page is shown.
    public virtual void RefreshData() { }

    protected override void OnPaintBackground(PaintEventArgs e)
    {
        var g = e.Graphics;
        g.Clear(T.Bg);
        int sk = T.Sc(620);
        if (T.Skull != null) g.DrawImage(T.Skull, Width - sk + T.Sc(110), Height - sk + T.Sc(150), sk, sk);
        using var scan = new SolidBrush(Color.FromArgb(70, 0, 0, 0));
        for (int y = 2; y < Height; y += 3) g.FillRectangle(scan, 0, y, Width, 1);
    }
}

/// A square bordered box.
class Card : Panel
{
    [System.ComponentModel.DesignerSerializationVisibility(System.ComponentModel.DesignerSerializationVisibility.Hidden)] public Color Border { get; set; } = T.Line;
    public Card(int x, int y, int w, int h)
    {
        DoubleBuffered = true;
        Location = new Point(T.Sc(x), T.Sc(y));
        Size = new Size(T.Sc(w), T.Sc(h));
        BackColor = T.Panel;
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        base.OnPaint(e);
        using var p = new Pen(Border);
        e.Graphics.DrawRectangle(p, 0, 0, Width - 1, Height - 1);
    }
}

/// One entry of the left menu.
class NavItem : Control
{
    [System.ComponentModel.DesignerSerializationVisibility(System.ComponentModel.DesignerSerializationVisibility.Hidden)] public bool Selected { get; set; }
    [System.ComponentModel.DesignerSerializationVisibility(System.ComponentModel.DesignerSerializationVisibility.Hidden)] public string Badge { get; set; } = "";
    [System.ComponentModel.DesignerSerializationVisibility(System.ComponentModel.DesignerSerializationVisibility.Hidden)] public bool Soon { get; set; }
    [System.ComponentModel.DesignerSerializationVisibility(System.ComponentModel.DesignerSerializationVisibility.Hidden)] public string Glyph { get; set; } = "";

    public NavItem()
    {
        DoubleBuffered = true;
        Cursor = Cursors.Hand;
        Height = T.Sc(40);
        TabStop = true;
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.ClearTypeGridFit;
        g.Clear(Selected ? T.Hi : T.Side);
        var fg = Selected ? T.OnHi : (Soon ? T.Dim : T.Text);
        using var f = T.F(13, Selected ? FontStyle.Bold : FontStyle.Regular);
        using var small = T.F(10);
        int ty = (Height - TextRenderer.MeasureText("Ag", f).Height) / 2;
        TextRenderer.DrawText(g, Glyph, f, new Point(T.Sc(16), ty), fg);
        TextRenderer.DrawText(g, Text, f, new Point(T.Sc(42), ty), fg);
        if (Soon)
        {
            var r = new Rectangle(Width - T.Sc(58), (Height - T.Sc(16)) / 2, T.Sc(42), T.Sc(16));
            using var p = new Pen(T.Warn);
            g.DrawRectangle(p, r);
            TextRenderer.DrawText(g, "SOON", small, r, T.Warn, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
        }
        else if (Badge.Length > 0)
        {
            var size = TextRenderer.MeasureText(Badge, small);
            TextRenderer.DrawText(g, Badge, small, new Point(Width - size.Width - T.Sc(14), (Height - size.Height) / 2), Selected ? T.OnHi : T.Sub);
        }
        if (Focused) { using var p = new Pen(T.Sub) { DashStyle = DashStyle.Dot }; g.DrawRectangle(p, 1, 1, Width - 3, Height - 3); }
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        if (e.KeyCode is Keys.Enter or Keys.Space) OnClick(EventArgs.Empty);
        base.OnKeyDown(e);
    }
    protected override void OnGotFocus(EventArgs e) { Invalidate(); base.OnGotFocus(e); }
    protected override void OnLostFocus(EventArgs e) { Invalidate(); base.OnLostFocus(e); }
}
