using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.Security;
using Windows.Win32.System.Threading;

namespace Osmium.Core.Services;

public sealed class ServiceBootHostSupervisor : IDisposable
{
    private const uint TokenDuplicate = 0x0002;
    private const uint TokenAssignPrimary = 0x0001;
    private const uint TokenQuery = 0x0008;
    private const uint TokenAdjustDefault = 0x0080;
    private const uint TokenAdjustSessionId = 0x0100;
    private const uint TokenAdjustPrivileges = 0x0020;
    private const uint MaximumAllowed = 0x02000000;
    private const int SecurityIdentification = 1;
    private const int TokenPrimary = 1;
    private const int TokenSessionId = 12;
    private const uint SePrivilegeEnabled = 0x00000002;
    private const uint CreateNoWindow = 0x08000000;
    private const uint NormalPriorityClass = 0x00000020;
    private const uint CreateUnicodeEnvironment = 0x00000400;
    private const uint WaitTimeout = 0x00000102;

    private CancellationTokenSource? _cts;
    private Thread? _workerThread;
    private IntPtr _hostProcessHandle = IntPtr.Zero;
    private uint _hostSessionId = 0xFFFFFFFF;
    private int _disposed;

    [StructLayout(LayoutKind.Sequential)]
    private struct Luid
    {
        public uint LowPart;
        public int HighPart;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct LuidAndAttributes
    {
        public Luid Luid;
        public uint Attributes;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct TokenPrivileges
    {
        public uint PrivilegeCount;
        public LuidAndAttributes Privileges;
    }

    private static unsafe bool OpenProcessToken(IntPtr processHandle, uint desiredAccess, out IntPtr tokenHandle)
    {
        tokenHandle = default;
        fixed (IntPtr* pTokenHandle = &tokenHandle)
        {
            return PInvoke.OpenProcessToken((HANDLE)processHandle, (TOKEN_ACCESS_MASK)desiredAccess, (HANDLE*)pTokenHandle);
        }
    }

    private static unsafe bool LookupPrivilegeValueW(string? lpSystemName, string lpName, out Luid lpLuid)
    {
        lpLuid = default;
        fixed (char* pLpSystemName = lpSystemName)
        fixed (char* pLpName = lpName)
        fixed (Luid* pLpLuid = &lpLuid)
        {
            return PInvoke.LookupPrivilegeValueW(new PCWSTR(pLpSystemName), new PCWSTR(pLpName), (LUID*)pLpLuid);
        }
    }

    private static unsafe bool AdjustTokenPrivileges(
        IntPtr tokenHandle,
        bool disableAllPrivileges,
        ref TokenPrivileges newState,
        uint bufferLength,
        IntPtr previousState,
        IntPtr returnLength)
    {
        fixed (TokenPrivileges* pNewState = &newState)
        {
            return PInvoke.AdjustTokenPrivileges(
                (HANDLE)tokenHandle, disableAllPrivileges, (TOKEN_PRIVILEGES*)pNewState, bufferLength,
                (TOKEN_PRIVILEGES*)previousState, (uint*)returnLength);
        }
    }

    private static unsafe bool DuplicateTokenEx(
        IntPtr existingToken,
        uint desiredAccess,
        IntPtr tokenAttributes,
        int impersonationLevel,
        int tokenType,
        out IntPtr newToken)
    {
        newToken = default;
        fixed (IntPtr* pNewToken = &newToken)
        {
            return PInvoke.DuplicateTokenEx(
                (HANDLE)existingToken, (TOKEN_ACCESS_MASK)desiredAccess, (SECURITY_ATTRIBUTES*)tokenAttributes,
                (SECURITY_IMPERSONATION_LEVEL)impersonationLevel, (TOKEN_TYPE)tokenType, (HANDLE*)pNewToken);
        }
    }

    private static unsafe bool SetTokenInformation(
        IntPtr tokenHandle,
        int tokenInformationClass,
        ref uint tokenInformation,
        uint tokenInformationLength)
    {
        fixed (uint* pTokenInformation = &tokenInformation)
        {
            return PInvoke.SetTokenInformation(
                (HANDLE)tokenHandle, (TOKEN_INFORMATION_CLASS)tokenInformationClass, (void*)pTokenInformation,
                tokenInformationLength);
        }
    }

    private static unsafe bool CreateProcessOnInteractiveDesktop(
        IntPtr token, string application, string commandLine, string? directory,
        IntPtr environment, out PROCESS_INFORMATION process)
    {
        const string desktop = @"winsta0\default";
        char[] mutableCommandLine = (commandLine + '\0').ToCharArray();
        process = default;
        fixed (char* desktopPointer = desktop)
        fixed (char* applicationPointer = application)
        fixed (char* commandLinePointer = mutableCommandLine)
        fixed (char* directoryPointer = directory)
        fixed (PROCESS_INFORMATION* processPointer = &process)
        {
            var startup = new STARTUPINFOW
            {
                cb = (uint)sizeof(STARTUPINFOW),
                lpDesktop = new PWSTR(desktopPointer)
            };
            uint flags = CreateNoWindow | NormalPriorityClass;
            if (environment != IntPtr.Zero) flags |= CreateUnicodeEnvironment;
            return PInvoke.CreateProcessAsUserW((HANDLE)token, new PCWSTR(applicationPointer),
                new PWSTR(commandLinePointer), null, null, false,
                (PROCESS_CREATION_FLAGS)flags, environment.ToPointer(),
                new PCWSTR(directoryPointer), &startup, processPointer);
        }
    }

    public const string CleanupDeferredArgument = "--cleanup-deferred";

    public static bool TryRunHostConnectionNotification(string language, string? controller, out int error)
    {
        error = 0;
        uint sessionId = PInvoke.WTSGetActiveConsoleSessionId();
        string? executable = Environment.ProcessPath;
        using var currentProcess = Process.GetCurrentProcess();
        if (sessionId is 0 or uint.MaxValue || sessionId != currentProcess.SessionId ||
            string.IsNullOrEmpty(executable))
        {
            return false;
        }

        if (!WTSQueryUserToken(sessionId, out IntPtr token))
        {
            error = Marshal.GetLastPInvokeError();
            return false;
        }

        try
        {
            if (!CreateEnvironmentBlock(out IntPtr environment, token, false))
            {
                error = Marshal.GetLastPInvokeError();
                return false;
            }

            try
            {
                string selectedLanguage = language is "zh-CN" or "en-US" ? language : "auto";
                string encodedController = controller == null ? CleanupDeferredArgument : Convert.ToBase64String(
                    Encoding.UTF8.GetBytes(controller.AsSpan(0, Math.Min(controller.Length, 255)).ToString()));
                string commandLine = $"\"{executable}\" --host-connect-notification {selectedLanguage} {encodedController}";
                if (!CreateProcessOnInteractiveDesktop(token, executable, commandLine,
                    Path.GetDirectoryName(executable), environment, out var process))
                {
                    error = Marshal.GetLastPInvokeError();
                    return false;
                }

                CloseHandle((IntPtr)process.hThread);
                CloseHandle((IntPtr)process.hProcess);
                return true;
            }
            finally
            {
                DestroyEnvironmentBlock(environment);
            }
        }
        finally
        {
            CloseHandle(token);
        }
    }

    [DllImport("wtsapi32.dll", SetLastError = true)]
    private static extern bool WTSQueryUserToken(uint sessionId, out IntPtr token);

    [DllImport("userenv.dll", SetLastError = true)]
    private static extern bool CreateEnvironmentBlock(out IntPtr environment, IntPtr token, bool inherit);

    [DllImport("userenv.dll")]
    private static extern bool DestroyEnvironmentBlock(IntPtr environment);

    private static uint WaitForSingleObject(IntPtr handle, uint milliseconds) =>
        (uint)PInvoke.WaitForSingleObject((HANDLE)handle, milliseconds);

    private static bool TerminateProcess(IntPtr processHandle, uint exitCode) =>
        PInvoke.TerminateProcess((HANDLE)processHandle, exitCode);

    private static bool CloseHandle(IntPtr handle) => PInvoke.CloseHandle((HANDLE)handle);

    public void Start(Func<bool> installerActive)
    {
        if (_cts != null) return;
        _cts = new CancellationTokenSource();
        _workerThread = new Thread(() => MonitorLoop(_cts.Token, installerActive))
        {
            IsBackground = true,
            Name = "OsmiumBootHostSupervisor"
        };
        _workerThread.Start();
    }

    private void MonitorLoop(CancellationToken ct, Func<bool> installerActive)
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

        try
        {
            while (!ct.IsCancellationRequested)
            {
                try
                {
                    if (installerActive()) break;
                    bool enabled = ServiceAutoStartHelper.IsServiceAutoStartEnabled();
                    if (!enabled)
                    {
                        StopChildHost(stopEvt);
                    }
                    else
                    {
                        bool uiActive = ServiceAutoStartHelper.IsDesktopUiActive();
                        if (uiActive)
                        {
                            ReapIfExited();
                        }
                        else
                        {
                            uint activeSid = PInvoke.WTSGetActiveConsoleSessionId();
                            if (activeSid != 0 && activeSid != 0xFFFFFFFF)
                            {
                                bool alive = IsChildAlive();
                                if (alive && _hostSessionId != activeSid)
                                {
                                    StopChildHost(stopEvt);
                                    alive = false;
                                }

                                if (!alive)
                                {
                                    ServiceAutoStartHelper.SetNativeEventState(stopEvt, false);
                                    ServiceAutoStartHelper.SetNativeEventState(yieldEvt, false);
                                    ServiceAutoStartHelper.SetNativeEventState(forceYieldEvt, false);
                                    if (ct.IsCancellationRequested || installerActive()) break;
                                    LaunchChildHostInSession(activeSid);
                                }
                            }
                        }
                    }
                }
                catch
                {
                }

                ct.WaitHandle.WaitOne(1500);
            }

            StopChildHost(stopEvt);
        }
        finally
        {
            ServiceAutoStartHelper.CloseNativeHandle(stopEvt);
            ServiceAutoStartHelper.CloseNativeHandle(yieldEvt);
            ServiceAutoStartHelper.CloseNativeHandle(forceYieldEvt);
        }
    }

    private bool IsChildAlive()
    {
        if (_hostProcessHandle == IntPtr.Zero) return false;
        if (WaitForSingleObject(_hostProcessHandle, 0) == WaitTimeout)
        {
            return true;
        }

        CloseHandle(_hostProcessHandle);
        _hostProcessHandle = IntPtr.Zero;
        _hostSessionId = 0xFFFFFFFF;
        return false;
    }

    private void ReapIfExited()
    {
        if (_hostProcessHandle != IntPtr.Zero && WaitForSingleObject(_hostProcessHandle, 0) != WaitTimeout)
        {
            CloseHandle(_hostProcessHandle);
            _hostProcessHandle = IntPtr.Zero;
            _hostSessionId = 0xFFFFFFFF;
        }
    }

    private void StopChildHost(IntPtr stopEvt)
    {
        if (_hostProcessHandle == IntPtr.Zero) return;

        ServiceAutoStartHelper.SetNativeEventState(stopEvt, true);
        if (WaitForSingleObject(_hostProcessHandle, 3000) == WaitTimeout)
        {
            TerminateProcess(_hostProcessHandle, 0);
        }

        CloseHandle(_hostProcessHandle);
        _hostProcessHandle = IntPtr.Zero;
        _hostSessionId = 0xFFFFFFFF;
    }

    private void LaunchChildHostInSession(uint sessionId)
    {
        string? exePath = Environment.ProcessPath;
        if (string.IsNullOrWhiteSpace(exePath) || !File.Exists(exePath)) return;

        string dataDir = ServiceAutoStartHelper.GetServiceProfileDirectory();
        if (!Directory.Exists(dataDir))
        {
            try
            {
                Directory.CreateDirectory(dataDir);
            }
            catch
            {
                return;
            }
        }

        EnablePrivilege("SeTcbPrivilege");
        EnablePrivilege("SeAssignPrimaryTokenPrivilege");
        EnablePrivilege("SeIncreaseQuotaPrivilege");

        if (!OpenProcessToken(
                Process.GetCurrentProcess().Handle,
                TokenDuplicate | TokenAssignPrimary | TokenQuery | TokenAdjustDefault | TokenAdjustSessionId,
                out IntPtr selfToken))
        {
            return;
        }

        IntPtr dupToken = IntPtr.Zero;
        try
        {
            if (!DuplicateTokenEx(
                    selfToken,
                    MaximumAllowed,
                    IntPtr.Zero,
                    SecurityIdentification,
                    TokenPrimary,
                    out dupToken) ||
                dupToken == IntPtr.Zero)
            {
                return;
            }

            uint sidCopy = sessionId;
            if (!SetTokenInformation(dupToken, TokenSessionId, ref sidCopy, sizeof(uint)))
            {
                return;
            }

            string cmdLine = $"\"{exePath}\" --service-host --data-dir \"{dataDir}\"";
            string? workDir = Path.GetDirectoryName(exePath);

            if (CreateProcessOnInteractiveDesktop(dupToken, exePath, cmdLine, workDir, IntPtr.Zero, out var pi))
            {
                if ((IntPtr)pi.hThread != IntPtr.Zero) CloseHandle((IntPtr)pi.hThread);
                _hostProcessHandle = (IntPtr)pi.hProcess;
                _hostSessionId = sessionId;
            }
        }
        finally
        {
            CloseHandle(selfToken);
            if (dupToken != IntPtr.Zero) CloseHandle(dupToken);
        }
    }

    private static void EnablePrivilege(string name)
    {
        if (!OpenProcessToken(Process.GetCurrentProcess().Handle, TokenAdjustPrivileges | TokenQuery, out IntPtr token))
        {
            return;
        }

        try
        {
            if (!LookupPrivilegeValueW(null, name, out var luid)) return;
            var tp = new TokenPrivileges
            {
                PrivilegeCount = 1,
                Privileges = new LuidAndAttributes
                {
                    Luid = luid,
                    Attributes = SePrivilegeEnabled
                }
            };
            AdjustTokenPrivileges(token, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero);
        }
        finally
        {
            CloseHandle(token);
        }
    }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref _disposed, 1) != 0) return;
        try
        {
            _cts?.Cancel();
            _workerThread?.Join(4000);
        }
        catch
        {
        }
        finally
        {
            _cts?.Dispose();
            _cts = null;
        }
    }
}
