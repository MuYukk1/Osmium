using System.Runtime.Versioning;
using Microsoft.Win32;

namespace Osmium.Update;

[SupportedOSPlatform("windows")]
public static class WindowsUpdateLocation
{
    private const int SharingViolation = unchecked((int)0x80070020);
    private const int LockViolation = unchecked((int)0x80070021);

    public static string InstallLock(string root) => Path.Combine(root, ".osmium-update.lock");
    public static string ServiceRestartPath(string root) => Path.Combine(root, ".osmium-update.restart");

    public static bool RequiresRecovery(string root) =>
        File.Exists(Path.Combine(root, ".osmium-update", "journal.json")) || File.Exists(ServiceRestartPath(root));

    public static bool IsInnoInstalling(string root) => IsLocked(Path.Combine(root, ".osmium-inno.lock"));

    public static bool IsInstalling(string root) => IsInnoInstalling(root) || IsLocked(InstallLock(root));

    public static bool IsLocked(string path)
    {
        if (!File.Exists(path)) return false;
        ReleaseIndex.RequirePlainPath(path);
        try { using var gate = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete); }
        catch (FileNotFoundException) { return false; }
        catch (DirectoryNotFoundException) { return false; }
        catch (IOException error) when (error.HResult is SharingViolation or LockViolation) { return true; }
        return false;
    }

    public static bool IsProtectedInstall(string root) =>
        string.Equals(Path.TrimEndingDirectorySeparator(root),
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "Osmium"), StringComparison.OrdinalIgnoreCase);

    public static bool OwnsSystemService(string root)
    {
        string? image = Registry.GetValue(@"HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\OsmiumSvc", "ImagePath", null) as string;
        if (string.IsNullOrWhiteSpace(image)) return false;
        image = Environment.ExpandEnvironmentVariables(image.Trim());
        string executable = Path.Combine(root, "Osmium.exe");
        return image.Equals($"\"{executable}\" --service", StringComparison.OrdinalIgnoreCase) ||
            image.Equals($"{executable} --service", StringComparison.OrdinalIgnoreCase);
    }
}
