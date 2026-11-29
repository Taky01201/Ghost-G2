// The "tail -f" box in the Ghost PC window: the last things that happened (pairing, Claude, files, updates,
// phones coming and going). Kept in memory only.
namespace GhostPC;

static class Activity
{
    static readonly object Gate = new();
    static readonly List<string> Lines = new();

    public static void Add(string s)
    {
        lock (Gate)
        {
            Lines.Add($"[{DateTime.Now:HH:mm:ss}] {s}");
            if (Lines.Count > 200) Lines.RemoveAt(0);
        }
    }

    public static List<string> Last(int n)
    {
        lock (Gate) return Lines.Skip(Math.Max(0, Lines.Count - n)).ToList();
    }
}
