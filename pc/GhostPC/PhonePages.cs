// Documents, ChatGPT and To-do in Ghost PC (0.10.0). They show the iPhone's copy (PhoneSync) and send what you do
// here to the iPhone as commands; the iPhone does them (it owns the data and the OpenAI key) and sends the new state.
using System.Text.Json.Nodes;

namespace GhostPC;

/// Shared top: tag, title, the sync line.
abstract class PhonePage : GhostPage
{
    protected readonly Label syncLine = T.L("", 12, T.Sub, x: 24, y: 78, w: 900);
    int shownVersion = -1;
    int shownPending = -1;

    protected PhonePage(string tag, string title)
    {
        Controls.Add(T.L(tag, 10, T.Label, x: 24, y: 16));
        Controls.Add(T.L(title, 30, T.Hi, x: 22, y: 30));
        Controls.Add(syncLine);
    }

    public override void RefreshData()
    {
        syncLine.Text = PhoneSync.StatusLine();
        syncLine.ForeColor = PhoneSync.Updated == default || DateTime.Now - PhoneSync.Updated > TimeSpan.FromMinutes(2) ? T.Warn : T.Sub;
        if (PhoneSync.Version != shownVersion || PhoneSync.Pending != shownPending)
        {
            shownVersion = PhoneSync.Version;
            shownPending = PhoneSync.Pending;
            Rebuild();
        }
    }

    protected abstract void Rebuild();

    protected override void OnResize(EventArgs e)
    {
        base.OnResize(e);
        syncLine.Width = Math.Max(Width, T.Sc(950)) - T.Sc(48);
        Relayout();
        shownVersion = -1;   // rows get the new width on the next refresh
    }

    protected abstract void Relayout();

    /// A scrolling list of rows.
    protected static FlowLayoutPanel List() => new()
    {
        FlowDirection = FlowDirection.TopDown, WrapContents = false, AutoScroll = true, BackColor = T.Bg,
    };

    protected static Panel Row(int width, int height, Color? border = null)
    {
        var p = new Card(0, 0, 10, 10) { Border = border ?? T.Line };
        p.Size = new Size(width, height);
        p.Margin = new Padding(0, 0, 0, T.Sc(6));
        return p;
    }

    protected static readonly string FileFilter = "Documents (*.pdf;*.txt;*.md)|*.pdf;*.txt;*.md;*.markdown|All files|*.*";

    protected static JsonObject? FilePayload(string path, out string? error)
    {
        error = null;
        var info = new FileInfo(path);
        if (info.Length > 20_000_000) { error = $"{info.Name} is over 20 MB."; return null; }
        return new JsonObject { ["name"] = info.Name, ["data"] = Convert.ToBase64String(File.ReadAllBytes(path)) };
    }
}

// MARK: Documents

sealed class DocsPage : PhonePage
{
    readonly Button upload = T.B("+ UPLOAD FILE", 24, 106, 200, 40, filled: true);
    readonly Label hint = T.L("pdf · txt · md  →  read them on the glasses: Apps → Documents", 11, T.Label, x: 240, y: 118);
    readonly FlowLayoutPanel list = List();

    public DocsPage() : base("// APP · DOCUMENTS", "DOCUMENTS")
    {
        upload.Click += (_, _) => Upload();
        Controls.Add(upload);
        Controls.Add(hint);
        Controls.Add(list);
        Relayout();
    }

    protected override void Relayout()
    {
        list.SetBounds(T.Sc(24), T.Sc(160), Math.Max(Width, T.Sc(950)) - T.Sc(48), Math.Max(Height, T.Sc(700)) - T.Sc(184));
    }

    void Upload()
    {
        using var dlg = new OpenFileDialog { Filter = FileFilter, Multiselect = true, Title = "Documents for the glasses" };
        if (dlg.ShowDialog(this) != DialogResult.OK) return;
        foreach (var f in dlg.FileNames)
        {
            var body = FilePayload(f, out var err);
            if (body == null) { MessageBox.Show(err, "GhostProject"); continue; }
            PhoneSync.Enqueue("doc.add", "add document " + Path.GetFileName(f), body);
        }
        RefreshData();
    }

    protected override void Rebuild()
    {
        list.SuspendLayout();
        list.Controls.Clear();
        int w = list.ClientSize.Width - SystemInformation.VerticalScrollBarWidth - 2;
        foreach (var c in PhoneSync.PendingCommands().Where(c => c.Type == "doc.add"))
        {
            var r = Row(w, T.Sc(52), T.Warn);
            r.Controls.Add(T.L("↑ " + (string?)c.Body["name"], 13, T.Hi, x: 12, y: 8, w: 700));
            r.Controls.Add(T.L("waiting for the iPhone to take it…", 10, T.Warn, x: 12, y: 30));
            list.Controls.Add(r);
        }
        if (PhoneSync.Docs.Count == 0 && list.Controls.Count == 0)
            list.Controls.Add(T.L(PhoneSync.Updated == default ? "" : "No documents yet. Upload one.", 13, T.Sub));
        foreach (var d in PhoneSync.Docs)
        {
            var r = Row(w, T.Sc(56));
            var ext = Path.GetExtension(d.Name).TrimStart('.').ToUpperInvariant();
            r.Controls.Add(T.L(ext.Length is > 0 and <= 4 ? ext : "DOC", 10, T.OnHi, x: 12, y: 18));
            r.Controls[^1].BackColor = T.Hi;
            r.Controls.Add(T.L(d.Name, 13, T.Hi, x: 70, y: 8, w: (int)(w / T.S) - 230));
            r.Controls.Add(T.L($"{d.Chars:N0} characters · added {d.Added:yyyy-MM-dd}", 10, T.Sub, x: 70, y: 31));
            var del = T.B("REMOVE", 0, 12, 100, 32);
            del.Left = w - del.Width - T.Sc(12);
            var doc = d;
            del.Click += (_, _) =>
            {
                if (MessageBox.Show($"Remove \"{doc.Name}\" from the glasses?", "GhostProject", MessageBoxButtons.YesNo) != DialogResult.Yes) return;
                PhoneSync.Enqueue("doc.remove", "remove document " + doc.Name, new JsonObject { ["docId"] = doc.Id });
                RefreshData();
            };
            r.Controls.Add(del);
            list.Controls.Add(r);
        }
        list.ResumeLayout();
    }
}

// MARK: ChatGPT

sealed class ChatPage : PhonePage
{
    readonly Button newChat = T.B("+ NEW CHAT", 24, 106, 300, 40, filled: true);
    readonly FlowLayoutPanel convos = List();
    readonly Label convoTitle = T.L("", 16, T.Hi, x: 340, y: 112, w: 600);
    readonly RichTextBox transcript = new()
    {
        ReadOnly = true, BorderStyle = BorderStyle.None, BackColor = Color.FromArgb(10, 10, 10), ForeColor = T.Text,
        Font = T.F(14), DetectUrls = false, ScrollBars = RichTextBoxScrollBars.Vertical,
    };
    readonly TextBox input = new()
    {
        Multiline = true, BackColor = T.Panel, ForeColor = T.Hi, BorderStyle = BorderStyle.FixedSingle, Font = T.F(14),
        ScrollBars = ScrollBars.Vertical, PlaceholderText = "> type a message_   (Ctrl+Enter = send)",
    };
    readonly Button attach = T.B("ATTACH", 0, 0, 110, 40);
    readonly Button send = T.B("SEND ▶", 0, 0, 120, 40, filled: true);
    readonly Label attached = T.L("", 11, T.Sub, w: 600);
    readonly List<(string name, string path)> files = new();
    string? selected;            // convo id; null = new chat
    DateTime? waitingNew;        // sent into a new chat: select the newest convo when it arrives
    string shownKey = "";

    public ChatPage() : base("// APP · CHATGPT", "CHATGPT")
    {
        newChat.Click += (_, _) => { selected = null; waitingNew = null; Rebuild(); input.Focus(); };
        attach.Click += (_, _) => Attach();
        send.Click += (_, _) => Send();
        input.KeyDown += (_, e) => { if (e.Control && e.KeyCode == Keys.Enter) { e.SuppressKeyPress = true; Send(); } };
        Controls.AddRange(new Control[] { newChat, convos, convoTitle, transcript, input, attach, send, attached });
        Relayout();
    }

    protected override void Relayout()
    {
        int W = Math.Max(Width, T.Sc(950)), H = Math.Max(Height, T.Sc(700)), m = T.Sc(24);
        int left = T.Sc(300), x = m + left + T.Sc(16), rw = W - x - m;
        convos.SetBounds(m, T.Sc(156), left, H - T.Sc(156) - m);
        convoTitle.SetBounds(x, T.Sc(112), rw, T.Sc(28));
        int inputH = T.Sc(84);
        int bottom = H - m;
        attached.SetBounds(x, bottom - inputH - T.Sc(26), rw, T.Sc(22));
        input.SetBounds(x, bottom - inputH, rw - T.Sc(130), inputH);
        attach.SetBounds(x + rw - T.Sc(120), bottom - inputH, T.Sc(120), T.Sc(40));
        send.SetBounds(x + rw - T.Sc(120), bottom - T.Sc(40), T.Sc(120), T.Sc(40));
        transcript.SetBounds(x, T.Sc(150), rw, bottom - inputH - T.Sc(30) - T.Sc(150));
    }

    void Attach()
    {
        using var dlg = new OpenFileDialog { Filter = FileFilter, Multiselect = true, Title = "Attach to the message" };
        if (dlg.ShowDialog(this) != DialogResult.OK) return;
        foreach (var f in dlg.FileNames) files.Add((Path.GetFileName(f), f));
        attached.Text = "attached: " + string.Join(", ", files.Select(f => f.name)) + "   (click here to clear)";
        attached.Cursor = Cursors.Hand;
        attached.Click -= ClearFiles;
        attached.Click += ClearFiles;
    }

    void ClearFiles(object? s, EventArgs e) { files.Clear(); attached.Text = ""; }

    void Send()
    {
        var text = input.Text.Trim();
        if (text.Length == 0 && files.Count == 0) return;
        var arr = new JsonArray();
        foreach (var (_, path) in files)
        {
            var body = FilePayload(path, out var err);
            if (body == null) { MessageBox.Show(err, "GhostProject"); return; }
            arr.Add(body);
        }
        PhoneSync.Enqueue("chat.send", "ChatGPT: " + (text.Length > 40 ? text[..40] + "…" : text),
            new JsonObject { ["convo"] = selected, ["text"] = text, ["files"] = arr });
        if (selected == null) waitingNew = DateTime.Now.AddSeconds(-5);
        input.Clear();
        ClearFiles(null, EventArgs.Empty);
        RefreshData();
    }

    protected override void Rebuild()
    {
        if (waitingNew != null)
        {
            var fresh = PhoneSync.Convos.Where(c => c.Updated >= waitingNew).OrderByDescending(c => c.Updated).FirstOrDefault();
            if (fresh != null) { selected = fresh.Id; waitingNew = null; }
        }
        convos.SuspendLayout();
        convos.Controls.Clear();
        int w = convos.ClientSize.Width - SystemInformation.VerticalScrollBarWidth - 2;
        foreach (var c in PhoneSync.Convos)
        {
            bool sel = c.Id == selected;
            var r = Row(w, T.Sc(58), sel ? T.Hi : T.Line);
            r.BackColor = sel ? T.Hi : T.Panel;
            r.Cursor = Cursors.Hand;
            var title = T.L((c.Pending ? "● " : "") + c.Title, 12, sel ? T.OnHi : T.Hi, x: 10, y: 8, w: (int)(w / T.S) - 20, h: 20);
            var sub = T.L(c.Updated.ToString("MM-dd HH:mm") + $" · {c.Turns.Count} msgs", 10, sel ? T.OnHi : T.Sub, x: 10, y: 32);
            var id = c.Id;
            foreach (Control ctl in new Control[] { r, title, sub }) ctl.Click += (_, _) => { selected = id; waitingNew = null; Rebuild(); };
            r.Controls.Add(title);
            r.Controls.Add(sub);
            convos.Controls.Add(r);
        }
        convos.ResumeLayout();
        ShowTranscript();
    }

    void ShowTranscript()
    {
        var c = PhoneSync.Convos.FirstOrDefault(x => x.Id == selected);
        var waiting = PhoneSync.PendingCommands().Where(x => x.Type == "chat.send" && (string?)x.Body["convo"] == selected).ToList();
        var key = (c == null ? "new" : c.Id + c.Turns.Count + c.Pending + c.Error + c.Turns.LastOrDefault()?.Content.Length) + "|" + waiting.Count;
        if (key == shownKey) return;
        shownKey = key;
        convoTitle.Text = c?.Title ?? (waitingNew != null ? "new chat (waiting for the iPhone)" : "new chat");
        transcript.Clear();
        void Put(string text, Color color, bool bold = false)
        {
            transcript.SelectionStart = transcript.TextLength;
            transcript.SelectionColor = color;
            transcript.SelectionFont = T.F(bold ? 11 : 14, bold ? FontStyle.Bold : FontStyle.Regular);
            transcript.AppendText(text);
        }
        if (c == null && waiting.Count == 0) Put("Ask anything. It goes through your iPhone to ChatGPT (your key stays on the phone), and the chat shows up on the phone and the glasses too.\n", T.Sub);
        foreach (var t in c?.Turns ?? new())
        {
            bool you = t.Role == "user";
            Put((you ? "YOU" : "CHATGPT") + "\n", you ? T.Hi : T.Label, bold: true);
            if (t.Files.Count > 0) Put("📎 " + string.Join(", ", t.Files) + "\n", T.Sub);
            if (t.Images > 0) Put($"[{t.Images} photo{(t.Images == 1 ? "" : "s")}]\n", T.Sub);
            Put(t.Content.Trim() + "\n\n", you ? T.Hi : T.Text);
        }
        foreach (var w in waiting) Put("YOU (sending…)\n" + (string?)w.Body["text"] + "\n\n", T.Warn);
        if (c?.Pending == true) Put("ChatGPT is answering…\n", T.Sub);
        if (!string.IsNullOrEmpty(c?.Error)) Put("ERROR: " + c!.Error + "\n", T.Warn);
        transcript.SelectionStart = transcript.TextLength;
        transcript.ScrollToCaret();
    }
}

// MARK: To-do

sealed class TodoPage : PhonePage
{
    readonly TextBox input = new() { BackColor = T.Panel, ForeColor = T.Hi, BorderStyle = BorderStyle.FixedSingle, Font = T.F(15), PlaceholderText = "> add a to-do_" };
    readonly Button add = T.B("ADD", 0, 0, 100, 36, filled: true);
    readonly Button clear = T.B("CLEAR DONE", 0, 0, 150, 36);
    readonly FlowLayoutPanel list = List();

    public TodoPage() : base("// APP · TO-DO", "TO-DO")
    {
        add.Click += (_, _) => Add();
        input.KeyDown += (_, e) => { if (e.KeyCode == Keys.Enter) { e.SuppressKeyPress = true; Add(); } };
        clear.Click += (_, _) => { PhoneSync.Enqueue("todo.clearDone", "clear done to-dos", new JsonObject()); RefreshData(); };
        Controls.AddRange(new Control[] { input, add, clear, list });
        Relayout();
    }

    protected override void Relayout()
    {
        int W = Math.Max(Width, T.Sc(950)), H = Math.Max(Height, T.Sc(700)), m = T.Sc(24);
        input.SetBounds(m, T.Sc(110), W - 2 * m - T.Sc(270), T.Sc(36));
        add.SetBounds(W - m - T.Sc(260), T.Sc(110), T.Sc(100), T.Sc(36));
        clear.SetBounds(W - m - T.Sc(150), T.Sc(110), T.Sc(150), T.Sc(36));
        list.SetBounds(m, T.Sc(162), W - 2 * m, H - T.Sc(162) - m);
    }

    void Add()
    {
        var text = input.Text.Trim();
        if (text.Length == 0) return;
        PhoneSync.Enqueue("todo.add", "to-do: " + text, new JsonObject { ["text"] = text });
        input.Clear();
        RefreshData();
    }

    protected override void Rebuild()
    {
        list.SuspendLayout();
        list.Controls.Clear();
        int w = list.ClientSize.Width - SystemInformation.VerticalScrollBarWidth - 2;
        foreach (var c in PhoneSync.PendingCommands().Where(c => c.Type == "todo.add"))
        {
            var r = Row(w, T.Sc(46), T.Warn);
            r.Controls.Add(T.L("[ ]  " + (string?)c.Body["text"] + "   (waiting for the iPhone…)", 14, T.Warn, x: 12, y: 12));
            list.Controls.Add(r);
        }
        foreach (var t in PhoneSync.Todos.OrderBy(t => t.Done))
        {
            var r = Row(w, T.Sc(46));
            var box = T.B(t.Done ? "[x]" : "[ ]", 8, 6, 54, 34);
            var todo = t;
            box.Click += (_, _) => { PhoneSync.Enqueue("todo.toggle", (todo.Done ? "undo: " : "done: ") + todo.Text, new JsonObject { ["todoId"] = todo.Id }); RefreshData(); };
            var text = T.L(t.Text, 14, t.Done ? T.Dim : T.Hi, x: 76, y: 12, w: (int)(w / T.S) - 160);
            if (t.Done) text.Font = T.F(14, FontStyle.Strikeout);
            var del = T.B("✕", 0, 6, 44, 34);
            del.Left = w - del.Width - T.Sc(8);
            del.Click += (_, _) => { PhoneSync.Enqueue("todo.remove", "remove to-do: " + todo.Text, new JsonObject { ["todoId"] = todo.Id }); RefreshData(); };
            r.Controls.Add(box);
            r.Controls.Add(text);
            r.Controls.Add(del);
            list.Controls.Add(r);
        }
        if (list.Controls.Count == 0) list.Controls.Add(T.L(PhoneSync.Updated == default ? "" : "Nothing to do.", 13, T.Sub));
        list.ResumeLayout();
    }
}
