// What the glasses show right now, sent by the Ghost OS phone app (POST /lens, at most 2 frames a second) and drawn
// in the Ghost PC window 1:1 (576 x 288). Text uses Segoe UI (the glasses' own font isn't available here), so the
// letters look a little different; positions and line breaks are the real ones.
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Text.Json.Nodes;

namespace GhostPC;

public static class LensFrame
{
    public sealed record El(string Id, string Type, int X, int Y, int W, int H, int Border, int Radius, string Text, string? Key);

    static readonly object Gate = new();
    static List<El> elements = new();
    static readonly Dictionary<string, (string Key, Image Img)> Images = new();
    public static DateTime Updated { get; private set; }
    public static string From { get; private set; } = "";

    public static void Update(JsonNode? root, string from)
    {
        var list = new List<El>();
        foreach (var e in root?["elements"]?.AsArray() ?? new JsonArray())
        {
            if (e == null) continue;
            int I(string k) { try { return e[k]?.GetValue<int>() ?? 0; } catch { return 0; } }
            var el = new El((string?)e["id"] ?? "", (string?)e["type"] ?? "text", I("x"), I("y"), I("w"), I("h"),
                I("border"), I("radius"), (string?)e["text"] ?? "", (string?)e["key"]);
            list.Add(el);
            if ((string?)e["png"] is string png && el.Key != null)
            {
                try
                {
                    var img = Image.FromStream(new MemoryStream(Convert.FromBase64String(png)));
                    lock (Gate) Images[el.Id] = (el.Key, img);
                }
                catch { }
            }
        }
        lock (Gate) elements = list;
        From = from;
        Updated = DateTime.Now;
    }

    public static Bitmap Render()
    {
        var bmp = new Bitmap(576, 288);
        using var g = Graphics.FromImage(bmp);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
        g.Clear(Color.Black);
        var green = Color.FromArgb(90, 255, 115);
        using var pen = new Pen(green, 2);
        using var brush = new SolidBrush(green);
        using var font = new Font("Segoe UI", 19, GraphicsUnit.Pixel);
        // tint pictures green, like the lens
        var tint = new ColorMatrix(new[]
        {
            new[] { 0.35f, 0, 0, 0, 0 }, new[] { 0, 1f, 0, 0, 0 }, new[] { 0, 0, 0.45f, 0, 0 },
            new[] { 0f, 0, 0, 1, 0 }, new[] { 0f, 0, 0, 0, 1 },
        });
        using var attrs = new ImageAttributes();
        attrs.SetColorMatrix(tint);
        List<El> els;
        lock (Gate) els = elements;
        foreach (var e in els)
        {
            var r = new Rectangle(e.X, e.Y, e.W, e.H);
            if (e.Type == "image")
            {
                (string Key, Image Img) hit;
                bool have;
                lock (Gate) have = Images.TryGetValue(e.Id, out hit);
                if (have && hit.Key == e.Key)
                    g.DrawImage(hit.Img, r, 0, 0, hit.Img.Width, hit.Img.Height, GraphicsUnit.Pixel, attrs);
                continue;
            }
            if (e.Border > 0)
            {
                using var path = RoundRect(Rectangle.Inflate(r, -e.Border / 2 - 1, -e.Border / 2 - 1), e.Radius);
                pen.Width = e.Border;
                g.DrawPath(pen, path);
            }
            if (string.IsNullOrWhiteSpace(e.Text)) continue;
            g.SetClip(r);
            var lines = e.Text.Split('\n');
            for (int i = 0; i < lines.Length; i++)
            {
                int y = e.Y + 4 + i * 27;
                if (y > e.Y + e.H) break;
                g.DrawString(lines[i], font, brush, e.X + 4, y);
            }
            g.ResetClip();
        }
        return bmp;
    }

    static GraphicsPath RoundRect(Rectangle r, int radius)
    {
        var p = new GraphicsPath();
        int d = Math.Max(1, Math.Min(radius * 2, Math.Min(r.Width, r.Height)));
        p.AddArc(r.X, r.Y, d, d, 180, 90);
        p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }
}
