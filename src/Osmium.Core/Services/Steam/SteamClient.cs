using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Security.Cryptography.X509Certificates;
using Microsoft.Win32;

namespace Osmium.Core.Services;

internal sealed record SteamStart(int Pid = 0, string? Error = null, bool GameRunning = false);

internal static class SteamClient
{
    private const string RegistryRoot = @"Software\Valve\Steam";
    private static readonly SemaphoreSlim LaunchGate = new(1);
    private static (int Pid, long Birth, string Mode) _session;

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct SignedFile
    {
        public uint Size;
        [MarshalAs(UnmanagedType.LPWStr)] public string Path;
        public nint Handle;
        public nint Subject;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Trust
    {
        public uint Size;
        public nint Policy;
        public nint Client;
        public uint Ui;
        public uint Revocation;
        public uint Union;
        public nint File;
        public uint Action;
        public nint State;
        public nint Url;
        public uint Flags;
        public uint Context;
        public nint Signature;
    }

    [DllImport("wintrust.dll", ExactSpelling = true)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static extern int WinVerifyTrust(nint window, ref Guid action, ref Trust data);

    [DllImport("wintrust.dll", ExactSpelling = true)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static extern nint WTHelperProvDataFromStateData(nint state);

    [DllImport("wintrust.dll", ExactSpelling = true)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static extern nint WTHelperGetProvSignerFromChain(nint data, uint index, int counterSigner, uint counterIndex);

    [DllImport("wintrust.dll", ExactSpelling = true)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static extern nint WTHelperGetProvCertFromChain(nint signer, uint index);

    [StructLayout(LayoutKind.Sequential)]
    private struct ProviderCertificate
    {
        public uint Size;
        public nint Certificate;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct CertificateData
    {
        public uint Encoding;
        public nint Encoded;
        public uint Size;
    }

    internal static bool IsValveClient(string path)
    {
        if (!Path.GetFileName(path).Equals("steam.exe", StringComparison.OrdinalIgnoreCase) ||
            !File.Exists(path) || (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0) return false;
        var item = new SignedFile { Size = (uint)Marshal.SizeOf<SignedFile>(), Path = path };
        var ptr = Marshal.AllocHGlobal((int)item.Size);
        try
        {
            Marshal.StructureToPtr(item, ptr, false);
            var query = new Trust { Size = (uint)Marshal.SizeOf<Trust>(), Ui = 2, Union = 1, File = ptr, Flags = 0x1000, Action = 1 };
            var policy = new Guid("00AAC56B-CD44-11d0-8CC2-00C04FC295EE");
            try
            {
                if (WinVerifyTrust(-1, ref policy, ref query) != 0 || query.State == 0) return false;
                var provider = WTHelperProvDataFromStateData(query.State);
                if (provider == 0) return false;
                var signer = WTHelperGetProvSignerFromChain(provider, 0, 0, 0);
                if (signer == 0) return false;
                var leaf = WTHelperGetProvCertFromChain(signer, 0);
                if (leaf == 0) return false;
                var context = Marshal.PtrToStructure<ProviderCertificate>(leaf).Certificate;
                if (context == 0) return false;
                var data = Marshal.PtrToStructure<CertificateData>(context);
                if (data.Encoded == 0 || data.Size is < 1 or > 65536) return false;
                var bytes = new byte[data.Size];
                Marshal.Copy(data.Encoded, bytes, 0, bytes.Length);
                using var cert = X509CertificateLoader.LoadCertificate(bytes);
                return cert.GetNameInfo(X509NameType.SimpleName, false) is "Valve Corp." or "Valve Corporation" or "Valve Corp";
            }
            finally
            {
                query.Action = 2;
                WinVerifyTrust(-1, ref policy, ref query);
            }
        }
        finally
        {
            Marshal.DestroyStructure<SignedFile>(ptr);
            Marshal.FreeHGlobal(ptr);
        }
    }

    internal static ProcessStartInfo Command(string client, string id, string mode, string action)
    {
        if (!SteamShortcut.IsId(id) || !SteamShortcut.IsChoice(mode) ||
            action is not ("play" or "workshop" or "chooser") || action != "play" && mode != "online")
            throw new ArgumentException(nameof(id));
        var start = NewCommand(client);
        if (action == "workshop")
        {
            start.ArgumentList.Add("steam://openurl/https://steamcommunity.com/app/" + id + "/workshop/");
        }
        else
        {
            if (action == "chooser") start.ArgumentList.Add("-userchooser");
            if (mode == "offline") start.ArgumentList.Add("-offlinemode");
            start.ArgumentList.Add("-applaunch");
            start.ArgumentList.Add(id);
        }
        return start;
    }

    private static ProcessStartInfo NewCommand(string client) => new()
    {
        FileName = client,
        WorkingDirectory = Path.GetDirectoryName(client)!,
        UseShellExecute = false
    };

    private static bool Flag(object? value) => value is int n && n != 0;

    internal static bool IsRunning(string id)
    {
        if (!SteamShortcut.IsId(id)) return false;
        using var key = Registry.CurrentUser.OpenSubKey(RegistryRoot + @"\Apps\" + id);
        return Flag(key?.GetValue("Running"));
    }

    internal static bool Busy()
    {
        using var steam = Registry.CurrentUser.OpenSubKey(RegistryRoot);
        if (Flag(steam?.GetValue("RunningAppID"))) return true;
        using var apps = steam?.OpenSubKey("Apps");
        if (apps == null) return false;
        foreach (string name in apps.GetSubKeyNames())
        {
            if (name.Length > 10 || !name.All(char.IsAsciiDigit)) continue;
            using var entry = apps.OpenSubKey(name);
            if (Flag(entry?.GetValue("Running")) || Flag(entry?.GetValue("Updating"))) return true;
        }
        return false;
    }

    internal static (int Pid, long Birth) RunningClient(string client)
    {
        using var current = Process.GetCurrentProcess();
        int session = current.SessionId;
        var candidates = Process.GetProcessesByName("steam");
        try
        {
            foreach (var p in candidates)
            {
                try
                {
                    if (p.SessionId != session || p.HasExited) continue;
                    if (!string.Equals(p.MainModule?.FileName, client, StringComparison.OrdinalIgnoreCase)) return (-1, 0);
                    return (p.Id, p.StartTime.ToFileTimeUtc());
                }
                catch (InvalidOperationException) {}
                catch (System.ComponentModel.Win32Exception) { return (-1, 0); }
            }
            return (0, 0);
        }
        finally { foreach (var p in candidates) p.Dispose(); }
    }

    private static async Task<bool> ShutdownAsync(string path, Func<bool> allowed, CancellationToken ct)
    {
        if (Busy() || !allowed()) return false;
        ct.ThrowIfCancellationRequested();
        var close = NewCommand(path);
        close.ArgumentList.Add("-shutdown");
        using var exit = Process.Start(close);
        if (exit == null) return false;
        for (var i = 0; i < 60; i++)
        {
            await Task.Delay(250, ct).ConfigureAwait(false);
            if (RunningClient(path).Pid != 0) continue;
            await Task.Delay(550, ct).ConfigureAwait(false);
            return RunningClient(path).Pid == 0;
        }
        return false;
    }

    internal static async Task<SteamStart> StartAsync(string id, string mode, string action, Func<bool> allowed, CancellationToken ct)
    {
        if (!SteamShortcut.IsId(id) || !SteamShortcut.IsChoice(mode) || action is not ("play" or "workshop" or "chooser") ||
            (action != "play" && mode != "online")) return new(Error: "STEAM_MODE_REQUIRED");
        if (!await LaunchGate.WaitAsync(0, ct).ConfigureAwait(false)) return new(Error: "STEAM_BUSY");
        try
        {
            if (!allowed()) return new(Error: "STEAM_DISABLED");
            var entry = await SteamLibrary.ResolveAsync(id, ct).ConfigureAwait(false);
            if (entry == null) return new(Error: "STEAM_GAME_MISSING");
            var client = entry.Client;
            if (!IsValveClient(client)) return new(Error: "STEAM_CLIENT_INVALID");
            var running = RunningClient(client);
            if (running.Pid < 0) return new(Error: "STEAM_CLIENT_INVALID");
            if (running.Pid > 0 && (action == "chooser" || _session.Pid != running.Pid || _session.Birth != running.Birth || _session.Mode != mode))
            {
                if (Busy()) return new(Error: "STEAM_BUSY");
                if (!await ShutdownAsync(client, allowed, ct).ConfigureAwait(false)) return new(Error: "STEAM_RESTART_REQUIRED");
                if (!IsValveClient(client)) return new(Error: "STEAM_CLIENT_INVALID");
            }
            if (!allowed()) return new(Error: "STEAM_DISABLED");
            ct.ThrowIfCancellationRequested();
            using var launch = Process.Start(Command(client, id, mode, action));
            if (launch == null) return new(Error: "PROCESS_START_FAILED");
            var watch = Stopwatch.StartNew();
            while (watch.Elapsed < TimeSpan.FromSeconds(16))
            {
                await Task.Delay(300, ct).ConfigureAwait(false);
                running = RunningClient(client);
                if (running.Pid <= 0) continue;
                bool started = action != "workshop" && IsRunning(id);
                if (!started && watch.ElapsedMilliseconds < 3200) continue;
                _session = (running.Pid, running.Birth, mode);
                return new(running.Pid, GameRunning: started);
            }
            return new(Error: "STEAM_UNAVAILABLE");
        }
        catch (OperationCanceledException) { throw; }
        catch (Exception) { return new(Error: "PROCESS_START_FAILED"); }
        finally { LaunchGate.Release(); }
    }
}
