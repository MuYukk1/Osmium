using Osmium.Core.Interop;
using Osmium.Core.Models;
using Osmium.Core.Services;

namespace Osmium.Core.Network;

public sealed partial class P2PCoordinator
{
    private sealed record DisplayLease(HostDisplayBehavior Mode, int Width, int Height, int Fps,
        OsmiumVirtualDisplayInfo Info);

    private sealed class HostGrace(string peer, string? account, DisplayLease? display,
        WindowsEnergySaverSession? power, bool lockScreen, bool signOut)
    {
        public readonly string Peer = peer;
        public readonly string? Account = account;
        public DisplayLease? Display = display;
        public readonly WindowsEnergySaverSession? Power = power;
        public readonly bool LockScreen = lockScreen;
        public readonly bool SignOut = signOut;
        public readonly long Deadline = Environment.TickCount64 + 15000;
    }

    private readonly object _graceLock = new();
    private HostGrace? _hostGrace;
    private DisplayLease? _displayLease;

    private static bool NetworkInterruption(string? reason) => reason is
        "NETWORK_PATH_LOST" or LanPathLost or SignalingClient.PeerOfflineReason or
        "Client connection timed out" or "Transport closed";

    public static bool CanResumeClientSession(string? reason) =>
        NetworkInterruption(reason) || reason == "HOST_VIDEO_STALLED";

    private long HoldHostEnvironment(string peer, string? account, uint? slot,
        WindowsEnergySaverSession? power, bool lockScreen, bool signOut)
    {
        var lease = _displayLease?.Info.SlotId == slot ? _displayLease : null;
        var grace = new HostGrace(peer, account, lease, power, lockScreen, signOut);
        lock (_graceLock)
        {
            EndHostGraceLocked();
            _hostGrace = grace;
        }
        _ = ExpireHostGraceAsync(grace);
        return grace.Deadline;
    }

    private async Task ExpireHostGraceAsync(HostGrace grace)
    {
        await Task.Delay(TimeSpan.FromSeconds(15)).ConfigureAwait(false);
        lock (_graceLock)
            if (ReferenceEquals(_hostGrace, grace)) EndHostGraceLocked();
    }

    private void EndHostGrace(string? peer = null)
    {
        lock (_graceLock)
            if (peer == null || peer == _hostGrace?.Peer) EndHostGraceLocked();
    }

    private void EndHostGraceLocked()
    {
        if (_hostGrace is not { } grace) return;
        _hostGrace = null;
        FinishDesktopSession(grace.SignOut && Volatile.Read(ref _activeHostHandle) == IntPtr.Zero, grace.LockScreen);
        grace.Power?.Dispose();
        RestoreHostDisplayBehavior(grace.Display?.Info.SlotId);
    }

    private void PrepareHostEnvironment(string peer, string? account)
    {
        lock (_graceLock)
        {
            if (_hostGrace is not { } grace) return;
            if (grace.Peer != peer || grace.Account != account || Environment.TickCount64 >= grace.Deadline)
            {
                EndHostGraceLocked();
                return;
            }
            if (grace.Display is { } display && display.Mode != _settings.Settings.HostDisplayBehavior)
            {
                grace.Display = null;
                RestoreHostDisplayBehavior(display.Info.SlotId);
            }
        }
    }

    private WindowsEnergySaverSession? ResumeHostEnvironment(HostSessionActiveInfo info)
    {
        lock (_graceLock)
        {
            if (_hostGrace is not { } grace) return null;
            if (grace.Peer != info.PeerDeviceId || grace.Account != info.ControllerUserId ||
                Environment.TickCount64 >= grace.Deadline)
            {
                EndHostGraceLocked();
                return null;
            }
            _hostGrace = null;
            RestoreHostDisplayBehavior(grace.Display?.Info.SlotId);
            return grace.Power;
        }
    }

    private bool ReuseHostDisplay(string peer, HostDisplayBehavior behavior, OsmiumClientConfig profile,
        out OsmiumVirtualDisplayInfo info)
    {
        info = default;
        lock (_graceLock)
        {
            if (_hostGrace is not { Display: { } lease } grace || grace.Peer != peer) return false;
            grace.Display = null;
            if (lease.Mode == behavior && lease.Width == profile.TargetWidth && lease.Height == profile.TargetHeight &&
                lease.Fps == profile.Fps && Environment.TickCount64 < grace.Deadline)
            {
                info = lease.Info;
                _displayLease = lease;
                return true;
            }
            RestoreHostDisplayBehavior(lease.Info.SlotId);
            return false;
        }
    }
}
