using System.Runtime.InteropServices;
using Osmium.Core.Interop;
using Osmium.Core.Services;

namespace Osmium.Core.Network;

public sealed partial class P2PCoordinator
{
    private const int HostStopTimeoutMs = 5000;

    private sealed class HostStop(string? sessionId)
    {
        public string? SessionId { get; } = sessionId;
        public long StartedAt { get; } = Environment.TickCount64;
        public TaskCompletionSource Released { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
    }

    private sealed record HostCallbacks(OsmiumHostStatsDelegate Stats, OsmiumHostEndedDelegate Ended,
        OsmiumAuxDataDelegate AuxData, OsmiumHostDriverConfirmDelegate? ConfirmDriver = null,
        OsmiumHostVideoFrameDelegate? VideoFrame = null)
    {
        public OsmiumHostCallbacks ToNative() => new()
        {
            OnStatsUpdated = Marshal.GetFunctionPointerForDelegate(Stats),
            OnEnded = Marshal.GetFunctionPointerForDelegate(Ended),
            OnAuxData = Marshal.GetFunctionPointerForDelegate(AuxData),
            OnConfirmDriverAction = ConfirmDriver == null ? IntPtr.Zero : Marshal.GetFunctionPointerForDelegate(ConfirmDriver),
            OnVideoFrame = VideoFrame == null ? IntPtr.Zero : Marshal.GetFunctionPointerForDelegate(VideoFrame)
        };
    }

    private sealed record HostResources(IntPtr Handle, IntPtr Transport, HostCallbacks? Callbacks)
    {
        public uint? DisplaySlot { get; init; }
        public WindowsClipboardSync? Clipboard { get; init; }
        public AuxTransferChannel? Aux { get; init; }
        public DirectRelayRecovery? Recovery { get; init; }
        public CloudRelayTransport? Relay { get; init; }
        public WebRtcPeerTransport? WebRtc { get; init; }
        public IntPtr AudioTransport { get; init; }
        public CloudRelayTransport? AudioRelay { get; init; }
        public CancellationTokenSource? AudioCts { get; init; }
        public Task? AudioTask { get; init; }
    }

    private void LogHostBusy(string incomingSessionId)
    {
        var reason = _stoppingHost is { } stop
            ? $"session {stop.SessionId} stopping for {Environment.TickCount64 - stop.StartedAt}ms"
            : $"active session {_activeHostSessionId}";
        _log.Warn($"Rejected host connection {incomingSessionId} (HOST_BUSY): {reason}");
    }

    private void CancelHostWatchdog(CancellationTokenSource? watchdog)
    {
        if (watchdog == null) return;
        try { watchdog.Cancel(); }
        catch (Exception ex) { _log.Warn($"Host watchdog cancellation failed: {ex.Message}"); }
        finally { watchdog.Dispose(); }
    }

    private async Task WaitForHostStopAsync(CancellationToken cancellation)
    {
        if (_stoppingHost is not { } stop) return;
        try
        {
            await stop.Released.Task.WaitAsync(TimeSpan.FromMilliseconds(HostStopTimeoutMs + 1000), cancellation)
                .ConfigureAwait(false);
        }
        catch (TimeoutException)
        {
            _log.Warn($"Host session {stop.SessionId} still stopping after {Environment.TickCount64 - stop.StartedAt}ms");
        }
    }

    private bool TryReleaseHostResources(string? sessionId, HostResources resources, bool abandonNative = false)
    {
        void ReleaseAudio()
        {
            try
            {
                resources.AudioRelay?.Dispose();
                resources.AudioCts?.Dispose();
                if (resources.AudioTransport != IntPtr.Zero)
                    NativeMethods.Osmium_DestroyTransport(resources.AudioTransport);
            }
            catch (Exception ex)
            {
                _log.Error($"Host session {sessionId} audio release failed: {ex}");
            }
        }

        void Release()
        {
            try
            {
                try { resources.AudioCts?.Cancel(); }
                catch (Exception ex) { _log.Warn($"Host audio cancellation failed: {ex.Message}"); }

                try
                {
                    resources.Clipboard?.Stop();
                    resources.Aux?.Dispose();
                }
                catch (Exception ex)
                {
                    _log.Warn($"Host session {sessionId} channel cleanup failed: {ex.Message}");
                }

                if (resources.Handle != IntPtr.Zero)
                {
                    _hostNativeHandleLock.EnterWriteLock();
                    _hostNativeHandleLock.ExitWriteLock();
                    if (abandonNative)
                    {
                        try { NativeMethods.Osmium_StopStalledHostSession(resources.Handle); }
                        catch (EntryPointNotFoundException) { NativeMethods.Osmium_StopHostSession(resources.Handle); }
                    }
                    else NativeMethods.Osmium_StopHostSession(resources.Handle);
                }

                resources.Recovery?.Dispose();
                resources.Relay?.Dispose();
                resources.WebRtc?.Dispose();
                if (resources.AudioTask is { IsCompleted: false } audioTask)
                    _ = audioTask.ContinueWith(_ => ReleaseAudio(), TaskScheduler.Default);
                else
                    ReleaseAudio();

                if (resources.Transport != IntPtr.Zero)
                    NativeMethods.Osmium_DestroyTransport(resources.Transport);
            }
            catch (Exception ex)
            {
                _log.Error($"Host session {sessionId} resource release failed: {ex}");
            }
            finally
            {
                GC.KeepAlive(resources.Callbacks);
                RestoreHostDisplayBehavior(resources.DisplaySlot);
            }
        }

        if (resources.Handle == IntPtr.Zero && resources.DisplaySlot == null)
        {
            Release();
            return true;
        }

        return TryFinishHostCleanup(sessionId, Release, abandonNative);
    }

    private bool TryFinishHostCleanup(string? sessionId, Action release, bool abandonNative = false)
    {
        var cleanup = Task.Factory.StartNew(release, CancellationToken.None,
            TaskCreationOptions.LongRunning, TaskScheduler.Default);
        if (!abandonNative && cleanup.Wait(HostStopTimeoutMs)) return true;
        if (abandonNative)
            _log.Warn($"Host session {sessionId} stalled, releasing native resources in the background");
        else
            _log.Warn($"Host session {sessionId} cleanup exceeded {HostStopTimeoutMs}ms, continuing in the background");
        return false;
    }
}
