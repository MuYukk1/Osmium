using Osmium.Core.Interop;
using Osmium.Core.Models;
using Osmium.Core.Network;

namespace Osmium.Core.Services;

public sealed class RemotePowerActionOutcome
{
    public bool Ok
    {
        get;
        init;
    }

    public int Code
    {
        get;
        init;
    }

    public string Action
    {
        get;
        init;
    } = string.Empty;

    public bool AlreadyOnline
    {
        get;
        init;
    }

    public int DelaySeconds
    {
        get;
        init;
    }

    public int RelayedCount
    {
        get;
        init;
    }

    public int SameSubnetRelayedCount
    {
        get;
        init;
    }

    public int LocalPacketsSent
    {
        get;
        init;
    }

    public string ErrorMessage
    {
        get;
        init;
    } = string.Empty;
}

public sealed class EngineService : IDisposable
{
    private readonly OsmiumLogDelegate _nativeLogDelegate;
    private readonly Timer _ltokenRefreshTimer;
    private WindowsSleepPrevention? _sleepPrevention;
    private int _rotatingWsAuth;
    private long _lastWsAuthRotateTickMs;
    private bool _initialized;
    private readonly object _onlineLock = new();
    private EventWaitHandle? _onlineMarker;

    private void UpdateOnlineMarker(SignalingConnectionState state, string _)
    {
        lock (_onlineLock)
        {
            _onlineMarker?.Dispose();
            _onlineMarker = null;
            if (_disposed != 0 || state != SignalingConnectionState.Connected) return;
            try
            {
                _onlineMarker = new EventWaitHandle(true, EventResetMode.ManualReset,
                    ServiceAutoStartHelper.OnlineMarkerName(SettingsService.Identity));
            }
            catch (Exception ex)
            {
                Logging.Warn($"Online status unavailable ({ex.GetType().Name})");
            }
        }
    }
    private int _disposed;

    public SettingsService SettingsService
    {
        get;
    }

    public LoggingService Logging
    {
        get;
    }

    public SignalingClient Signaling
    {
        get;
    }

    public AccountService AccountService
    {
        get;
    }

    public P2PCoordinator Coordinator
    {
        get;
    }

    public DeviceWallpaperStore DeviceWallpapers
    {
        get;
    }

    public RemotePowerService RemotePower
    {
        get;
    }

    public QuickLaunchHostService QuickLaunch
    {
        get;
    }

    public OsmiumCapabilities Capabilities
    {
        get;
        private set;
    }

    public IReadOnlyList<OsmiumDisplayInfo> Displays
    {
        get;
        private set;
    } = [];

    public IReadOnlyList<OsmiumGpuInfo> Gpus
    {
        get;
        private set;
    } = [];

    public EngineService(string? overrideDataDirectory = null, bool isServiceHostMode = false)
    {
        SettingsService = new SettingsService(overrideDataDirectory, isServiceHostMode);
        Logging = new LoggingService(SettingsService.DataDirectory);
        LocalProxyPolicy.Bypass = SettingsService.Settings.BypassLocalProxy;
        Signaling = new SignalingClient(Logging);
        AccountService = new AccountService(SettingsService, Logging);
        Coordinator = new P2PCoordinator(SettingsService, Signaling, AccountService, Logging);
        Signaling.CanHostStandaloneFiles = Coordinator.CanHostStandaloneFiles;
        LanRemote = new LanRemoteService(SettingsService, Coordinator, Logging);
        EasyTier = new EasyTierService(SettingsService, Logging, LanRemote);
        DeviceWallpapers = new DeviceWallpaperStore(SettingsService.DataDirectory, Logging);
        RemotePower = new RemotePowerService(SettingsService, AccountService, Coordinator, Logging);
        QuickLaunch = new QuickLaunchHostService(SettingsService, AccountService, Signaling, Coordinator, Logging);

        AccountService.DeviceRemoved += deviceId => DeviceWallpapers.RemoveWallpaper(deviceId);
        AccountService.LoginSessionApplied += Signaling.ResetAccountAuth;

        Signaling.GetLoginGeneration = AccountService.GetLoginGeneration;
        Signaling.AccountDevicesSyncReceived += AccountService.UpdateSameAccountDevices;
        Signaling.AccountRevokedReceived += AccountService.HandleRemoteRevoked;

        Signaling.DeviceIdReassigned += (newDeviceId, newDeviceSecret) =>
            SettingsService.AdoptAssignedDeviceId(newDeviceId, newDeviceSecret);

        SettingsService.DeviceIdChanged += newDeviceId =>
            Signaling.UpdateDeviceIdentity(
                newDeviceId,
                SettingsService.Identity.DeviceSecret,
                AccountService.CurrentLtoken);

        Signaling.PowerCommandReceived += RemotePower.HandlePowerCommand;
        Signaling.PowerWolRelayReceived += RemotePower.HandleWolRelay;
        Signaling.NetworkAddressUpdated += () => _ = SyncSignalingStatusAsync();

        AccountService.SessionChanged += () =>
        {
            _ = Signaling.UpdateAuthTokenAsync(AccountService.CurrentLtoken);
            _ = SyncSignalingStatusAsync();
        };

        Signaling.AccountAuthStatusChanged += authed =>
        {
            if (!authed && AccountService.IsLoggedIn)
            {
                if (Signaling.IsDeviceIdRejectedForAuth(AccountService.BoundDeviceId))
                {
                    Logging.Warn(
                        $"Skipping automatic signaling auth refresh: account session device ID {AccountService.BoundDeviceId} was rejected by signaling server");
                    return;
                }

                long nowTick = Environment.TickCount64;
                long lastTick = Volatile.Read(ref _lastWsAuthRotateTickMs);
                if (lastTick == 0 || nowTick - lastTick >= 15_000)
                {
                    _ = EnsureFreshLtokenForSignalingAsync();
                }
            }
            else if (authed && AccountService.IsLoggedIn)
            {
                _ = AccountService.RefreshDevicesAsync();
            }
        };

        _ltokenRefreshTimer = new Timer(_ =>
        {
            if (Volatile.Read(ref _disposed) != 0) return;
            if (!AccountService.IsLoggedIn) return;
            if (Signaling.IsDeviceIdRejectedForAuth(AccountService.BoundDeviceId)) return;
            if (AccountService.IsLtokenExpiringSoon ||
                (Signaling.State == SignalingConnectionState.Connected && !Signaling.IsAccountAuthenticated))
            {
                _ = EnsureFreshLtokenForSignalingAsync();
            }
        }, null, TimeSpan.FromMinutes(6), TimeSpan.FromMinutes(6));

        _nativeLogDelegate = message => Logging.RawNative(message);
    }

    public LanRemoteService LanRemote { get; }
    public EasyTierService EasyTier { get; }

    public bool Initialize() => Initialize("Osmium");

    public bool Initialize(string sleepPreventionReason)
    {
        if (_initialized) return true;

        try
        {
            WindowsEnergySaverSession.RestorePending(SettingsService.DataDirectory, Logging);
            string dbPath = Path.Combine(AppContext.BaseDirectory, "gamecontrollerdb.txt");
            if (!File.Exists(dbPath)) dbPath = string.Empty;

            if (NativeMethods.Osmium_Init(dbPath, _nativeLogDelegate) == 0)
            {
                Logging.Error("Failed to initialize OsmiumEngine.dll");
                return false;
            }

            _initialized = true;
            try
            {
                NativeMethods.Osmium_SetDataDirectory(SettingsService.DataDirectory);
            }
            catch (EntryPointNotFoundException) { }
            _sleepPrevention = new WindowsSleepPrevention(sleepPreventionReason, Logging);
            SettingsService.KeepAwakeSaved += ApplyKeepAwakeSetting;
            ApplyKeepAwakeSetting(SettingsService.Settings.KeepAwake);
            ApplyAdvancedTuning();
            ApplyNetworkPreferences();
            RefreshDisplays();
            RefreshGpus();
            _ = Task.Run(ProbeCapabilitiesSafe);

            Signaling.StateChanged += UpdateOnlineMarker;
            ConnectSignaling();

            return true;
        }
        catch (Exception ex)
        {
            Logging.Error($"Native engine initialization failed: {ex.GetType().Name}: {ex.Message}");
            return false;
        }
    }

    private void ApplyKeepAwakeSetting(bool enabled) => _sleepPrevention?.SetEnabled(enabled);

    public void ApplyAdvancedTuning()
    {
        var s = SettingsService.Settings;
        bool active = s.AdvancedSettingsUnlocked;

        CloudRelayTransport.ConfigureAdvancedTuning(
            active ? s.AdvRelayMaxVideoQueueKb : 512,
            active ? s.AdvRelaySendWindowMaxKb : 1024,
            active ? s.AdvRelaySilenceTimeoutMs : 4000);

        if (!_initialized) return;

        var native = new OsmiumAdvancedTuning
        {
            KcpIntervalMs = active ? Math.Clamp(s.AdvKcpIntervalMs, 5, 40) : 10,
            KcpMinRtoMs = active ? Math.Clamp(s.AdvKcpMinRtoMs, 10, 100) : 20,
            KcpWndSize = active ? Math.Clamp(s.AdvKcpWndSize, 32, 512) : 128,
            SwapChainBufferCount = active ? Math.Clamp(s.AdvSwapChainBufferCount, 2, 3) : 2,
            PresentSyncMode = active ? Math.Clamp(s.AdvPresentSyncMode, 0, 2) : 0,
            SwDecodeThreads = active ? Math.Clamp(s.AdvSwDecodeThreads, 0, 16) : 4,
            HostGpuZeroCopyEncode = active ? (s.AdvHostGpuZeroCopyEncode ? 1 : 0) : 1,
            HostFecMode = active ? Math.Clamp(s.AdvHostFecMode, 0, 1) : 0,
            HostCaptureMode = active ? Math.Clamp(s.AdvHostCaptureMode, 0, 1) : 0
        };

        try
        {
            NativeMethods.Osmium_SetAdvancedTuning(in native);
        }
        catch (Exception ex)
        {
            Logging.Warn($"Failed to apply native advanced tuning: {ex.Message}");
        }
    }

    public void ApplyNetworkPreferences()
    {
        var s = SettingsService.Settings;
        int packetSize = s.PacketSize <= 0 ? 0 : Math.Clamp(s.PacketSize, 512, 1380);
        int policy = (int)s.NetworkAdapterPolicy;
        string? adapterId = string.IsNullOrWhiteSpace(s.PreferredNetworkAdapterId)
            ? null
            : s.PreferredNetworkAdapterId.Trim();
        LanNetwork.ConfigureAdapterPreference(s.NetworkAdapterPolicy, adapterId);
        if (!_initialized) return;
        try
        {
            NativeMethods.Osmium_SetNetworkPreferences(packetSize, policy, adapterId);
        }
        catch (EntryPointNotFoundException) { }
        catch (Exception ex)
        {
            Logging.Warn($"Failed to apply native network preferences: {ex.Message}");
        }
    }

    public void RefreshDisplays()
    {
        if (!_initialized) return;

        try
        {
            var displays = new OsmiumDisplayInfo[16];
            int count = NativeMethods.Osmium_EnumDisplays(displays, displays.Length);
            Displays = displays.Take(count).ToArray();
        }
        catch (Exception ex)
        {
            Logging.Warn($"Failed to enumerate displays: {ex.Message}");
        }
    }

    public void RefreshGpus()
    {
        if (!_initialized) return;

        try
        {
            var gpus = new OsmiumGpuInfo[16];
            int count = NativeMethods.Osmium_EnumGpus(gpus, gpus.Length);
            Gpus = count > 0 ? gpus.Take(count).ToArray() : [];
        }
        catch (Exception ex)
        {
            Logging.Warn($"Failed to enumerate GPUs: {ex.Message}");
        }
    }

    private void ProbeCapabilitiesSafe()
    {
        if (!_initialized) return;

        try
        {
            if (NativeMethods.Osmium_ProbeCapabilities(out var caps) != 0)
            {
                Capabilities = caps;
                Logging.Info(
                    $"Capabilities: HWDecode={caps.HasHardwareDecoder != 0} ({caps.PreferredDecoderName}), HWEncode={caps.HasHardwareEncoder != 0} ({caps.PreferredEncoderName})");
            }
        }
        catch (Exception ex)
        {
            Logging.Warn($"Hardware capability probe failed: {ex.Message}");
        }
    }

    public void RefreshHardwareInfo()
    {
        if (!_initialized) return;

        RefreshDisplays();
        RefreshGpus();
        ProbeCapabilitiesSafe();
    }

    public LocalPowerProfile GetLocalPowerProfile()
    {
        bool allowRemotePower = SettingsService.Settings.HostAllowRemotePower &&
                                (!AccountService.IsLoggedIn || AccountService.IsProfileComplete);
        return WakeOnLanService.CollectLocalPowerProfile(allowRemotePower);
    }

    public void ConnectSignaling()
    {
        var id = SettingsService.Identity;
        var powerProfile = GetLocalPowerProfile();
        Signaling.Start(SettingsService.Settings.SignalingServerUrl, id.DeviceId, id.DeviceName,
            Coordinator.EffectiveAllowRemoteControl,
            AccountService.CurrentLtoken,
            powerProfile,
            SettingsService.Settings.HostAllowQuickLaunch,
            id.DeviceSecret);
    }

    public Task SyncSignalingStatusAsync()
    {
        if (!Coordinator.CanHostStandaloneFiles()) Coordinator.StopStandaloneFileHosts();
        var powerProfile = GetLocalPowerProfile();
        return Signaling.UpdateStatusAsync(
            Coordinator.EffectiveAllowRemoteControl,
            SettingsService.Identity.DeviceName,
            powerProfile,
            SettingsService.Settings.HostAllowQuickLaunch);
    }

    public async Task<RemotePowerActionOutcome> RequestRemotePowerAsync(
        AccountDeviceDto target,
        string action,
        CancellationToken ct = default)
    {
        string normAction = (action ?? string.Empty).Trim().ToLowerInvariant();
        if (!AccountService.IsLoggedIn)
        {
            return new RemotePowerActionOutcome
            {
                Ok = false,
                Code = OsmiumErrorCode.AccountAuthRequired,
                Action = normAction,
                ErrorMessage = AccountService.FormatFriendlyError(OsmiumErrorCode.AccountAuthRequired, 401)
            };
        }

        if (!AccountService.IsProfileComplete)
        {
            return new RemotePowerActionOutcome
            {
                Ok = false,
                Code = OsmiumErrorCode.AccountProfileIncomplete,
                Action = normAction,
                ErrorMessage = AccountService.FormatFriendlyError(OsmiumErrorCode.AccountProfileIncomplete, 403)
            };
        }

        var apiRes = await AccountService.SendDevicePowerCommandAsync(target.DeviceId, normAction);
        if (!apiRes.Ok || apiRes.Data == null)
        {
            return new RemotePowerActionOutcome
            {
                Ok = false,
                Code = apiRes.Code,
                Action = normAction,
                ErrorMessage = AccountService.FormatFriendlyError(apiRes.Code, apiRes.HttpStatusCode)
            };
        }

        int localPacketsSent = 0;
        if (normAction == "wake" && !apiRes.Data.AlreadyOnline)
        {
            var macs = apiRes.Data.WolMacs.Count > 0 ? apiRes.Data.WolMacs : target.WolMacs;
            var broadcasts = apiRes.Data.WolBroadcasts.Count > 0 ? apiRes.Data.WolBroadcasts : target.WolBroadcasts;
            if (macs.Count > 0)
            {
                try
                {
                    var report = await WakeOnLanService.SendMagicPacketsAsync(
                        macs,
                        broadcasts,
                        [9, 7],
                        repeatCount: 3,
                        ct: ct);
                    localPacketsSent = report.PacketsSent;
                }
                catch (Exception ex)
                {
                    Logging.Warn($"Local Wake-on-LAN broadcast failed for {target.DeviceId}: {ex.Message}");
                }
            }
        }

        return new RemotePowerActionOutcome
        {
            Ok = true,
            Code = OsmiumErrorCode.Ok,
            Action = normAction,
            AlreadyOnline = apiRes.Data.AlreadyOnline,
            DelaySeconds = apiRes.Data.DelaySeconds,
            RelayedCount = apiRes.Data.RelayedCount,
            SameSubnetRelayedCount = apiRes.Data.SameSubnetRelayedCount,
            LocalPacketsSent = localPacketsSent
        };
    }

    public IReadOnlyList<OsmiumGamepadInfo> GetConnectedGamepads()
    {
        if (!_initialized) return [];
        var list = new OsmiumGamepadInfo[16];
        int count = NativeMethods.Osmium_GetConnectedGamepads(list, list.Length);
        return list.Take(count).ToArray();
    }

    public bool PollGamepadState(int joystickIndex, out OsmiumGamepadLiveState state)
    {
        if (!_initialized)
        {
            state = default;
            return false;
        }

        return NativeMethods.Osmium_PollGamepadState(joystickIndex, out state) != 0;
    }

    private bool _legacyGamepadApi;

    public unsafe string? GetGamepadMapping(int instanceId)
    {
        if (!_initialized || _legacyGamepadApi) return null;
        try
        {
            const int size = 8192;
            byte* bytes = stackalloc byte[size];
            int count = NativeMethods.Osmium_GetGamepadMappingForId(instanceId, bytes, size);
            return count is > 0 and < size ? System.Text.Encoding.UTF8.GetString(bytes, count) : null;
        }
        catch (EntryPointNotFoundException) { _legacyGamepadApi = true; return null; }
    }

    public bool PollGamepad(OsmiumGamepadInfo info, out OsmiumGamepadLiveState raw, out OsmiumGamepadLiveState mapped)
    {
        if (_initialized && !_legacyGamepadApi)
        {
            try { return NativeMethods.Osmium_PollGamepadForId(info.InstanceId, out raw, out mapped) != 0; }
            catch (EntryPointNotFoundException) { _legacyGamepadApi = true; }
        }
        mapped = default;
        return PollGamepadState(info.JoystickIndex, out raw);
    }

    public bool AddGamepadMapping(string mapping)
    {
        if (!_initialized || string.IsNullOrWhiteSpace(mapping)) return false;
        return NativeMethods.Osmium_AddGamepadMapping(mapping) != 0;
    }

    private async Task EnsureFreshLtokenForSignalingAsync()
    {
        if (!AccountService.IsLoggedIn) return;
        if (Signaling.IsDeviceIdRejectedForAuth(AccountService.BoundDeviceId)) return;
        if (Interlocked.CompareExchange(ref _rotatingWsAuth, 1, 0) != 0) return;

        Volatile.Write(ref _lastWsAuthRotateTickMs, Environment.TickCount64);
        try
        {
            var res = await AccountService.RotateLtokenAsync();
            if (res.Ok && AccountService.HasLtoken)
            {
                await Signaling.UpdateAuthTokenAsync(AccountService.CurrentLtoken);
                _ = AccountService.RefreshDevicesAsync();
            }
        }
        catch (Exception ex)
        {
            Logging.Warn($"Signaling auth token refresh failed: {ex.Message}");
        }
        finally
        {
            Interlocked.Exchange(ref _rotatingWsAuth, 0);
        }
    }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref _disposed, 1) != 0) return;

        Signaling.StateChanged -= UpdateOnlineMarker;
        UpdateOnlineMarker(SignalingConnectionState.Disconnected, string.Empty);
        SettingsService.KeepAwakeSaved -= ApplyKeepAwakeSetting;
        _sleepPrevention?.Dispose();
        _ltokenRefreshTimer.Dispose();
        QuickLaunch.Dispose();
        EasyTier.Dispose();
        LanRemote.Dispose();
        Coordinator.Dispose();
        Signaling.Dispose();
        AccountService.Dispose();
        if (_initialized)
        {
            NativeMethods.Osmium_Shutdown();
            _initialized = false;
        }

        Logging.Dispose();
    }
}
