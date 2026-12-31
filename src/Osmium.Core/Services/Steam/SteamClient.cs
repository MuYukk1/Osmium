using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Security.Cryptography.X509Certificates;
using Microsoft.Win32;

namespace Osmium.Core.Services;

internal sealed record SteamStart(int Pid = 0, string? Error = null, bool GameRunning = false, SteamGameRun? Run = null);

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

    internal static async Task ReleaseAsync(string client, (int Pid, long Birth) expected)
    {
        if (!await LaunchGate.WaitAsync(TimeSpan.FromSeconds(5)).ConfigureAwait(false)) return;
        try
        {
            bool StillOwned() => RunningClient(client) == expected;
            if (!StillOwned() || !IsValveClient(client)) return;
            for (int i = 0; i < 16 && StillOwned() && Busy(); i++)
                await Task.Delay(300).ConfigureAwait(false);
            if (StillOwned() && !Busy())
                await ShutdownAsync(client, StillOwned, CancellationToken.None).ConfigureAwait(false);
        }
        finally { LaunchGate.Release(); }
    }

    internal static async Task<SteamStart> StartAsync(string id, string mode, string action, Func<bool> allowed, CancellationToken ct)
    {
        if (!SteamShortcut.IsId(id) || !SteamShortcut.IsChoice(mode) || action is not ("play" or "workshop" or "chooser") ||
            (action != "play" && mode != "online")) return new(Error: "STEAM_MODE_REQUIRED");
        if (!await LaunchGate.WaitAsync(0, ct).ConfigureAwait(false)) return new(Error: "STEAM_BUSY");
        SteamGameRun? run = null;
        try
        {
            if (!allowed()) return new(Error: "STEAM_DISABLED");
            var entry = await SteamLibrary.ResolveAsync(id, ct).ConfigureAwait(false);
            if (entry == null) return new(Error: "STEAM_GAME_MISSING");
            var client = entry.Client;
            if (!IsValveClient(client)) return new(Error: "STEAM_CLIENT_INVALID");
            var watch = Stopwatch.StartNew();
            var running = RunningClient(client);
            if (running.Pid < 0) return new(Error: "STEAM_CLIENT_INVALID");
            bool offline = mode == "offline";
            bool owned = running.Pid == 0;
            bool reuse = running.Pid > 0 && action == "play" && IsRunning(id);
            if (running.Pid > 0 && action != "workshop")
            {
                bool known = _session.Pid == running.Pid && _session.Birth == running.Birth;
                bool wantsOffline = SteamLaunchMode.WantsOffline(client);
                bool restart = action == "chooser" || offline != wantsOffline ||
                    (known ? _session.Mode != mode : offline);
                if (restart)
                {
                    if (Busy()) return new(Error: "STEAM_BUSY");
                    if (!await ShutdownAsync(client, allowed, ct).ConfigureAwait(false)) return new(Error: "STEAM_RESTART_REQUIRED");
                    if (!IsValveClient(client)) return new(Error: "STEAM_CLIENT_INVALID");
                    running = default;
                }
            }
            if (!allowed()) return new(Error: "STEAM_DISABLED");
            ct.ThrowIfCancellationRequested();
            run = new SteamGameRun(entry, owned);
            if (running.Pid == 0 && action == "play")
            {
                var login = new SteamLaunchMode(client);
                if (!login.Prepare(offline)) return new(Error: "STEAM_RESTART_REQUIRED");
                if (offline)
                {
                    var bootstrap = NewCommand(client);
                    bootstrap.ArgumentList.Add("-offlinemode");
                    bootstrap.ArgumentList.Add("-silent");
                    using var started = Process.Start(bootstrap);
                    if (started == null) return new(Error: "PROCESS_START_FAILED");
                    bool confirmed = false;
                    int stable = 0;
                    while (watch.Elapsed.TotalSeconds < 24)
                    {
                        await Task.Delay(400, ct).ConfigureAwait(false);
                        if (!allowed()) return new(Error: "STEAM_DISABLED");
                        running = RunningClient(client);
                        if (running.Pid < 0) return new(Error: "STEAM_CLIENT_INVALID");
                        if (running.Pid == 0) continue;
                        run.AttachClient(running);
                        bool? state = login.Offline(running.Pid);
                        if (state == false) break;
                        stable = state == true ? stable + 1 : 0;
                        if (stable >= 3) { confirmed = true; break; }
                    }
                    if (!confirmed) return new(Error: "STEAM_OFFLINE_UNAVAILABLE");
                }
            }
            if (!allowed()) return new(Error: "STEAM_DISABLED");
            ct.ThrowIfCancellationRequested();
            if (action != "workshop") run.ExpectGame(reuse);
            if (!reuse)
            {
                using var launch = Process.Start(Command(client, id, mode, action));
                if (launch == null) return new(Error: "PROCESS_START_FAILED");
            }
            long sentAt = watch.ElapsedMilliseconds;
            int steady = 0;
            while (watch.Elapsed < TimeSpan.FromSeconds(36))
            {
                await Task.Delay(360, ct).ConfigureAwait(false);
                if (!allowed()) return new(Error: "STEAM_DISABLED");
                running = RunningClient(client);
                if (running.Pid <= 0) continue;
                run.AttachClient(running);
                bool started = run.Running(out int gamePid);
                steady = started ? steady + 1 : 0;
                if (action == "play" && steady < 3) continue;
                if (action != "play" && watch.ElapsedMilliseconds - sentAt < 1000) continue;
                if (action != "workshop") _session = (running.Pid, running.Birth, mode);
                var result = new SteamStart(gamePid > 0 ? gamePid : running.Pid, GameRunning: started, Run: run);
                run = null;
                return result;
            }
            return new(Error: "STEAM_UNAVAILABLE");
        }
        catch (OperationCanceledException) { throw; }
        catch (Exception) { return new(Error: "PROCESS_START_FAILED"); }
        finally
        {
            LaunchGate.Release();
            if (run != null) await run.DisposeAsync().ConfigureAwait(false);
        }
    }
}
