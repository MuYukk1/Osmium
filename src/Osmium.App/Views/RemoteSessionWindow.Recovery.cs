using Osmium.Core.Interop;
using Osmium.Core.Network;
using Osmium.App.Services;

namespace Osmium.App.Views;

public sealed partial class RemoteSessionWindow
{
    internal sealed class Continuity(SessionRecovery recovery) : IDisposable
    {
        public SessionRecovery Recovery { get; } = recovery;
        public int StartFailures;
        public InterruptedSession? Hint;
        public void Dispose() => Hint?.Dispose();
        public bool? Fullscreen;
        public bool Immersive;
        public PortMappingRule[] Mappings = [];
        public bool OpenTerminal;
        public uint TerminalId;
    }

    internal Continuity? Continuation { get; init; }
    private long _mediaStartedAt;
    private long _healthySince;
    private int? _networkRevision;
    private bool _healthAvailable = true;

    private bool CheckStreamHealth()
    {
        if (_clientHandle == IntPtr.Zero || Continuation == null || _mediaStartedAt == 0) return false;
        var now = Environment.TickCount64;
        bool visible = !IsWindowMinimizedOrHidden();
        if (!_firstVideoFrameSeen && visible && now - _mediaStartedAt >= 15000)
        {
            if (!RecoverInterruptedStream())
                HandleRemoteSessionEnded(LocalizationService.GetString("Session_PipelineInitFailed"));
            return true;
        }

        int revision = Continuation.Recovery.Revision;
        if (_networkRevision.HasValue && _networkRevision != revision &&
            IsUsingVideoRelay && !_relaySwitchPending && !_videoRoutePinned && !_launchArgs.RelayOnly &&
            !Continuation.Recovery.RelayPinned)
        {
            var settings = App.Engine.SettingsService.Settings;
            if (!settings.AdvancedSettingsUnlocked || settings.AdvRelayAutoUpgradeP2p)
                _launchArgs.ArmDirectUpgrade?.Invoke();
        }
        _networkRevision = revision;

        int actions = 0;
        if (_healthAvailable)
        {
            try
            {
                actions = NativeMethods.Osmium_ClientPollRecovery(_clientHandle, visible ? 1 : 0);
            }
            catch (EntryPointNotFoundException) { _healthAvailable = false; }
        }

        if ((actions & 24) != 0 && !_relaySwitchPending && RecoverInterruptedStream()) return true;
        if (!_sessionMutuallyEstablished || !_firstVideoFrameSeen || _linkInterrupted || actions != 0)
            _healthySince = 0;
        else if (_healthySince == 0)
            _healthySince = now;
        else if (Continuation.Recovery.Active && now - _healthySince >= 10000)
            Continuation.Recovery.Stable();
        return false;
    }

    private void RestoreContinuation()
    {
        if (!_firstVideoFrameSeen || !_sessionMutuallyEstablished || Continuation is not { } state) return;
        state.Hint ??= new InterruptedSession(_launchArgs.TargetDeviceId, IsViewOnly);
        state.StartFailures = 0;
        if (state.OpenTerminal && ShellMapping != null)
        {
            state.OpenTerminal = false;
            uint resume = state.TerminalId;
            state.TerminalId = 0;
            OpenTerminalManager(resume);
        }
        if (state.Fullscreen is not bool fullscreen) return;
        state.Fullscreen = null;
        if (state.Immersive && !_isImmersiveFullscreen) ToggleImmersiveFullscreen();
        else if (!state.Immersive) SetFullscreenState(fullscreen);
        var rules = state.Mappings;
        state.Mappings = [];
        if (rules.Length != 0 && PortMapping is { } client) _ = ResumeMappingsAsync(client, rules);
    }

    private async Task ResumeMappingsAsync(PortMappingClient client, PortMappingRule[] rules)
    {
        foreach (var rule in rules)
        {
            if (_isClosed || _remoteSessionEnded || !ReferenceEquals(client, PortMapping)) return;
            try
            {
                var result = await client.StartAsync(rule);
                if (result != PortMappingError.None && !_isClosed) ShowTopToast(PortMappingMessages.GetError(result));
            }
            catch (Exception ex) { App.Engine.Logging.Warn($"Mapping recovery failed ({ex.GetType().Name})"); }
        }
    }
}
