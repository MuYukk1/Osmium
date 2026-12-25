using System.Diagnostics;
using System.Runtime.InteropServices;
using Osmium.App.Helpers;
using Osmium.Core.Services;

namespace Osmium.App.Services;

internal static class HeadlessTrayHost
{
    private const string TrayHostMutexName = @"Local\OsmiumTrayHostActive";
    private const string TrayHostYieldEventName = @"Local\OsmiumTrayHostYield";
    private const string TrayHostStreamingEventName = @"Local\OsmiumTrayHostStreaming";
    private const uint WmQuit = 0x0012;

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeMsg
    {
        public IntPtr hwnd;
        public uint message;
        public nuint wParam;
        public nint lParam;
        public uint time;
        public int ptX;
        public int ptY;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetMessageW(out NativeMsg lpMsg, IntPtr hWnd, uint wMsgFilterMin, uint wMsgFilterMax);

    [DllImport("user32.dll")]
    private static extern bool TranslateMessage(ref NativeMsg lpMsg);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr DispatchMessageW(ref NativeMsg lpMsg);

    [DllImport("user32.dll")]
    private static extern bool PostThreadMessageW(uint idThread, uint msg, nuint wParam, nint lParam);

    [DllImport("kernel32.dll")]
    private static extern uint GetCurrentThreadId();

    public static bool IsRunning()
    {
        try
        {
            if (Mutex.TryOpenExisting(TrayHostMutexName, out var existing))
            {
                existing.Dispose();
                return true;
            }
        }
        catch { }
        return false;
    }

    public static bool IsStreaming()
    {
        try
        {
            if (EventWaitHandle.TryOpenExisting(TrayHostStreamingEventName, out var evt))
            {
                using (evt)
                {
                    return evt.WaitOne(0);
                }
            }
        }
        catch { }
        return false;
    }

    /// <summary>
    /// Requests a running headless tray host to yield cleanly before launching the full UI.
    /// Never kills an active remote control stream; returns false if a stream is currently active.
    /// </summary>
    public static bool SignalAndWaitYieldForDesktopUi()
    {
        if (!IsRunning()) return true;
        // Never set Yield if a host stream/pipeline is already active; otherwise the latched
        // event would terminate the background tray as soon as the session ends.
        if (IsStreaming()) return false;

        try
        {
            if (EventWaitHandle.TryOpenExisting(TrayHostYieldEventName, out var yieldEvt))
            {
                using (yieldEvt)
                {
                    yieldEvt.Set();
                }
            }
        }
        catch { }

        for (int i = 0; i < 40; i++)
        {
            if (!IsRunning()) return true;
            if (IsStreaming() && i >= 2)
            {
                try
                {
                    if (EventWaitHandle.TryOpenExisting(TrayHostYieldEventName, out var yieldEvt))
                    {
                        using (yieldEvt) yieldEvt.Reset();
                    }
                }
                catch { }
                return false;
            }
            Thread.Sleep(100);
        }
        if (IsRunning())
        {
            // Clear yield if tray host did not exit within timeout so it cannot exit later unexpectedly.
            try
            {
                if (EventWaitHandle.TryOpenExisting(TrayHostYieldEventName, out var yieldEvt))
                {
                    using (yieldEvt) yieldEvt.Reset();
                }
            }
            catch { }
            return false;
        }
        return true;
    }

    public static void LaunchDetached(int waitPid)
    {
        try
        {
            string? exePath = Environment.ProcessPath;
            if (string.IsNullOrWhiteSpace(exePath)) return;
            var psi = new ProcessStartInfo
            {
                FileName = exePath,
                Arguments = waitPid > 0 ? $"--tray-host --wait-pid {waitPid}" : "--tray-host",
                UseShellExecute = false,
                CreateNoWindow = true
            };
            Process.Start(psi);
        }
        catch { }
    }

    public static int Run()
    {
        using var instanceMutex = new Mutex(initiallyOwned: true, TrayHostMutexName, out bool createdNew);
        if (!createdNew) return 0;

        using var yieldEvt = new EventWaitHandle(false, EventResetMode.ManualReset, TrayHostYieldEventName);
        using var streamingEvt = new EventWaitHandle(false, EventResetMode.ManualReset, TrayHostStreamingEventName);
        yieldEvt.Reset();
        streamingEvt.Reset();

        uint staThreadId = GetCurrentThreadId();
        int exitSignaled = 0;
        bool handoffToUi = false;
        bool relaunchUi = false;

        void RequestQuit(bool handoff, bool relaunch)
        {
            if (Interlocked.Exchange(ref exitSignaled, 1) != 0) return;
            handoffToUi = handoff;
            relaunchUi = relaunch;
            PostThreadMessageW(staThreadId, WmQuit, 0, 0);
        }

        using var engine = new EngineService();
        LocalizationService.Initialize(engine.SettingsService.Settings.Language);
        if (!engine.Initialize(LocalizationService.GetString("Set_KeepAwake")))
        {
            return 1;
        }

        _ = engine.AccountService.InitializeOnStartupAsync();
        if (engine.SettingsService.Settings.AllowLanRemoteControl)
        {
            try
            {
                engine.LanRemote.SetHosting(true, engine.SettingsService.Settings.LanListenPort);
            }
            catch (Exception ex)
            {
                engine.Logging.Warn($"Headless tray LAN hosting failed: {ex.Message}");
            }
        }

        string iconPath = Path.Combine(AppContext.BaseDirectory, "Assets", "Osmium.ico");
        TrayIconHelper? tray = null;

        bool IsHostBusy() => engine.Coordinator.IsHostStreaming || engine.Coordinator.HasActiveHostPipeline;

        void SyncBusyEvent()
        {
            if (IsHostBusy()) streamingEvt.Set();
            else streamingEvt.Reset();
        }

        TrayMenuSnapshot GetSnapshot()
        {
            bool streaming = IsHostBusy();
            var vlan = engine.EasyTier.GetSnapshot();
            string tip = LocalizationService.GetString("App_Name");
            if (streaming) tip += " - " + LocalizationService.GetString("Status_Streaming");
            else if (vlan.State == EasyTierRoomState.Running && !string.IsNullOrEmpty(vlan.LocalIpv4))
                tip += $" - LAN {vlan.LocalIpv4}";
            else
                tip += " - " + LocalizationService.GetString("Tray_LightweightStandby");

            return new TrayMenuSnapshot(
                OpenLabel: LocalizationService.GetString("Tray_OpenMain"),
                AutoStartLabel: LocalizationService.GetString("Tray_AutoStart"),
                AutoStartChecked: StartupHelper.IsAutoStartEnabled(),
                ShowDisconnect: streaming,
                DisconnectLabel: LocalizationService.GetString("Tray_DisconnectHost"),
                ExitLabel: LocalizationService.GetString("Tray_Exit"),
                Tooltip: tip);
        }

        tray = new TrayIconHelper(
            File.Exists(iconPath) ? iconPath : null,
            onRestore: () =>
            {
                if (IsHostBusy())
                {
                    tray?.ShowNotification(
                        LocalizationService.GetString("App_Name"),
                        LocalizationService.GetString("Tray_ActiveStreamProtected"));
                    return;
                }
                RequestQuit(handoff: true, relaunch: true);
            },
            onToggleAutoStart: () =>
            {
                bool next = !StartupHelper.IsAutoStartEnabled();
                StartupHelper.SetAutoStartEnabled(next, engine.SettingsService.Settings.LightweightBackgroundMode);
            },
            onDisconnectHost: () =>
            {
                try { engine.Coordinator.StopHostSession(); } catch { }
            },
            onExit: () => RequestQuit(handoff: false, relaunch: false),
            onSystemShutdown: () => RequestQuit(handoff: false, relaunch: false),
            getSnapshot: GetSnapshot);

        engine.Coordinator.RemoteSessionStateChanged += () =>
        {
            SyncBusyEvent();
            tray.UpdateTooltip(GetSnapshot().Tooltip);
        };
        engine.Coordinator.HostSessionStarted += info =>
        {
            SyncBusyEvent();
            tray.UpdateTooltip(GetSnapshot().Tooltip);
            tray.ShowNotification(
                LocalizationService.GetString("App_Name"),
                LocalizationService.Format("Tray_HostConnectedFmt", info.PeerName));
        };
        engine.Coordinator.HostSessionEnded += _ =>
        {
            SyncBusyEvent();
            tray.UpdateTooltip(GetSnapshot().Tooltip);
        };
        engine.EasyTier.StateChanged += _ => tray.UpdateTooltip(GetSnapshot().Tooltip);

        tray.SetVisible(true, GetSnapshot().Tooltip);

        using var watcherCts = new CancellationTokenSource();
        var watcher = Task.Run(async () =>
        {
            while (!watcherCts.IsCancellationRequested)
            {
                if (yieldEvt.WaitOne(0))
                {
                    if (IsHostBusy())
                    {
                        // Busy protecting an active stream: clear the yield signal so it cannot
                        // unexpectedly kill the tray host after the session finishes.
                        yieldEvt.Reset();
                    }
                    else
                    {
                        RequestQuit(handoff: true, relaunch: false);
                        break;
                    }
                }
                try { await Task.Delay(200, watcherCts.Token).ConfigureAwait(false); }
                catch (OperationCanceledException) { break; }
            }
        });

        try
        {
            while (GetMessageW(out var msg, IntPtr.Zero, 0, 0) > 0)
            {
                TranslateMessage(ref msg);
                DispatchMessageW(ref msg);
            }
        }
        finally
        {
            watcherCts.Cancel();
            try { watcher.Wait(500); } catch { }
            streamingEvt.Reset();
            tray.Dispose();
            if (handoffToUi)
            {
                engine.EasyTier.DetachForHandoff();
            }
        }

        instanceMutex.ReleaseMutex();

        if (relaunchUi)
        {
            try
            {
                string? exePath = Environment.ProcessPath;
                if (!string.IsNullOrWhiteSpace(exePath))
                {
                    Process.Start(new ProcessStartInfo
                    {
                        FileName = exePath,
                        Arguments = $"--wait-pid {Environment.ProcessId}",
                        UseShellExecute = false
                    });
                }
            }
            catch { }
        }

        return 0;
    }
}
