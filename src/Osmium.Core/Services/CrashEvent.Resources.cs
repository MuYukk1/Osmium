using System.Reflection;
using System.Text.RegularExpressions;

namespace Osmium.Core.Services;

internal static partial class CrashEvent
{
    private static (string Resource, List<string> Missing) InspectResources(Exception error)
    {
        string resource = "";
        var missing = new List<string>();
        try
        {
            bool inspect = false;
            string? file = null;
            int depth = 0;
            for (Exception? current = error; current != null && depth++ < 5; current = current.InnerException)
            {
                file ??= current switch
                {
                    FileNotFoundException notFound => notFound.FileName,
                    FileLoadException load => load.FileName,
                    BadImageFormatException format => format.FileName,
                    _ => null
                };
                if (current is FileNotFoundException or FileLoadException or DirectoryNotFoundException or DllNotFoundException or BadImageFormatException ||
                    (uint)current.HResult is 0x80070002 or 0x80070003 or 0x8007007E or 0x80073B01)
                    inspect = true;
            }
            if (!inspect) return (resource, missing);
            if (file?.StartsWith("ms-appx:///", StringComparison.OrdinalIgnoreCase) == true) file = file[11..];
            using var stream = Assembly.GetEntryAssembly()?.GetManifestResourceStream("Osmium.RuntimeAssets");
            if (stream == null) return (resource, missing);
            using var reader = new StreamReader(stream);
            while (reader.ReadLine() is { } relative)
            {
                if (relative.Length == 0 || relative.Contains("..") || Path.IsPathRooted(relative)) continue;
                string name = Path.GetFileName(relative);
                string label = name.EndsWith(".mui", StringComparison.OrdinalIgnoreCase) ? relative.Replace('/', '.') : name;
                if (!Regex.IsMatch(label, @"^[a-zA-Z_][a-zA-Z0-9._-]{0,94}\.(dll|exe|xbf|pri|mui|ico|png|ttf|winmd)\z") ||
                    PrivateSymbol.IsMatch(label)) continue;
                string path = Path.GetFullPath(relative, AppContext.BaseDirectory);
                if (!string.IsNullOrWhiteSpace(file) &&
                    (name.Equals(file, StringComparison.OrdinalIgnoreCase) ||
                     path.Equals(file.Replace('/', '\\'), StringComparison.OrdinalIgnoreCase) ||
                     relative.Equals(file.Replace('\\', '/'), StringComparison.OrdinalIgnoreCase) ||
                     (name.EndsWith(".dll", StringComparison.OrdinalIgnoreCase) &&
                      file.StartsWith(Path.GetFileNameWithoutExtension(name) + ", Version=", StringComparison.OrdinalIgnoreCase))))
                    resource = file.Equals(name, StringComparison.OrdinalIgnoreCase) ? name : label;
                if (missing.Count >= 12) continue;
                try
                {
                    var info = new FileInfo(path);
                    if (!info.Exists || info.Length == 0) missing.Add(label);
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { missing.Add(label); }
            }
        }
        catch {}
        return (resource, missing);
    }
}
