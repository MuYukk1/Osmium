using System.Collections.Concurrent;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.WindowsRuntime;
using System.Text;
using Microsoft.Win32.SafeHandles;
using Osmium.Core.Models;
using Osmium.Core.Network;
using Windows.Graphics.Imaging;
using Windows.Storage.Streams;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.Graphics.Gdi;
using Windows.Win32.System.Threading;
using Windows.Win32.UI.WindowsAndMessaging;
using Windows.Win32.Storage.FileSystem;
using Windows.Win32.UI.Shell;

namespace Osmium.Core.Services;

public sealed class QuickLaunchHostStartedEventArgs : EventArgs
{
    public required string AppName
    {
        get;
        init;
    }

    public required string ExePath
    {
        get;
        init;
    }

    public required string RequesterDeviceId
    {
        get;
        init;
    }

    public required bool IsLocalLaunch
    {
        get;
        init;
    }
}

public sealed partial class QuickLaunchHostService : IDisposable
{
    private const int IconSize = 64;
    private const int MaxIconDataChars = 90000;
    private const uint ShgfiIcon = 0x000000100;
    private const uint ShgfiLargeIcon = 0x000000000;
    private const uint DiNormal = 0x0003;
    private const uint DiMask = 0x0001;
    private const uint ProcessQueryLimitedInformation = 0x1000;
    private const int SwRestore = 9;
    private const int GwlExStyle = -20;
    private const int WsExToolWindow = 0x00000080;

    private readonly SettingsService _settings;
    private readonly AccountService _account;
    private readonly SignalingClient _signaling;
    private readonly P2PCoordinator _coordinator;
    private readonly LoggingService _log;

    private readonly ConcurrentDictionary<string, TaskCompletionSource<QuickLaunchBrowseResult>> _pendingBrowse =
        new(StringComparer.Ordinal);

    private readonly ConcurrentDictionary<string, TaskCompletionSource<QuickLaunchValidateResult>> _pendingValidate =
        new(StringComparer.Ordinal);

    private readonly ConcurrentDictionary<string, PendingStartTracker> _pendingStarts = new(StringComparer.Ordinal);

    private readonly object _hostGuardLock = new();
    private ActiveProcessGuard? _activeGuard;
    private int _disposed;

    private sealed class PendingStartTracker
    {
        public required string TargetDeviceId { get; init; }

        public required TaskCompletionSource<QuickLaunchStartResponse> Tcs
        {
            get;
            init;
        }

        public Action<string>? OnStatus
        {
            get;
            init;
        }
    }

    private sealed class ActiveProcessGuard(string requestId, string peer, string userId)
    {
        public string RequestId { get; } = requestId;
        public string RequesterDeviceId { get; } = peer;
        public string RequesterUserId { get; } = userId;
        public CancellationTokenSource Lifetime { get; } = new();
        public bool Ready { get; set; }
        public long AttachDeadline { get; set; }
        public string? SessionId { get; set; }
    }

    public bool HasActiveSessionGuard
    {
        get
        {
            lock (_hostGuardLock)
            {
                return _activeGuard?.SessionId != null;
            }
        }
    }

    public event Action<QuickLaunchHostStartedEventArgs>? AppLaunchedOnHost;

    public QuickLaunchHostService(
        SettingsService settings,
        AccountService account,
        SignalingClient signaling,
        P2PCoordinator coordinator,
        LoggingService log)
    {
        _settings = settings;
        _account = account;
        _signaling = signaling;
        _coordinator = coordinator;
        _log = log;

        _signaling.QuickLaunchBrowseRequestReceived += OnBrowseRequest;
        if (!_settings.IsServiceHostMode) _signaling.SteamLibraryRequested = ReadHostLibraryAsync;
        _signaling.QuickLaunchValidateRequestReceived += OnValidateRequest;
        _signaling.QuickLaunchStartRequestReceived += OnStartRequest;
        _signaling.QuickLaunchCancelReceived += OnCancelReceived;
        _signaling.QuickLaunchBrowseResponseReceived += OnBrowseResponse;
        _signaling.QuickLaunchValidateResponseReceived += OnValidateResponse;
        _signaling.QuickLaunchStartResponseReceived += OnStartResponse;
        _coordinator.HostSessionStarted += OnHostSessionStarted;
        _coordinator.HostSessionReleased += OnHostSessionReleased;
    }

    public async Task<QuickLaunchBrowseResult> BrowseAsync(string targetDeviceId, string path,
        CancellationToken ct = default)
    {
        string normTarget = DeviceIdentity.NormalizeDeviceId(targetDeviceId);
        string localId = DeviceIdentity.NormalizeDeviceId(_settings.Identity.DeviceId);
        if (string.Equals(normTarget, localId, StringComparison.Ordinal))
        {
            if (!_settings.Settings.HostAllowQuickLaunch)
            {
                return new QuickLaunchBrowseResult
                {
                    Ok = false,
                    Code = OsmiumErrorCode.QuickLaunchDisabled,
                    Reason = "QUICK_LAUNCH_DISABLED"
                };
            }

            return await Task.Run(() => BrowseLocalDirectory(path), ct);
        }

        string reqId = Guid.NewGuid().ToString("N");
        var tcs = new TaskCompletionSource<QuickLaunchBrowseResult>(TaskCreationOptions.RunContinuationsAsynchronously);
        _pendingBrowse[reqId] = tcs;
        try
        {
            bool sent = await _signaling.SendQuickLaunchBrowseRequestAsync(reqId, normTarget, path);
            if (!sent)
            {
                return new QuickLaunchBrowseResult
                {
                    RequestId = reqId,
                    Ok = false,
                    Code = OsmiumErrorCode.NetworkError,
                    Reason = "SIGNALING_DISCONNECTED"
                };
            }

            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeoutCts.CancelAfter(TimeSpan.FromSeconds(12));
            return await tcs.Task.WaitAsync(timeoutCts.Token);
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            return new QuickLaunchBrowseResult
            {
                RequestId = reqId,
                Ok = false,
                Code = OsmiumErrorCode.NetworkError,
                Reason = "TIMEOUT"
            };
        }
        finally
        {
            _pendingBrowse.TryRemove(reqId, out _);
        }
    }

    public async Task<QuickLaunchValidateResult> ValidateAsync(string targetDeviceId, string path,
        CancellationToken ct = default)
    {
        string normTarget = DeviceIdentity.NormalizeDeviceId(targetDeviceId);
        string localId = DeviceIdentity.NormalizeDeviceId(_settings.Identity.DeviceId);
        if (string.Equals(normTarget, localId, StringComparison.Ordinal))
        {
            if (!_settings.Settings.HostAllowQuickLaunch)
            {
                return new QuickLaunchValidateResult
                {
                    Ok = false,
                    Code = OsmiumErrorCode.QuickLaunchDisabled,
                    Reason = "QUICK_LAUNCH_DISABLED"
                };
            }

            return await Task.Run(() => ValidateLocalPathAsync(path), ct);
        }

        string reqId = Guid.NewGuid().ToString("N");
        var tcs = new TaskCompletionSource<QuickLaunchValidateResult>(
            TaskCreationOptions.RunContinuationsAsynchronously);
        _pendingValidate[reqId] = tcs;
        try
        {
            bool sent = await _signaling.SendQuickLaunchValidateRequestAsync(reqId, normTarget, path);
            if (!sent)
            {
                return new QuickLaunchValidateResult
                {
                    RequestId = reqId,
                    Ok = false,
                    Code = OsmiumErrorCode.NetworkError,
                    Reason = "SIGNALING_DISCONNECTED"
                };
            }

            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeoutCts.CancelAfter(TimeSpan.FromSeconds(15));
            return await tcs.Task.WaitAsync(timeoutCts.Token);
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            return new QuickLaunchValidateResult
            {
                RequestId = reqId,
                Ok = false,
                Code = OsmiumErrorCode.NetworkError,
                Reason = "TIMEOUT"
            };
        }
        finally
        {
            _pendingValidate.TryRemove(reqId, out _);
        }
    }

    public async Task<QuickLaunchStartResponse> StartRemoteAppAsync(
        string targetDeviceId,
        string appId,
        string exePath,
        string appName,
        Action<string>? onStatus = null,
        CancellationToken ct = default,
        string? steamMode = null,
        string? steamAction = null)
    {
        string normTarget = DeviceIdentity.NormalizeDeviceId(targetDeviceId);
        string reqId = Guid.NewGuid().ToString("N");
        ct.ThrowIfCancellationRequested();
        var tracker = new PendingStartTracker
        {
            TargetDeviceId = normTarget,
            Tcs =
                new TaskCompletionSource<QuickLaunchStartResponse>(TaskCreationOptions.RunContinuationsAsynchronously),
            OnStatus = onStatus
        };
        _pendingStarts[reqId] = tracker;
        try
        {
            bool sent = await _signaling.SendQuickLaunchStartRequestAsync(reqId, normTarget, appId, exePath, appName, steamMode, steamAction);
            if (!sent)
            {
                return new QuickLaunchStartResponse
                {
                    RequestId = reqId,
                    Status = "failed",
                    Ok = false,
                    Code = OsmiumErrorCode.NetworkError,
                    Reason = "SIGNALING_DISCONNECTED"
                };
            }

            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeoutCts.CancelAfter(TimeSpan.FromSeconds(42));
            return await tracker.Tcs.Task.WaitAsync(timeoutCts.Token);
        }
        catch (OperationCanceledException)
        {
            _ = _signaling.SendQuickLaunchCancelAsync(reqId, normTarget);
            if (ct.IsCancellationRequested) throw;
            return new QuickLaunchStartResponse
            {
                RequestId = reqId,
                Status = "failed",
                Ok = false,
                Code = OsmiumErrorCode.NetworkError,
                Reason = "LAUNCH_TIMEOUT"
            };
        }
        finally
        {
            _pendingStarts.TryRemove(reqId, out _);
        }
    }

    public bool TryLaunchLocalExecutable(string exePath, out string error, string? appName = null)
    {
        error = string.Empty;
        if (!TryNormalizeLocalPath(exePath, out string normPath) || !IsValidWindowsExecutable(normPath))
        {
            error = "INVALID_EXECUTABLE";
            return false;
        }

        try
        {
            string? dir = Path.GetDirectoryName(normPath);
            Process.Start(new ProcessStartInfo
            {
                FileName = normPath,
                WorkingDirectory = string.IsNullOrWhiteSpace(dir) ? Environment.CurrentDirectory : dir,
                UseShellExecute = true
            });
            string displayName = !string.IsNullOrWhiteSpace(appName)
                ? appName.Trim()
                : ExtractFriendlyExeName(normPath);
            AppLaunchedOnHost?.Invoke(new QuickLaunchHostStartedEventArgs
            {
                AppName = displayName,
                ExePath = normPath,
                RequesterDeviceId = DeviceIdentity.NormalizeDeviceId(_settings.Identity.DeviceId),
                IsLocalLaunch = true
            });
            return true;
        }
        catch (Exception ex)
        {
            error = ex.Message;
            return false;
        }
    }

    private void OnBrowseResponse(QuickLaunchBrowseResult res)
    {
        if (!string.IsNullOrEmpty(res.RequestId) && _pendingBrowse.TryRemove(res.RequestId, out var tcs))
        {
            tcs.TrySetResult(res);
        }
    }

    private void OnValidateResponse(QuickLaunchValidateResult res)
    {
        if (!string.IsNullOrEmpty(res.RequestId) && _pendingValidate.TryRemove(res.RequestId, out var tcs))
        {
            tcs.TrySetResult(res);
        }
    }

    private void OnStartResponse(QuickLaunchStartResponse res)
    {
        if (string.IsNullOrEmpty(res.RequestId)) return;
        if (!_pendingStarts.TryGetValue(res.RequestId, out var tracker)) return;
        if ((res.Ok || !string.IsNullOrEmpty(res.HostDeviceId)) &&
            DeviceIdentity.NormalizeDeviceId(res.HostDeviceId) != tracker.TargetDeviceId) return;
        if (string.Equals(res.Status, "launching", StringComparison.OrdinalIgnoreCase))
        {
            tracker.OnStatus?.Invoke("launching");
            return;
        }

        if (_pendingStarts.TryRemove(res.RequestId, out var finalTracker))
        {
            finalTracker.Tcs.TrySetResult(res);
        }
    }

    private void OnBrowseRequest(QuickLaunchBrowseRequestEventArgs req)
    {
        _ = Task.Run(async () =>
        {
            QuickLaunchBrowseResult res;
            if (!IsRequesterAuthorizedSameAccount(req.RequesterUserId))
            {
                res = new QuickLaunchBrowseResult
                {
                    RequestId = req.RequestId,
                    Ok = false,
                    Code = OsmiumErrorCode.Forbidden,
                    Reason = "FORBIDDEN"
                };
            }
            else if (!_settings.Settings.HostAllowQuickLaunch)
            {
                res = new QuickLaunchBrowseResult
                {
                    RequestId = req.RequestId,
                    Ok = false,
                    Code = OsmiumErrorCode.QuickLaunchDisabled,
                    Reason = "QUICK_LAUNCH_DISABLED"
                };
            }
            else
            {
                res = BrowseLocalDirectory(req.Path);
                res.RequestId = req.RequestId;
            }

            await _signaling.SendQuickLaunchBrowseResponseAsync(req.RequesterDeviceId, res);
        });
    }

    private void OnValidateRequest(QuickLaunchValidateRequestEventArgs req)
    {
        _ = Task.Run(async () =>
        {
            QuickLaunchValidateResult res;
            if (!IsRequesterAuthorizedSameAccount(req.RequesterUserId))
            {
                res = new QuickLaunchValidateResult
                {
                    RequestId = req.RequestId,
                    Ok = false,
                    Code = OsmiumErrorCode.Forbidden,
                    Reason = "FORBIDDEN"
                };
            }
            else if (!_settings.Settings.HostAllowQuickLaunch)
            {
                res = new QuickLaunchValidateResult
                {
                    RequestId = req.RequestId,
                    Ok = false,
                    Code = OsmiumErrorCode.QuickLaunchDisabled,
                    Reason = "QUICK_LAUNCH_DISABLED"
                };
            }
            else
            {
                res = await ValidateLocalPathAsync(req.Path);
                res.RequestId = req.RequestId;
            }

            await _signaling.SendQuickLaunchValidateResponseAsync(req.RequesterDeviceId, res);
        });
    }

    private void OnCancelReceived(string requestId, string requesterDeviceId)
    {
        lock (_hostGuardLock)
        {
            if (_activeGuard is { } guard && guard.RequestId == requestId &&
                IsRequesterAuthorizedSameAccount(guard.RequesterUserId) &&
                guard.RequesterDeviceId == DeviceIdentity.NormalizeDeviceId(requesterDeviceId))
                guard.Lifetime.Cancel();
        }
    }

    private void OnHostSessionStarted(HostSessionActiveInfo info)
    {
        lock (_hostGuardLock)
        {
            if (_activeGuard is not { Ready: true } guard || guard.Lifetime.IsCancellationRequested) return;
            if (!info.IsSameAccount || guard.RequesterDeviceId != DeviceIdentity.NormalizeDeviceId(info.PeerDeviceId) ||
                (!string.IsNullOrEmpty(info.ControllerUserId) &&
                 !string.Equals(info.ControllerUserId, guard.RequesterUserId, StringComparison.OrdinalIgnoreCase)) ||
                !IsRequesterAuthorizedSameAccount(guard.RequesterUserId))
            {
                guard.Lifetime.Cancel();
                return;
            }
            guard.SessionId = info.SessionId;
        }
    }

    private void OnHostSessionReleased(string sessionId, long? recoveryDeadline)
    {
        lock (_hostGuardLock)
        {
            if (_activeGuard is not { } guard || guard.SessionId != sessionId) return;
            guard.SessionId = null;
            if (recoveryDeadline is long deadline) guard.AttachDeadline = deadline;
            else guard.Lifetime.Cancel();
        }
    }

    private void OnStartRequest(QuickLaunchStartRequestEventArgs req)
    {
        string peer = DeviceIdentity.NormalizeDeviceId(req.RequesterDeviceId);
        if (string.IsNullOrWhiteSpace(req.RequestId) || string.IsNullOrEmpty(peer)) return;
        ActiveProcessGuard? guard = null;
        lock (_hostGuardLock)
        {
            if (_disposed != 0) return;
            if (_activeGuard == null)
            {
                guard = new ActiveProcessGuard(req.RequestId, peer, req.RequesterUserId);
                _activeGuard = guard;
            }
        }
        if (guard == null)
        {
            _ = FailLaunchAsync(req, OsmiumErrorCode.ConcurrentOperation, "HOST_BUSY");
            return;
        }
        _ = Task.Run(async () =>
        {
            try
            {
                await HandleStartRequestAsync(req, guard);
            }
            catch (OperationCanceledException) when (guard.Lifetime.IsCancellationRequested)
            {
            }
            catch (Exception ex)
            {
                _log.Error($"QuickLaunch error: {ex.Message}");
                if (!guard.Ready && !guard.Lifetime.IsCancellationRequested)
                    await FailLaunchAsync(req, OsmiumErrorCode.InternalError, "LAUNCH_ERROR");
            }
            finally
            {
                lock (_hostGuardLock)
                {
                    if (ReferenceEquals(_activeGuard, guard)) _activeGuard = null;
                    guard.Lifetime.Dispose();
                }
            }
        });
    }

    private Task<bool> FailLaunchAsync(QuickLaunchStartRequestEventArgs req, int code, string reason) =>
        _signaling.SendQuickLaunchStartResponseAsync(req.RequesterDeviceId, new QuickLaunchStartResponse
        {
            RequestId = req.RequestId,
            Status = "failed",
            Ok = false,
            Code = code,
            Reason = reason
        });

    private (int Code, string Reason)? LaunchBlock(QuickLaunchStartRequestEventArgs req)
    {
        if (!IsRequesterAuthorizedSameAccount(req.RequesterUserId))
            return (OsmiumErrorCode.Forbidden, "FORBIDDEN");
        if (!_settings.Settings.HostAllowQuickLaunch)
            return (OsmiumErrorCode.QuickLaunchDisabled, "QUICK_LAUNCH_DISABLED");
        if (!_coordinator.EffectiveAllowRemoteControl)
            return (OsmiumErrorCode.RemoteDisabled, "REMOTE_DISABLED");
        if (_coordinator.IsControllingDevice(req.RequesterDeviceId))
            return (OsmiumErrorCode.ReverseSession, string.Empty);
        if (_coordinator.HasActiveHostPipeline)
            return (OsmiumErrorCode.ConcurrentOperation, "HOST_BUSY");
        return null;
    }

    private async Task HandleStartRequestAsync(QuickLaunchStartRequestEventArgs req, ActiveProcessGuard guard)
    {
        var token = guard.Lifetime.Token;
        token.ThrowIfCancellationRequested();
        if (LaunchBlock(req) is { } blocked)
        {
            await FailLaunchAsync(req, blocked.Code, blocked.Reason);
            return;
        }

        if (SteamShortcut.GetId(req.ExePath) is { } steamId)
        {
            await StartSteamOnHostAsync(steamId, req, guard);
            return;
        }

        if (!TryNormalizeLocalPath(req.ExePath, out string exePath))
        {
            await FailLaunchAsync(req, OsmiumErrorCode.InvalidInput, "INVALID_PATH");
            return;
        }

        string? dirPath = Path.GetDirectoryName(exePath);
        if (string.IsNullOrWhiteSpace(dirPath) || !Directory.Exists(dirPath))
        {
            await FailLaunchAsync(req, OsmiumErrorCode.QuickLaunchNotFound, "DIRECTORY_NOT_FOUND");
            return;
        }

        if (!File.Exists(exePath) || !IsValidWindowsExecutable(exePath))
        {
            await FailLaunchAsync(req, OsmiumErrorCode.QuickLaunchNotFound, "BINARY_NOT_FOUND");
            return;
        }

        if (!await _signaling.SendQuickLaunchStartResponseAsync(req.RequesterDeviceId, new QuickLaunchStartResponse
            {
                RequestId = req.RequestId,
                Status = "launching",
                Ok = true,
                Code = OsmiumErrorCode.Ok
            })) return;

        token.ThrowIfCancellationRequested();
        if (LaunchBlock(req) is { } changed)
        {
            await FailLaunchAsync(req, changed.Code, changed.Reason);
            return;
        }

        SafeFileHandle job;
        try
        {
            job = WindowsProcessJob.Start(exePath, new StringBuilder($"\"{exePath}\""), dirPath);
        }
        catch (Exception ex)
        {
            _log.Warn($"QuickLaunch failed to start '{exePath}': {ex.Message}");
            await FailLaunchAsync(req, OsmiumErrorCode.InternalError, "PROCESS_START_FAILED");
            return;
        }

        using var ownedProcesses = job;
        token.ThrowIfCancellationRequested();
        AppLaunchedOnHost?.Invoke(new QuickLaunchHostStartedEventArgs
        {
            AppName = string.IsNullOrWhiteSpace(req.AppName) ? ExtractFriendlyExeName(exePath) : req.AppName.Trim(),
            ExePath = exePath,
            RequesterDeviceId = guard.RequesterDeviceId,
            IsLocalLaunch = false
        });

        var (pid, reused) = await WaitForLaunchAsync(job, exePath, token);
        using var existing = reused;
        token.ThrowIfCancellationRequested();
        if (pid <= 0)
        {
            if (pid == 0) await FailLaunchAsync(req, OsmiumErrorCode.QuickLaunchNotFound, "PROCESS_EXITED_EARLY");
            else await FailLaunchAsync(req, OsmiumErrorCode.InternalError, "FOREGROUND_TIMEOUT");
            return;
        }
        if (LaunchBlock(req) is { } unavailable)
        {
            await FailLaunchAsync(req, unavailable.Code, unavailable.Reason);
            return;
        }

        lock (_hostGuardLock)
        {
            token.ThrowIfCancellationRequested();
            guard.Ready = true;
            guard.AttachDeadline = Environment.TickCount64 + 60000;
        }

        if (!await _signaling.SendQuickLaunchStartResponseAsync(req.RequesterDeviceId, new QuickLaunchStartResponse
            {
                RequestId = req.RequestId,
                Status = "ready",
                Ok = true,
                Code = OsmiumErrorCode.Ok,
                Pid = pid
            })) return;
        await MonitorProcessExitLoopAsync(guard, job, existing);
    }

    private static Process? FindRunningInstance(string exePath)
    {
        using var current = Process.GetCurrentProcess();
        var candidates = Process.GetProcessesByName(Path.GetFileNameWithoutExtension(exePath));
        Process? found = null;
        foreach (var candidate in candidates)
        {
            try
            {
                if (found == null && candidate.SessionId == current.SessionId &&
                    string.Equals(TryGetProcessImagePath(candidate.Id), exePath, StringComparison.OrdinalIgnoreCase) &&
                    !candidate.HasExited)
                {
                    found = candidate;
                    continue;
                }
            }
            catch (InvalidOperationException) {}
            catch (System.ComponentModel.Win32Exception) {}
            candidate.Dispose();
        }
        return found;
    }

    private static async Task<(int Pid, Process? Reused)> WaitForLaunchAsync(
        SafeFileHandle job, string exePath, CancellationToken token)
    {
        var sw = Stopwatch.StartNew();
        int promoteAttempts = 0;
        int stablePid = 0;
        long stableSince = 0;
        while (sw.ElapsedMilliseconds < 35000)
        {
            token.ThrowIfCancellationRequested();
            var pids = WindowsProcessJob.ProcessIds(job);
            IntPtr foreground = GetForegroundWindow();
            if (foreground != IntPtr.Zero && IsWindowVisible(foreground) && !IsIconic(foreground))
            {
                GetWindowThreadProcessId(foreground, out uint rawPid);
                int pid = (int)rawPid;
                if (pids.Contains(pid)) return (pid, null);
            }

            if (promoteAttempts < 12)
            {
                IntPtr window = FindVisibleTopLevelWindowForPids(pids);
                if (window != IntPtr.Zero)
                {
                    promoteAttempts++;
                    if (IsIconic(window)) ShowWindow(window, SwRestore);
                    SetForegroundWindow(window);
                }
            }

            if (pids.Count > 0)
            {
                if (!pids.Contains(stablePid))
                {
                    stablePid = pids.Min();
                    stableSince = sw.ElapsedMilliseconds;
                }
                else if (sw.ElapsedMilliseconds - stableSince >= 1500)
                {
                    return (stablePid, null);
                }
            }
            else
            {
                stablePid = 0;
                if (sw.ElapsedMilliseconds >= 2500)
                {
                    var running = FindRunningInstance(exePath);
                    return (running?.Id ?? 0, running);
                }
            }
            await Task.Delay(120, token);
        }
        return (-1, null);
    }

    private async Task MonitorProcessExitLoopAsync(ActiveProcessGuard guard, SafeFileHandle job, Process? existing)
    {
        var token = guard.Lifetime.Token;
        while (true)
        {
            await Task.Delay(500, token);
            string? sessionId;
            lock (_hostGuardLock)
            {
                token.ThrowIfCancellationRequested();
                sessionId = guard.SessionId;
                if (sessionId == null && Environment.TickCount64 >= guard.AttachDeadline) return;
            }
            if (sessionId == null) continue;
            bool exited = existing?.HasExited ?? WindowsProcessJob.ProcessIds(job).Count == 0;
            if (!exited) continue;
            _coordinator.StopQuickLaunchSession(sessionId);
            return;
        }
    }

    private bool IsRequesterAuthorizedSameAccount(string requesterUserId)
    {
        return _account.IsLoggedIn &&
               !string.IsNullOrWhiteSpace(requesterUserId) &&
               string.Equals(requesterUserId.Trim(), _account.CurrentUserId, StringComparison.OrdinalIgnoreCase);
    }

    public static QuickLaunchBrowseResult BrowseLocalDirectory(string? rawPath)
    {
        if (string.IsNullOrWhiteSpace(rawPath))
        {
            var drives = new List<QuickLaunchBrowseEntry>();
            foreach (var d in DriveInfo.GetDrives())
            {
                try
                {
                    if (!d.IsReady) continue;
                    if (d.DriveType is not (DriveType.Fixed or DriveType.Removable)) continue;
                    string label = string.IsNullOrWhiteSpace(d.VolumeLabel)
                        ? d.Name.TrimEnd('\\')
                        : $"{d.Name.TrimEnd('\\')} ({d.VolumeLabel})";
                    drives.Add(new QuickLaunchBrowseEntry { Name = label, Path = d.Name });
                }
                catch
                {
                }
            }

            return new QuickLaunchBrowseResult
            {
                Ok = true,
                Code = OsmiumErrorCode.Ok,
                CurrentPath = string.Empty,
                ParentPath = string.Empty,
                Directories = drives,
                Executables = []
            };
        }

        if (!TryNormalizeLocalPath(rawPath, out string normPath))
        {
            return new QuickLaunchBrowseResult
            {
                Ok = false,
                Code = OsmiumErrorCode.InvalidInput,
                Reason = "INVALID_PATH"
            };
        }

        if (File.Exists(normPath))
        {
            normPath = Path.GetDirectoryName(normPath) ?? normPath;
        }

        if (!Directory.Exists(normPath))
        {
            return new QuickLaunchBrowseResult
            {
                Ok = false,
                Code = OsmiumErrorCode.QuickLaunchNotFound,
                Reason = "DIRECTORY_NOT_FOUND"
            };
        }

        var dirs = new List<QuickLaunchBrowseEntry>();
        var exes = new List<QuickLaunchBrowseEntry>();

        try
        {
            foreach (string sub in Directory.EnumerateDirectories(normPath))
            {
                try
                {
                    var di = new DirectoryInfo(sub);
                    if ((di.Attributes & (FileAttributes.Hidden | FileAttributes.System)) ==
                        (FileAttributes.Hidden | FileAttributes.System))
                    {
                        continue;
                    }

                    dirs.Add(new QuickLaunchBrowseEntry { Name = di.Name, Path = di.FullName });
                    if (dirs.Count >= 300) break;
                }
                catch
                {
                }
            }

            foreach (string file in Directory.EnumerateFiles(normPath, "*.exe", SearchOption.TopDirectoryOnly))
            {
                try
                {
                    var fi = new FileInfo(file);
                    exes.Add(new QuickLaunchBrowseEntry { Name = fi.Name, Path = fi.FullName });
                    if (exes.Count >= 200) break;
                }
                catch
                {
                }
            }
        }
        catch (UnauthorizedAccessException)
        {
            return new QuickLaunchBrowseResult
            {
                Ok = false,
                Code = OsmiumErrorCode.Forbidden,
                Reason = "ACCESS_DENIED"
            };
        }
        catch (Exception ex)
        {
            return new QuickLaunchBrowseResult
            {
                Ok = false,
                Code = OsmiumErrorCode.InternalError,
                Reason = ex.Message
            };
        }

        dirs.Sort((a, b) => StringComparer.OrdinalIgnoreCase.Compare(a.Name, b.Name));
        exes.Sort((a, b) => StringComparer.OrdinalIgnoreCase.Compare(a.Name, b.Name));

        string parentPath = string.Empty;
        try
        {
            var parent = Directory.GetParent(normPath.TrimEnd('\\'));
            if (parent != null)
            {
                parentPath = parent.FullName;
            }
        }
        catch
        {
        }

        return new QuickLaunchBrowseResult
        {
            Ok = true,
            Code = OsmiumErrorCode.Ok,
            CurrentPath = normPath,
            ParentPath = parentPath,
            Directories = dirs,
            Executables = exes
        };
    }

    public static async Task<QuickLaunchValidateResult> ValidateLocalPathAsync(string? rawPath)
    {
        if (!TryNormalizeLocalPath(rawPath, out string normPath))
        {
            return new QuickLaunchValidateResult
            {
                Ok = false,
                Code = OsmiumErrorCode.InvalidInput,
                Reason = "INVALID_PATH"
            };
        }

        if (File.Exists(normPath))
        {
            if (!IsValidWindowsExecutable(normPath))
            {
                return new QuickLaunchValidateResult
                {
                    Ok = false,
                    Code = OsmiumErrorCode.InvalidInput,
                    Reason = "NOT_VALID_EXE"
                };
            }

            string? iconData = await TryExtractExeIconDataUriAsync(normPath);
            return new QuickLaunchValidateResult
            {
                Ok = true,
                Code = OsmiumErrorCode.Ok,
                NeedsExeSelection = false,
                DirectoryPath = Path.GetDirectoryName(normPath) ?? string.Empty,
                ResolvedExePath = normPath,
                SuggestedName = ExtractFriendlyExeName(normPath),
                IconData = iconData,
                Candidates = []
            };
        }

        if (!Directory.Exists(normPath))
        {
            return new QuickLaunchValidateResult
            {
                Ok = false,
                Code = OsmiumErrorCode.QuickLaunchNotFound,
                Reason = "PATH_NOT_FOUND"
            };
        }

        var validExes = new List<QuickLaunchBrowseEntry>();
        try
        {
            foreach (string file in Directory.EnumerateFiles(normPath, "*.exe", SearchOption.TopDirectoryOnly))
            {
                if (IsValidWindowsExecutable(file))
                {
                    validExes.Add(new QuickLaunchBrowseEntry
                    {
                        Name = Path.GetFileName(file),
                        Path = file
                    });
                    if (validExes.Count >= 100) break;
                }
            }
        }
        catch (UnauthorizedAccessException)
        {
            return new QuickLaunchValidateResult
            {
                Ok = false,
                Code = OsmiumErrorCode.Forbidden,
                Reason = "ACCESS_DENIED"
            };
        }

        if (validExes.Count == 0)
        {
            return new QuickLaunchValidateResult
            {
                Ok = false,
                Code = OsmiumErrorCode.QuickLaunchNotFound,
                Reason = "NO_EXECUTABLE_IN_DIR",
                DirectoryPath = normPath
            };
        }

        string folderName = new DirectoryInfo(normPath).Name;
        validExes.Sort((a, b) =>
        {
            int sa = ScoreExeCandidate(a.Name, folderName);
            int sb = ScoreExeCandidate(b.Name, folderName);
            if (sa != sb) return sb.CompareTo(sa);
            return StringComparer.OrdinalIgnoreCase.Compare(a.Name, b.Name);
        });

        if (validExes.Count == 1)
        {
            string onlyExe = validExes[0].Path;
            string? iconData = await TryExtractExeIconDataUriAsync(onlyExe);
            return new QuickLaunchValidateResult
            {
                Ok = true,
                Code = OsmiumErrorCode.Ok,
                NeedsExeSelection = false,
                DirectoryPath = normPath,
                ResolvedExePath = onlyExe,
                SuggestedName = ExtractFriendlyExeName(onlyExe),
                IconData = iconData,
                Candidates = validExes
            };
        }

        return new QuickLaunchValidateResult
        {
            Ok = true,
            Code = OsmiumErrorCode.Ok,
            NeedsExeSelection = true,
            DirectoryPath = normPath,
            Candidates = validExes
        };
    }

    private static int ScoreExeCandidate(string fileName, string folderName)
    {
        string lower = fileName.ToLowerInvariant();
        if (lower.Contains("unins") || lower.Contains("crash") || lower.Contains("redist") ||
            lower.Contains("vcredist") || lower.Contains("dxsetup") || lower.Contains("updater"))
        {
            return -10;
        }

        string noExt = Path.GetFileNameWithoutExtension(fileName);
        if (!string.IsNullOrWhiteSpace(folderName) &&
            string.Equals(noExt, folderName, StringComparison.OrdinalIgnoreCase))
        {
            return 20;
        }

        return 0;
    }

    public static bool TryNormalizeLocalPath(string? rawPath, out string normalized)
    {
        normalized = string.Empty;
        if (string.IsNullOrWhiteSpace(rawPath)) return false;

        string trimmed = rawPath.Trim().Trim('"');
        if (trimmed.Length < 2 || trimmed.Length > 520) return false;
        if (trimmed.StartsWith(@"\\", StringComparison.Ordinal) || trimmed.Contains("..", StringComparison.Ordinal))
        {
            return false;
        }

        if (!char.IsAsciiLetter(trimmed[0]) || trimmed[1] != ':') return false;
        if (trimmed.Length == 2) trimmed += @"\";
        else if (trimmed[2] != '\\') return false;

        try
        {
            string full = Path.GetFullPath(trimmed);
            if (!Path.IsPathFullyQualified(full) || full.StartsWith(@"\\", StringComparison.Ordinal))
            {
                return false;
            }

            normalized = full;
            return true;
        }
        catch
        {
            return false;
        }
    }

    public static bool IsValidWindowsExecutable(string filePath)
    {
        try
        {
            if (!filePath.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) return false;
            var fi = new FileInfo(filePath);
            if (!fi.Exists || fi.Length < 64) return false;

            using var fs = new FileStream(filePath, FileMode.Open, FileAccess.Read,
                FileShare.ReadWrite | FileShare.Delete);
            Span<byte> header = stackalloc byte[64];
            if (fs.Read(header) < 64) return false;
            if (header[0] != 0x4D || header[1] != 0x5A) return false;

            int peOffset = BitConverter.ToInt32(header.Slice(60, 4));
            if (peOffset < 64 || peOffset > fi.Length - 4) return false;

            fs.Seek(peOffset, SeekOrigin.Begin);
            Span<byte> peSig = stackalloc byte[4];
            if (fs.Read(peSig) < 4) return false;
            return peSig[0] == 0x50 && peSig[1] == 0x45 && peSig[2] == 0x00 && peSig[3] == 0x00;
        }
        catch
        {
            return false;
        }
    }

    private static string ExtractFriendlyExeName(string exePath)
    {
        string fallback = Path.GetFileNameWithoutExtension(exePath);
        try
        {
            var info = FileVersionInfo.GetVersionInfo(exePath);
            string? candidate = !string.IsNullOrWhiteSpace(info.ProductName)
                ? info.ProductName.Trim()
                : (!string.IsNullOrWhiteSpace(info.FileDescription) ? info.FileDescription.Trim() : null);

            if (!string.IsNullOrWhiteSpace(candidate) &&
                candidate.Length <= 64 &&
                !candidate.Contains("Operating System", StringComparison.OrdinalIgnoreCase))
            {
                return candidate;
            }
        }
        catch
        {
        }

        return string.IsNullOrWhiteSpace(fallback) ? "App" : fallback;
    }

    internal static byte[]? ReadExecutableIcon(string exePath, int size, bool shellFallback)
    {
        IntPtr hIcon = IntPtr.Zero;
        try
        {
            IntPtr[] icons = new IntPtr[1];
            uint[] ids = new uint[1];
            uint extracted = PrivateExtractIconsW(exePath, 0, size, size, icons, ids, 1, 0);
            if (extracted > 0 && icons[0] != IntPtr.Zero)
            {
                hIcon = icons[0];
            }

            if (shellFallback && hIcon == IntPtr.Zero)
            {
                var shfi = new SHFILEINFOW();
                if (SHGetFileInfoW(exePath, 0, ref shfi, (uint)Marshal.SizeOf<SHFILEINFOW>(),
                        ShgfiIcon | ShgfiLargeIcon) != IntPtr.Zero)
                {
                    hIcon = (IntPtr)shfi.hIcon;
                }
            }

            if (hIcon == IntPtr.Zero) return null;

            return RenderIconToBgra(hIcon, size);
        }
        catch (Exception) { return null; }
        finally
        {
            if (hIcon != IntPtr.Zero)
            {
                DestroyIcon(hIcon);
            }
        }
    }

    public static async Task<string?> TryExtractExeIconDataUriAsync(string exePath)
    {
        try
        {
            byte[]? bgra = ReadExecutableIcon(exePath, IconSize, true);
            if (bgra == null) return null;

            using var outStream = new InMemoryRandomAccessStream();
            var encoder = await BitmapEncoder.CreateAsync(BitmapEncoder.PngEncoderId, outStream);
            encoder.SetPixelData(
                BitmapPixelFormat.Bgra8,
                BitmapAlphaMode.Premultiplied,
                IconSize,
                IconSize,
                96,
                96,
                bgra);
            await encoder.FlushAsync();

            if (outStream.Size == 0 || outStream.Size > 65536) return null;
            byte[] pngBytes = new byte[outStream.Size];
            outStream.Seek(0);
            await outStream.ReadAsync(pngBytes.AsBuffer(), (uint)pngBytes.Length, InputStreamOptions.None);
            string uri = "data:image/png;base64," + Convert.ToBase64String(pngBytes);
            return uri.Length <= MaxIconDataChars ? uri : null;
        }
        catch
        {
            return null;
        }
    }

    private static byte[]? RenderIconToBgra(IntPtr hIcon, int size)
    {
        IntPtr hdc = IntPtr.Zero;
        IntPtr hBitmap = IntPtr.Zero;
        IntPtr oldObj = IntPtr.Zero;
        try
        {
            hdc = CreateCompatibleDC(IntPtr.Zero);
            if (hdc == IntPtr.Zero) return null;

            var bmi = new BitmapInfo
            {
                bmiHeader = new BitmapInfoHeader
                {
                    biSize = (uint)Marshal.SizeOf<BitmapInfoHeader>(),
                    biWidth = size,
                    biHeight = -size,
                    biPlanes = 1,
                    biBitCount = 32,
                    biCompression = 0
                }
            };

            hBitmap = CreateDIBSection(hdc, in bmi, 0, out IntPtr bitsPtr, IntPtr.Zero, 0);
            if (hBitmap == IntPtr.Zero || bitsPtr == IntPtr.Zero) return null;

            oldObj = SelectObject(hdc, hBitmap);
            int byteCount = size * size * 4;
            byte[] pixels = new byte[byteCount];
            Marshal.Copy(pixels, 0, bitsPtr, byteCount);

            if (!DrawIconEx(hdc, 0, 0, hIcon, size, size, 0, IntPtr.Zero, DiNormal))
            {
                return null;
            }

            Marshal.Copy(bitsPtr, pixels, 0, byteCount);

            bool hasAlpha = false;
            for (int i = 3; i < byteCount; i += 4)
            {
                if (pixels[i] != 0)
                {
                    hasAlpha = true;
                    break;
                }
            }

            if (!hasAlpha)
            {
                byte[] maskBuf = new byte[byteCount];
                Array.Fill(maskBuf, (byte)0xFF);
                Marshal.Copy(maskBuf, 0, bitsPtr, byteCount);
                if (DrawIconEx(hdc, 0, 0, hIcon, size, size, 0, IntPtr.Zero, DiMask))
                {
                    Marshal.Copy(bitsPtr, maskBuf, 0, byteCount);
                    for (int i = 0; i < byteCount; i += 4)
                    {
                        bool opaque = maskBuf[i] < 128;
                        if (opaque)
                        {
                            pixels[i + 3] = 255;
                        }
                        else
                        {
                            pixels[i] = 0;
                            pixels[i + 1] = 0;
                            pixels[i + 2] = 0;
                            pixels[i + 3] = 0;
                        }
                    }
                }
            }

            return pixels;
        }
        finally
        {
            if (oldObj != IntPtr.Zero && hdc != IntPtr.Zero) SelectObject(hdc, oldObj);
            if (hBitmap != IntPtr.Zero) DeleteObject(hBitmap);
            if (hdc != IntPtr.Zero) DeleteDC(hdc);
        }
    }

    internal static string? TryGetProcessImagePath(int pid)
    {
        IntPtr hProc = OpenProcess(ProcessQueryLimitedInformation, false, (uint)pid);
        if (hProc == IntPtr.Zero) return null;
        try
        {
            var sb = new StringBuilder(1024);
            uint len = (uint)sb.Capacity;
            if (QueryFullProcessImageNameW(hProc, 0, sb, ref len) && len > 0)
            {
                return sb.ToString(0, (int)len);
            }

            return null;
        }
        finally
        {
            CloseHandle(hProc);
        }
    }

    private static IntPtr FindVisibleTopLevelWindowForPids(HashSet<int> pids)
    {
        IntPtr found = IntPtr.Zero;
        EnumWindows((hwnd, _) =>
        {
            if (!IsWindowVisible(hwnd)) return true;
            GetWindowThreadProcessId(hwnd, out uint pidRaw);
            if (!pids.Contains((int)pidRaw)) return true;

            int exStyle = GetWindowLongW(hwnd, GwlExStyle);
            if ((exStyle & WsExToolWindow) != 0) return true;

            if (GetWindowRect(hwnd, out var rc))
            {
                int w = rc.Right - rc.Left;
                int h = rc.Bottom - rc.Top;
                if (w >= 80 && h >= 60)
                {
                    found = hwnd;
                    return false;
                }
            }

            return true;
        }, IntPtr.Zero);
        return found;
    }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref _disposed, 1) != 0) return;

        _signaling.QuickLaunchBrowseRequestReceived -= OnBrowseRequest;
        _signaling.SteamLibraryRequested = null;
        _signaling.QuickLaunchValidateRequestReceived -= OnValidateRequest;
        _signaling.QuickLaunchStartRequestReceived -= OnStartRequest;
        _signaling.QuickLaunchCancelReceived -= OnCancelReceived;
        _signaling.QuickLaunchBrowseResponseReceived -= OnBrowseResponse;
        _signaling.QuickLaunchValidateResponseReceived -= OnValidateResponse;
        _signaling.QuickLaunchStartResponseReceived -= OnStartResponse;
        _coordinator.HostSessionStarted -= OnHostSessionStarted;
        _coordinator.HostSessionReleased -= OnHostSessionReleased;

        lock (_hostGuardLock)
        {
            _activeGuard?.Lifetime.Cancel();
        }
    }

    private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [StructLayout(LayoutKind.Sequential)]
    private struct BitmapInfoHeader
    {
        public uint biSize;
        public int biWidth;
        public int biHeight;
        public ushort biPlanes;
        public ushort biBitCount;
        public uint biCompression;
        public uint biSizeImage;
        public int biXPelsPerMeter;
        public int biYPelsPerMeter;
        public uint biClrUsed;
        public uint biClrImportant;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct BitmapInfo
    {
        public BitmapInfoHeader bmiHeader;
        public uint bmiColors;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Rect
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    private static unsafe uint PrivateExtractIconsW(
        string szFileName,
        int nIconIndex,
        int cxIcon,
        int cyIcon,
        IntPtr[] phicon,
        uint[] piconid,
        uint nIcons,
        uint flags)
    {
        fixed (char* pSzFileName = szFileName)
        fixed (IntPtr* pPhicon = phicon)
        fixed (uint* pPiconid = piconid)
        {
            return PInvoke.PrivateExtractIconsW(
                new PCWSTR(pSzFileName), nIconIndex, cxIcon, cyIcon, (HICON*)pPhicon, pPiconid, nIcons, flags);
        }
    }

    private static unsafe IntPtr SHGetFileInfoW(
        string path, uint fileAttributes, ref SHFILEINFOW info, uint size, uint flags)
    {
        fixed (char* pathPointer = path)
        fixed (SHFILEINFOW* infoPointer = &info)
        {
            return (IntPtr)PInvoke.SHGetFileInfoW(new PCWSTR(pathPointer),
                (FILE_FLAGS_AND_ATTRIBUTES)fileAttributes, infoPointer, size, (SHGFI_FLAGS)flags);
        }
    }

    private static bool DestroyIcon(IntPtr hIcon) => PInvoke.DestroyIcon((HICON)hIcon);

    private static bool DrawIconEx(
        IntPtr hdc,
        int xLeft,
        int yTop,
        IntPtr hIcon,
        int cxWidth,
        int cyWidth,
        uint istepIfAniCur,
        IntPtr hbrFlickerFreeDraw,
        uint diFlags) =>
        PInvoke.DrawIconEx(
            (HDC)hdc, xLeft, yTop, (HICON)hIcon, cxWidth, cyWidth, istepIfAniCur, (HBRUSH)hbrFlickerFreeDraw,
            (DI_FLAGS)diFlags);

    private static IntPtr CreateCompatibleDC(IntPtr hdc) => (IntPtr)PInvoke.CreateCompatibleDC((HDC)hdc);

    private static bool DeleteDC(IntPtr hdc) => PInvoke.DeleteDC((HDC)hdc);

    private static unsafe IntPtr CreateDIBSection(
        IntPtr hdc,
        in BitmapInfo pbmi,
        uint usage,
        out IntPtr ppvBits,
        IntPtr hSection,
        uint offset)
    {
        ppvBits = default;
        fixed (BitmapInfo* pPbmi = &pbmi)
        fixed (IntPtr* pPpvBits = &ppvBits)
        {
            return (IntPtr)PInvoke.CreateDIBSection(
                (HDC)hdc, (BITMAPINFO*)pPbmi, (DIB_USAGE)usage, (void**)pPpvBits, (HANDLE)hSection, offset);
        }
    }

    private static IntPtr SelectObject(IntPtr hdc, IntPtr h) => (IntPtr)PInvoke.SelectObject((HDC)hdc, (HGDIOBJ)h);

    private static bool DeleteObject(IntPtr ho) => PInvoke.DeleteObject((HGDIOBJ)ho);

    private static IntPtr GetForegroundWindow() => (IntPtr)PInvoke.GetForegroundWindow();

    private static bool IsWindowVisible(IntPtr hWnd) => PInvoke.IsWindowVisible((HWND)hWnd);

    private static bool IsIconic(IntPtr hWnd) => PInvoke.IsIconic((HWND)hWnd);

    private static bool ShowWindow(IntPtr hWnd, int nCmdShow) => PInvoke.ShowWindow((HWND)hWnd, (SHOW_WINDOW_CMD)nCmdShow);

    private static bool SetForegroundWindow(IntPtr hWnd) => PInvoke.SetForegroundWindow((HWND)hWnd);

    private static unsafe uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId)
    {
        lpdwProcessId = default;
        fixed (uint* pLpdwProcessId = &lpdwProcessId)
        {
            return PInvoke.GetWindowThreadProcessId((HWND)hWnd, pLpdwProcessId);
        }
    }

    private static unsafe bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam)
    {
        bool result = PInvoke.EnumWindows(
            (delegate* unmanaged[Stdcall]<HWND, LPARAM, BOOL>)Marshal.GetFunctionPointerForDelegate(lpEnumFunc),
            (LPARAM)lParam);
        GC.KeepAlive(lpEnumFunc);
        return result;
    }

    private static int GetWindowLongW(IntPtr hWnd, int nIndex) =>
        PInvoke.GetWindowLongW((HWND)hWnd, (WINDOW_LONG_PTR_INDEX)nIndex);

    private static unsafe bool GetWindowRect(IntPtr hWnd, out Rect lpRect)
    {
        lpRect = default;
        fixed (Rect* pLpRect = &lpRect)
        {
            return PInvoke.GetWindowRect((HWND)hWnd, (RECT*)pLpRect);
        }
    }

    private static IntPtr OpenProcess(uint dwDesiredAccess, bool bInheritHandle, uint dwProcessId) =>
        (IntPtr)PInvoke.OpenProcess((PROCESS_ACCESS_RIGHTS)dwDesiredAccess, bInheritHandle, dwProcessId);

    private static unsafe bool QueryFullProcessImageNameW(IntPtr hProcess, uint dwFlags, StringBuilder lpExeName,
        ref uint lpdwSize)
    {
        char[] buffer = new char[checked((int)lpdwSize)];
        fixed (char* pBuffer = buffer)
        fixed (uint* pLpdwSize = &lpdwSize)
        {
            bool result = PInvoke.QueryFullProcessImageNameW(
                (HANDLE)hProcess, (PROCESS_NAME_FORMAT)dwFlags, new PWSTR(pBuffer), pLpdwSize);
            if (result)
            {
                lpExeName.Clear();
                lpExeName.Append(buffer, 0, (int)lpdwSize);
            }
            return result;
        }
    }

    private static bool CloseHandle(IntPtr hObject) => PInvoke.CloseHandle((HANDLE)hObject);
}
