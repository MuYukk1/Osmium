using System.Text;
using Microsoft.Win32;

namespace Osmium.Core.Services;

internal sealed class SteamLaunchMode
{
    private readonly string _client;
    private readonly string _login;
    private readonly string _network;
    private readonly long _loginOffset;
    private readonly long _networkOffset;

    internal SteamLaunchMode(string client)
    {
        _client = client;
        var logs = Path.Combine(Path.GetDirectoryName(client)!, "logs");
        _login = Path.Combine(logs, "steamui_login.txt");
        _network = Path.Combine(logs, "connection_log.txt");
        _loginOffset = Length(_login);
        _networkOffset = Length(_network);
    }

    private static long Length(string file)
    {
        var info = new FileInfo(file);
        return info.Exists ? info.Length : 0;
    }

    private static string NewLog(string path, long offset)
    {
        if (!File.Exists(path) || (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0) return "";
        using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        if (offset > file.Length) offset = 0;
        file.Position = Math.Max(offset, file.Length - 65536);
        var buffer = new byte[(int)Math.Min(65536, file.Length - file.Position)];
        var length = file.ReadAtLeast(buffer, buffer.Length, throwOnEndOfStream: false);
        return Encoding.UTF8.GetString(buffer, 0, length);
    }

    internal static bool WantsOffline(string client)
    {
        var file = Path.Combine(Path.GetDirectoryName(client)!, "config", "loginusers.vdf");
        var info = new FileInfo(file);
        if (!info.Exists || info.Length is <= 0 or > 2097152 || (info.Attributes & FileAttributes.ReparsePoint) != 0)
            return false;
        var body = File.ReadAllText(file, new UTF8Encoding(false, true)).TrimStart('\ufeff');
        return Preference(body, true) == body;
    }

    private static string? Preference(string text, bool offline)
    {
        var selected = Registry.GetValue(@"HKEY_CURRENT_USER\Software\Valve\Steam", "AutoLoginUser", null) as string;
        return SteamKeyValues.SetOfflinePreference(text, selected, offline);
    }

    internal bool Prepare(bool offline)
    {
        var folder = Path.Combine(Path.GetDirectoryName(_client)!, "config");
        var path = Path.Combine(folder, "loginusers.vdf");
        if (!SteamLibrary.IsInstalled(folder) || !File.Exists(path)) return !offline;
        var file = new FileInfo(path);
        if (file.Length is <= 0 or > 2097152 || (file.Attributes & FileAttributes.ReparsePoint) != 0) return false;
        var bytes = File.ReadAllBytes(path);
        var encoding = new UTF8Encoding(false, true);
        var text = encoding.GetString(bytes);
        var body = text.TrimStart('\ufeff');
        var updated = Preference(body, offline);
        if (updated == null) return !offline;
        if (updated == body) return true;
        var commit = Path.Combine(folder, "loginusers." + Guid.NewGuid().ToString("N") + ".new");
        try
        {
            using (var stream = new FileStream(commit, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                stream.Write(encoding.GetBytes(text[..(text.Length - body.Length)] + updated));
                stream.Flush(true);
            }
            if (SteamClient.RunningClient(_client).Pid != 0 || !File.ReadAllBytes(path).AsSpan().SequenceEqual(bytes))
                return false;
            File.Replace(commit, path, null);
            return true;
        }
        finally
        {
            if (File.Exists(commit)) File.Delete(commit);
        }
    }

    internal bool? Offline(int pid)
    {
        using var process = Registry.CurrentUser.OpenSubKey(@"Software\Valve\Steam\ActiveProcess");
        if (process?.GetValue("pid") is not int active || active != pid ||
            process.GetValue("ActiveUser") is not int user || user == 0) return null;
        var login = NewLog(_login, _loginOffset);
        var network = NewLog(_network, _networkOffset);
        if (network.Contains("RecvMsgClientLogOnResponse() : processing complete", StringComparison.OrdinalIgnoreCase) ||
            network.Contains("[Logged On,", StringComparison.OrdinalIgnoreCase)) return false;
        int offline = login.LastIndexOf("Start offline - 1", StringComparison.OrdinalIgnoreCase);
        int online = login.LastIndexOf("Start offline - 0", StringComparison.OrdinalIgnoreCase);
        if (offline > online) return true;
        if (online >= 0) return false;
        if (login.Contains("SetLoginState: Success", StringComparison.OrdinalIgnoreCase) && WantsOffline(_client))
            return true;
        return null;
    }
}
