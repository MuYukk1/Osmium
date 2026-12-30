using Microsoft.UI.Xaml;
using Osmium.App.Services;
using Osmium.App.Views;
using Osmium.Core.Network;

namespace Osmium.App;

public partial class App
{
    internal async Task RunRemoteConnectionAsync(string targetName,
        Func<ClientConnectUiSink, CancellationToken, Task<(bool Success, string Message)>> connect,
        string? heading = null, string? initialStage = null, CancellationToken cancellation = default,
        bool pairedLan = false, bool closeOnFailure = false, bool openTerminal = false)
    {
        var owner = (Engine.AccountService.IsLoggedIn, Engine.AccountService.CurrentUserId,
            Engine.SettingsService.Settings.SignalingServerUrl);
        bool SameOwner() => pairedLan || owner == (Engine.AccountService.IsLoggedIn,
            Engine.AccountService.CurrentUserId, Engine.SettingsService.Settings.SignalingServerUrl);
        bool recovering = false;
        using var recovery = new SessionRecovery();
        using var continuity = new RemoteSessionWindow.Continuity(recovery) { OpenTerminal = openTerminal };
        while (!cancellation.IsCancellationRequested && SameOwner())
        {
            var stage = recovering
                ? LocalizationService.GetString(pairedLan ? "Conn_WaitForPairedLan" : "Conn_ReconnectingNetwork")
                : initialStage;
            if (!await RunConnectionWindowAsync(targetName, connect, heading, stage, cancellation,
                    recovering, pairedLan, SameOwner, continuity, closeOnFailure)) return;
            recovering = true;
        }
    }

    private async Task<bool> RunConnectionWindowAsync(string targetName,
        Func<ClientConnectUiSink, CancellationToken, Task<(bool Success, string Message)>> connect,
        string? heading, string? initialStage, CancellationToken cancellation, bool recovering,
        bool pairedLan, Func<bool> sameOwner, RemoteSessionWindow.Continuity continuity, bool closeOnFailure)
    {
        using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
        var token = lifetime.Token;
        if (token.IsCancellationRequested) return false;

        var recovery = continuity.Recovery;
        var window = new RemoteSessionWindow(targetName, heading, initialStage) { Continuation = continuity };
        lock (_remoteWindowsLock) _connectionWindows.Add(window);

        void CancelPendingConnection(object sender, WindowEventArgs args)
        {
            if (!window.HasAttachedSession && !token.IsCancellationRequested) lifetime.Cancel();
        }

        window.Closed += CancelPendingConnection;
        window.Closed += (_, _) =>
        {
            lock (_remoteWindowsLock)
            {
                if (!_connectionWindows.Remove(window)) return;
            }
            TryExecutePendingRestartIfIdle();
            TryShowUpdateAnnouncement();
        };

        using var cancelRegistration = token.Register(() => window.DispatcherQueue.TryEnqueue(() =>
        {
            if (!window.IsClosed && !window.HasAttachedSession) window.Close();
        }));

        bool shown = false;
        try
        {
            window.Activate();
            shown = true;
            int attempt = 0;
            int cooldownMs = 0;
            bool CanLeaveOfflineWait() => !sameOwner() ||
                (Engine.Signaling.State == SignalingConnectionState.Connected && Engine.Signaling.IsTransportRegistered);
            while (true)
            {
                if (recovering)
                {
                    recovery.Begin();
                    window.ReportConnectionStage(LocalizationService.GetString(
                        pairedLan ? "Conn_WaitForPairedLan" : "Conn_ReconnectingNetwork"), null);
                    if (!await recovery.WaitAsync(attempt++, cooldownMs, pairedLan, token,
                            !pairedLan && continuity.Hint != null ? CanLeaveOfflineWait : null))
                    {
                        window.ShowConnectionFailure(LocalizationService.GetString("Conn_Timeout"));
                        return false;
                    }
                    if (!sameOwner() || token.IsCancellationRequested || window.IsClosed)
                    {
                        if (!window.IsClosed) TryCloseRemoteWindow(window);
                        return false;
                    }
                }

                var sink = new ClientConnectUiSink
                {
                    Recovering = recovering,
                    Recovery = recovery,
                    NetworkRevision = recovery.Revision,
                    Stage = window.ReportConnectionStage,
                    LaunchSessionAsync = args => LaunchRemoteSessionWindowAsync(args, window, token)
                };
                var (success, message) = await connect(sink, token);
                if (token.IsCancellationRequested) return false;
                if (window.IsClosed) return window.ReconnectAfterNetworkLoss;
                if (!success && !window.HasAttachedSession && sink.RetryDelayMs is int delayMs &&
                    delayMs < 180000)
                {
                    recovering = true;
                    cooldownMs = delayMs;
                    continue;
                }
                if (success && window.HasAttachedSession) window.Close();
                else window.ShowConnectionFailure(string.IsNullOrWhiteSpace(message)
                    ? LocalizationService.GetString("Conn_SessionEnded")
                    : message);
                return false;
            }
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested)
        {
        }
        catch (Exception ex)
        {
            if (!shown)
            {
                TryCloseRemoteWindow(window);
                throw;
            }

            Engine.Logging.Error($"Remote connection window failed: {ex}");
            if (!token.IsCancellationRequested)
                window.ShowConnectionFailure(LocalizationService.GetString("Session_PipelineInitFailed"));
        }
        finally
        {
            window.Closed -= CancelPendingConnection;
            if (closeOnFailure && !token.IsCancellationRequested && !window.IsClosed && !window.HasAttachedSession)
            {
                await Task.Delay(TimeSpan.FromSeconds(2));
                if (!window.IsClosed && !window.HasAttachedSession) TryCloseRemoteWindow(window);
            }
            if (token.IsCancellationRequested && !window.IsClosed && !window.HasAttachedSession)
                TryCloseRemoteWindow(window);
        }
        return false;
    }

    private Task LaunchRemoteSessionWindowAsync(RemoteSessionLaunchArgs launchArgs) =>
        LaunchRemoteSessionWindowAsync(launchArgs, null, CancellationToken.None);

    private Task LaunchRemoteSessionWindowAsync(RemoteSessionLaunchArgs launchArgs,
        RemoteSessionWindow? connectingWindow, CancellationToken cancellation)
    {
        var completion = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var queue = connectingWindow?.DispatcherQueue ?? MainWindowInstance?.DispatcherQueue;
        if (queue == null || !queue.TryEnqueue(() =>
        {
            RemoteSessionWindow? window = connectingWindow;
            try
            {
                if (cancellation.IsCancellationRequested || window?.IsClosed == true)
                {
                    completion.TrySetCanceled();
                    return;
                }
                if (!Engine.Coordinator.CanLaunchClientSession(launchArgs.SessionId))
                {
                    completion.TrySetResult();
                    return;
                }

                RemoteSessionWindow? replaced;
                lock (_remoteWindowsLock) _remoteWindows.Remove(launchArgs.SessionId, out replaced);
                if (replaced != null) TryCloseRemoteWindow(replaced);

                if (window == null)
                    window = new RemoteSessionWindow(launchArgs);
                else
                    window.AttachSession(launchArgs);
                if (window.IsClosed)
                {
                    completion.TrySetResult();
                    return;
                }

                var attachedWindow = window;
                lock (_remoteWindowsLock)
                {
                    _connectionWindows.Remove(attachedWindow);
                    _remoteWindows[launchArgs.SessionId] = attachedWindow;
                }
                attachedWindow.Closed += (_, _) =>
                {
                    lock (_remoteWindowsLock)
                    {
                        if (_remoteWindows.TryGetValue(launchArgs.SessionId, out var current) &&
                            ReferenceEquals(current, attachedWindow))
                            _remoteWindows.Remove(launchArgs.SessionId);
                    }

                    if (!launchArgs.IsLan) MainWindowInstance?.RefreshControlStatus();
                    completion.TrySetResult();
                    TryExecutePendingRestartIfIdle();
                    TryShowUpdateAnnouncement();
                };

                if (!Engine.Coordinator.CanLaunchClientSession(launchArgs.SessionId) || cancellation.IsCancellationRequested)
                    attachedWindow.Close();
                else if (connectingWindow == null)
                    attachedWindow.Activate();
            }
            catch (Exception ex)
            {
                completion.TrySetException(ex);
                if (window is { HasAttachedSession: true, IsClosed: false }) TryCloseRemoteWindow(window);
            }
        }))
        {
            completion.TrySetException(new InvalidOperationException("Remote UI DispatcherQueue unavailable"));
        }

        return completion.Task;
    }

    private static void TryCloseRemoteWindow(RemoteSessionWindow window)
    {
        try
        {
            window.Close();
        }
        catch (Exception ex)
        {
            Engine.Logging.Warn($"Failed to close remote window: {ex.Message}");
        }
    }
}
