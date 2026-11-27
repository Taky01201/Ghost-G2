// Folders (and later files) of this PC for the glasses: GET /files/list?path=  (empty path = This PC: the drives).
// Read-only. Hidden and system folders are left out.
namespace GhostPC;

public static class FilesModule
{
    public static object List(string? path)
    {
        if (string.IsNullOrWhiteSpace(path))
        {
            var drives = DriveInfo.GetDrives().Where(d => d.IsReady).Select(d => new
            {
                name = d.Name.TrimEnd('\\') + "  " + (string.IsNullOrEmpty(d.VolumeLabel) ? "Drive" : d.VolumeLabel),
                path = d.RootDirectory.FullName,
            }).ToList();
            return new { path = "", parent = (string?)null, folders = drives };
        }
        try
        {
            var dir = new DirectoryInfo(path);
            if (!dir.Exists) return new { error = "That folder doesn't exist." };
            var folders = dir.EnumerateDirectories()
                .Where(d => (d.Attributes & (FileAttributes.Hidden | FileAttributes.System)) == 0 && !d.Name.StartsWith("."))
                .OrderBy(d => d.Name, StringComparer.OrdinalIgnoreCase)
                .Take(300)
                .Select(d => new { name = d.Name, path = d.FullName })
                .ToList();
            return new { path = dir.FullName, parent = dir.Parent?.FullName ?? "", folders };
        }
        catch (UnauthorizedAccessException) { return new { error = "No access to this folder." }; }
        catch (Exception e) { return new { error = e.Message }; }
    }
}
