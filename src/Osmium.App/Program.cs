using System.Diagnostics;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.Windows.AppLifecycle;
using Osmium.App.Services;
using Osmium.Core.Interop;
using Osmium.Core.Services;
using Osmium.Update;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.UI.WindowsAndMessaging;

namespace Osmium.App;

public static class Program
{
    internal const string SingleInstanceKey = "Osmium";
    private const uint MbOk = 0x00000000;
    private const uint MbIconError = 0x00000010;
    private static int _reportedFatalError;

    internal static bool LaunchedAtStartup
    {
        get;
        private set;
    }

    internal static bool StartupUpdateChecked { get; private set; }

    private static unsafe int MessageBox(IntPtr hWnd, string text, string caption, uint type)
    {
        fixed (char* pText = text)
        fixed (char* pCaption = caption)
        {
            return (int)PInvoke.MessageBoxW((HWND)hWnd, new PCWSTR(pText), new PCWSTR(pCaption), (MESSAGEBOX_STYLE)type);
        }
    }

    [STAThread]
    private static void Main(string[] args)
    {
        if (string.Equals(Path.GetFileName(Environment.ProcessPath), "Osmium-cli.exe", StringComparison.OrdinalIgnoreCase))
        {
            Environment.ExitCode = DeploymentCli.Run(args);
            return;
        }

        bool interactive = false;
        AppDomain.CurrentDomain.UnhandledException += (_, e) =>
        {
            if (e.ExceptionObject is Exception ex)
            {
                ReportFatalError("AppDomain.UnhandledException", ex, showDialog: interactive,
                    startup: interactive && App.MainWindowInstance == null);
            }
        };

        TaskScheduler.UnobservedTaskException += (_, e) =>
        {
            e.SetObserved();
            WriteCrashLog("TaskScheduler.UnobservedTaskException", e.Exception, startup: false);
        };

        try
        {
            if (args.Length > 0 && args[0] == "--display-recovery")
            {
                Environment.ExitCode = args.Length == 4 &&
                    nuint.TryParse(args[1], out var pipe) && nuint.TryParse(args[2], out var ready) &&
                    nuint.TryParse(args[3], out var owner)
                    ? NativeMethods.Osmium_RunDisplayRecovery(pipe, ready, owner) : 1;
                return;
            }
            if (args.Any(value => value.Equals("--service-host", StringComparison.OrdinalIgnoreCase) ||
                    value.Equals("--input-agent", StringComparison.OrdinalIgnoreCase) ||
                    value.Equals("--startup", StringComparison.OrdinalIgnoreCase)) &&
                WindowsUpdateLocation.IsInnoInstalling(AppContext.BaseDirectory))
                return;
            if (args.Any(value => value is "--service" or "--service-host" or "--input-agent") &&
                File.Exists(Path.Combine(AppContext.BaseDirectory, ".osmium-update", "journal.json")))
            {
                Environment.ExitCode = 2;
                return;
            }
            if (args.Length > 0 && args[0] == HostConnectionNotification.LaunchArgument)
            {
                InitializeWindowsAppRuntime();
                Environment.ExitCode = HostConnectionNotification.Run(args);
                return;
            }
            if (HandleHeadlessServiceArgs(args, out int headlessExitCode))
            {
                Environment.ExitCode = headlessExitCode;
                return;
            }
        }
        catch (Exception ex)
        {
            ReportFatalError("HeadlessService", ex, showDialog: false, startup: false);
            Environment.ExitCode = ex.HResult != 0 ? ex.HResult : 1;
            return;
        }

        interactive = true;
        WaitForPreviousProcessExit(args);

        LaunchedAtStartup =
            args != null && args.Any(a => string.Equals(a, "--startup", StringComparison.OrdinalIgnoreCase));

        try
        {
            InitializeWindowsAppRuntime();

            bool isRestartLaunch = args != null && args.Any(a =>
                string.Equals(a, "restart", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(a, "--wait-pid", StringComparison.OrdinalIgnoreCase));

            if (isRestartLaunch)
            {
                const int maxRetries = 50;
                const int retryDelayMs = 100;
                for (int i = 0; i < maxRetries; i++)
                {
                    var instance = AppInstance.FindOrRegisterForKey(SingleInstanceKey);
                    if (instance.IsCurrent)
                    {
                        goto startApp;
                    }

                    instance.UnregisterKey();
                    Thread.Sleep(retryDelayMs);
                }
            }

            var mainInstance = AppInstance.FindOrRegisterForKey(SingleInstanceKey);
            if (!mainInstance.IsCurrent)
            {
                var activationArgs = AppInstance.GetCurrent().GetActivatedEventArgs();
                var task = mainInstance.RedirectActivationToAsync(activationArgs).AsTask();
                task.Wait();
                return;
            }

            startApp:
            var startupUpdate = StartupWindowsUpdate.Check(LaunchedAtStartup,
                args?.Contains("--skip-update", StringComparer.OrdinalIgnoreCase) == true,
                args?.Contains("--update-failed", StringComparer.OrdinalIgnoreCase) == true);
            StartupUpdateChecked = startupUpdate != StartupUpdateResult.Legacy;
            if (startupUpdate == StartupUpdateResult.RecoveryFailed)
            {
                MessageBox(IntPtr.Zero, LocalizationService.GetString("Startup_UpdateRecoveryFailed"),
                    LocalizationService.GetString("Startup_ErrorCaption"), MbOk | MbIconError);
                Environment.ExitCode = 2;
                return;
            }
            if (startupUpdate == StartupUpdateResult.HandedOff)
            {
                AppInstance.GetCurrent().UnregisterKey();
                return;
            }

            if (LaunchedAtStartup && ServiceAutoStartHelper.IsServiceHostStreaming())
            {
                ServiceAutoStartHelper.SignalServiceHostYield(force: false);
                while (ServiceAutoStartHelper.IsServiceHostStreaming())
                {
                    Thread.Sleep(500);
                }
            }

            if (!HeadlessTrayHost.SignalAndWaitYieldForDesktopUi())
            {
                // A remote session is actively streaming inside lightweight tray mode;
                // never interrupt the active host stream.
                return;
            }

            using var desktopUiMutex = ServiceAutoStartHelper.AcquireDesktopUiActiveMutex();
            if (desktopUiMutex == null)
            {
                return;
            }
            if (ServiceAutoStartHelper.IsServiceAutoStartEnabled())
            {
                bool serviceStreaming = ServiceAutoStartHelper.IsServiceHostStreaming();
                ServiceAutoStartHelper.SignalServiceHostYield(force: false);
                if (serviceStreaming)
                {
                    for (int w = 0; w < 20 && ServiceAutoStartHelper.IsServiceHostStreaming(); w++)
                    {
                        Thread.Sleep(250);
                    }
                    if (ServiceAutoStartHelper.IsServiceHostStreaming())
                    {
                        return;
                    }
                }
                else
                {
                    Thread.Sleep(600);
                }
            }

            try
            {
                Application.Start(_ =>
                {
                    var context = new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread());
                    SynchronizationContext.SetSynchronizationContext(context);
                    new App();
                });
            }
            finally
            {
                // Clipboard publication runs on this dispatcher thread.
                WindowsClipboardHelper.ReleaseOleForCurrentThread();
            }

            if (App.HandingOffToLightweightTray)
            {
                try
                {
                    AppInstance.GetCurrent().UnregisterKey();
                }
                catch
                {
                }

                HeadlessTrayHost.LaunchDetached(Environment.ProcessId);
                Environment.Exit(0);
            }

            if (App.RestartRequested)
            {
                try
                {
                    AppInstance.GetCurrent().UnregisterKey();
                }
                catch
                {
                }

                try
                {
                    App.Engine?.Dispose();
                }
                catch
                {
                }

                App.LaunchRestartProcessOnce();
                Environment.Exit(0);
            }
        }
        catch (Exception ex)
        {
            ReportFatalError("Program.Main", ex, showDialog: true, startup: App.MainWindowInstance == null);
            Environment.ExitCode = ex.HResult != 0 ? ex.HResult : 1;
        }
    }

    private static void InitializeWindowsAppRuntime()
    {
        Environment.SetEnvironmentVariable("MICROSOFT_WINDOWSAPPRUNTIME_BASE_DIRECTORY", AppContext.BaseDirectory);
        Environment.SetEnvironmentVariable("MICROSOFT_WINDOWSAPPRUNTIME_BASE_DIRECTORY_PID",
            Environment.ProcessId.ToString(CultureInfo.InvariantCulture));
        WinRT.ComWrappersSupport.InitializeComWrappers();
    }

    private static void WaitForPreviousProcessExit(string[] args)
    {
        if (args == null || args.Length < 2) return;
        for (int i = 0; i < args.Length - 1; i++)
        {
            if (string.Equals(args[i], "--wait-pid", StringComparison.OrdinalIgnoreCase) &&
                int.TryParse(args[i + 1], out int prevPid) &&
                prevPid > 0 &&
                prevPid != Environment.ProcessId)
            {
                try
                {
                    using var prevProc = Process.GetProcessById(prevPid);
                    prevProc.WaitForExit(4000);
                }
                catch
                {
                }

                break;
            }
        }
    }

    private static bool HandleHeadlessServiceArgs(string[] args, out int exitCode)
    {
        exitCode = 0;
        if (args == null || args.Length == 0) return false;
        if (args.Length == 1 && InputDriverSetup.TryRunCommand(args[0], out exitCode)) return true;

        for (int i = 0; i < args.Length; i++)
        {
            if (string.Equals(args[i], "--service", StringComparison.OrdinalIgnoreCase))
            {
                using var bootSupervisor = new ServiceBootHostSupervisor();
                bootSupervisor.Start(() => WindowsUpdateLocation.IsInnoInstalling(AppContext.BaseDirectory));
                exitCode = NativeMethods.Osmium_RunSystemService();
                return true;
            }

            if (string.Equals(args[i], "--tray-host", StringComparison.OrdinalIgnoreCase))
            {
                WaitForPreviousProcessExit(args);
                exitCode = HeadlessTrayHost.Run();
                return true;
            }

            if (string.Equals(args[i], "--easytier-host", StringComparison.OrdinalIgnoreCase))
            {
                string corePath = GetArgValue(args, "--et-core") ?? string.Empty;
                string configPath = GetArgValue(args, "--et-config") ?? string.Empty;
                string stopEvent = GetArgValue(args, "--et-stop-event") ?? string.Empty;
                exitCode = EasyTierService.RunElevatedEasyTierHost(corePath, configPath, stopEvent);
                return true;
            }

            if (string.Equals(args[i], "--service-host", StringComparison.OrdinalIgnoreCase))
            {
                string dataDir = GetArgValue(args, "--data-dir") ?? ServiceAutoStartHelper.GetServiceProfileDirectory();
                exitCode = RunHeadlessServiceHost(dataDir);
                return true;
            }

            if (string.Equals(args[i], "--enable-boot-service", StringComparison.OrdinalIgnoreCase))
            {
                string? dataDir = GetArgValue(args, "--data-dir");
                string? ownerSid = GetArgValue(args, "--owner-sid");
                exitCode = ServiceAutoStartHelper.EnableServiceAutoStartElevated(dataDir, ownerSid) ? 0 : 1;
                return true;
            }

            if (string.Equals(args[i], "--disable-boot-service", StringComparison.OrdinalIgnoreCase))
            {
                exitCode = ServiceAutoStartHelper.DisableServiceAutoStartElevated() ? 0 : 1;
                return true;
            }

            if (string.Equals(args[i], "--sas-once", StringComparison.OrdinalIgnoreCase))
            {
                exitCode = NativeMethods.Osmium_RunOneShotSasService();
                return true;
            }

            if (string.Equals(args[i], "--input-agent", StringComparison.OrdinalIgnoreCase))
            {
                exitCode = NativeMethods.Osmium_RunInputAgent();
                return true;
            }

            if (string.Equals(args[i], "--install-service", StringComparison.OrdinalIgnoreCase))
            {
                exitCode = NativeMethods.Osmium_InstallSystemService() != 0 ? 0 : 1;
                return true;
            }

            if (string.Equals(args[i], "--uninstall-service", StringComparison.OrdinalIgnoreCase))
            {
                exitCode = NativeMethods.Osmium_UninstallSystemService() != 0 ? 0 : 1;
                return true;
            }

            if (string.Equals(args[i], "--install-drivers", StringComparison.OrdinalIgnoreCase))
            {
                exitCode = NativeMethods.Osmium_InstallVirtualDrivers() != 0 ? 0 : 1;
                return true;
            }

            if (string.Equals(args[i], "--uninstall-drivers", StringComparison.OrdinalIgnoreCase))
            {
                exitCode = NativeMethods.Osmium_UninstallVirtualDrivers() != 0 ? 0 : 1;
                return true;
            }

            if (string.Equals(args[i], "--install-vdd", StringComparison.OrdinalIgnoreCase))
            {
                exitCode = NativeMethods.Osmium_InstallVirtualDisplayDriver() != 0 ? 0 : 1;
                return true;
            }

            if (string.Equals(args[i], "--uninstall-vdd", StringComparison.OrdinalIgnoreCase))
            {
                exitCode = NativeMethods.Osmium_UninstallVirtualDisplayDriver() != 0 ? 0 : 1;
                return true;
            }

            if (string.Equals(args[i], "--configure-wol", StringComparison.OrdinalIgnoreCase))
            {
                var wolRes = Osmium.Core.Services.WakeOnLanService.ConfigureLocalWindowsWol();
                exitCode = wolRes.Success ? 0 : 1;
                return true;
            }

            if (string.Equals(args[i], "--restore-wol", StringComparison.OrdinalIgnoreCase))
            {
                bool allowDefaultFallback = args.Any(a =>
                    string.Equals(a, "--force-default", StringComparison.OrdinalIgnoreCase));
                var restoreRes = Osmium.Core.Services.WakeOnLanService.RestoreLocalWindowsWol(allowDefaultFallback);
                exitCode = restoreRes.Success ? 0 : 1;
                return true;
            }
        }

        return false;
    }

    private static string? GetArgValue(string[] args, string flagName)
    {
        for (int i = 0; i < args.Length - 1; i++)
        {
            if (string.Equals(args[i], flagName, StringComparison.OrdinalIgnoreCase))
            {
                return args[i + 1];
            }
        }

        return null;
    }

    private static int RunHeadlessServiceHost(string dataDir)
    {
        IntPtr stopEvt = ServiceAutoStartHelper.CreateSharedEvent(
            ServiceAutoStartHelper.ServiceHostStopEventName,
            manualReset: true,
            initialState: false);
        IntPtr yieldEvt = ServiceAutoStartHelper.CreateSharedEvent(
            ServiceAutoStartHelper.ServiceHostYieldEventName,
            manualReset: true,
            initialState: false);
        IntPtr forceYieldEvt = ServiceAutoStartHelper.CreateSharedEvent(
            ServiceAutoStartHelper.ServiceHostForceYieldEventName,
            manualReset: true,
            initialState: false);
        IntPtr streamingEvt = ServiceAutoStartHelper.CreateSharedEvent(
            ServiceAutoStartHelper.ServiceHostStreamingEventName,
            manualReset: true,
            initialState: false);

        try
        {
            ServiceAutoStartHelper.SetNativeEventState(streamingEvt, false);

            using var engine = new EngineService(dataDir, isServiceHostMode: true);
            engine.Coordinator.HostSessionStarted += info =>
            {
                ServiceAutoStartHelper.SetNativeEventState(streamingEvt, true);
                HostConnectionNotification.ShowFromService(engine, info);
            };
            engine.Coordinator.HostSessionEnded += _ =>
                ServiceAutoStartHelper.SetNativeEventState(streamingEvt, false);
            engine.Coordinator.HostCleanupDeferred += () =>
                HostConnectionNotification.ShowFromService(engine, info: null);

            LocalizationService.Initialize(engine.SettingsService.Settings.Language);
            if (!engine.Initialize(LocalizationService.GetString("Set_KeepAwake")))
            {
                return 1;
            }

            _ = engine.AccountService.InitializeOnStartupAsync();

            while (true)
            {
                if (ServiceAutoStartHelper.IsNativeEventSignaled(stopEvt) ||
                    ServiceAutoStartHelper.IsNativeEventSignaled(forceYieldEvt))
                {
                    break;
                }

                if (ServiceAutoStartHelper.IsNativeEventSignaled(yieldEvt) &&
                    !engine.Coordinator.IsHostStreaming)
                {
                    break;
                }

                if (!ServiceAutoStartHelper.IsServiceAutoStartEnabled() &&
                    !engine.Coordinator.IsHostStreaming)
                {
                    break;
                }

                Thread.Sleep(250);
            }

            ServiceAutoStartHelper.SetNativeEventState(streamingEvt, false);
            return 0;
        }
        finally
        {
            ServiceAutoStartHelper.SetNativeEventState(streamingEvt, false);
            ServiceAutoStartHelper.CloseNativeHandle(stopEvt);
            ServiceAutoStartHelper.CloseNativeHandle(yieldEvt);
            ServiceAutoStartHelper.CloseNativeHandle(forceYieldEvt);
            ServiceAutoStartHelper.CloseNativeHandle(streamingEvt);
        }
    }

    internal static void ReportFatalError(string stage, Exception ex, bool showDialog, bool startup, string? platformMessage = null)
    {
        if (Interlocked.Exchange(ref _reportedFatalError, 1) != 0) return;
        string? logPath = WriteCrashLog(stage, ex, startup, platformMessage);

        if (!showDialog) return;

        try
        {
            var sb = new StringBuilder();
            sb.AppendLine(Services.LocalizationService.Format(startup ? "Startup_ErrorTitleFmt" : "Crash_ErrorTitleFmt", stage));
            sb.AppendLine();
            sb.AppendLine($"{ex.GetType().Name}: {ex.Message}");
            if (!string.IsNullOrWhiteSpace(platformMessage) && platformMessage != ex.Message)
                sb.AppendLine(platformMessage);
            if (ex.InnerException != null)
            {
                sb.AppendLine(Services.LocalizationService.Format("Crash_InnerExceptionFmt",
                    ex.InnerException.GetType().Name, ex.InnerException.Message));
            }

            if (!string.IsNullOrEmpty(logPath))
            {
                sb.AppendLine();
                sb.AppendLine(Services.LocalizationService.GetString("Startup_CrashLogSavedFmt"));
                sb.AppendLine(logPath);
            }

            string caption = Services.LocalizationService.GetString(startup ? "Startup_ErrorCaption" : "Crash_ErrorCaption");
            MessageBox(IntPtr.Zero, sb.ToString(), caption, MbOk | MbIconError);
        }
        catch
        {
        }
    }

    private static string? WriteCrashLog(string stage, Exception ex, bool startup, string? platformMessage = null)
    {
        try { CrashReports.Capture(stage, ex, startup, platformMessage); }
        catch {}
        try
        {
            string logDir = App.Engine?.Logging.LogDirectory
                            ?? Path.Combine(
                                File.Exists(Path.Combine(AppContext.BaseDirectory, "portable.dat"))
                                    ? Path.Combine(AppContext.BaseDirectory, "OsmiumData")
                                    : Path.Combine(
                                        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                                        "Osmium"),
                                "logs");
            Directory.CreateDirectory(logDir);
            string logPath = Path.Combine(logDir, startup ? "startup_crash.log" : "crash.log");
            string content =
                $"[{DateTime.Now:yyyy-MM-dd HH:mm:ss.fff}] Stage={stage}\n" +
                $"OS={Environment.OSVersion} | 64BitOS={Environment.Is64BitOperatingSystem} | ProcessArch={RuntimeInformation.ProcessArchitecture}\n" +
                $"Framework={RuntimeInformation.FrameworkDescription}\n" +
                $"BaseDir={AppContext.BaseDirectory}\n" +
                $"Exception={ex}\n" +
                (!string.IsNullOrWhiteSpace(platformMessage) && platformMessage != ex.Message
                    ? $"PlatformMessage={platformMessage}\n" : string.Empty) +
                new string('-', 80) + "\n";
            File.AppendAllText(logPath, content, new UTF8Encoding(false));
            return logPath;
        }
        catch
        {
            try
            {
                string fallback = Path.Combine(Path.GetTempPath(),
                    startup ? "Osmium_startup_crash.log" : "Osmium_crash.log");
                File.AppendAllText(fallback, $"[{DateTime.Now:O}] {stage}: {ex}\n");
                return fallback;
            }
            catch
            {
                return null;
            }
        }
    }
}
