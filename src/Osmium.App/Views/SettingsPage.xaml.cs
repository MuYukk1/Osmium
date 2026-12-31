using System.Net.NetworkInformation;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Navigation;
using Osmium.App.Helpers;
using Osmium.App.Services;
using Osmium.Core.Interop;
using Osmium.Core.Models;
using Osmium.Core.Network;

namespace Osmium.App.Views;

public sealed partial class SettingsPage : Page
{
    private const int TabCount = 10;
    private const int CaptureSecurityTabIndex = 1;
    private const int RemotePowerTabIndex = 2;
    private const int VideoTabIndex = 3;
    private const int NetworkTabIndex = 5;
    private const int DevicesTabIndex = 6;
    private const int SponsorTabIndex = 8;
    private const long ProbeCacheTtlMs = 15_000;
    private const long HeavyProbeCacheTtlMs = 30_000;

    private sealed class AsyncProbeSlot
    {
        private readonly long _ttlMs;
        private readonly Func<bool> _isPaused;
        private int _inFlight;
        private int _rerunPending;
        private int _generation;
        private long _lastSuccessMs;

        public AsyncProbeSlot(long ttlMs, Func<bool> isPaused)
        {
            _ttlMs = ttlMs;
            _isPaused = isPaused;
        }

        public bool IsFresh
        {
            get
            {
                long tick = Volatile.Read(ref _lastSuccessMs);
                return tick > 0 && Environment.TickCount64 - tick < _ttlMs;
            }
        }

        public void Invalidate()
        {
            Interlocked.Increment(ref _generation);
            Interlocked.Exchange(ref _lastSuccessMs, 0);
        }

        public void Request(bool force, Func<bool> probeAndApply, Action scheduleRerun)
        {
            if (_isPaused())
            {
                if (force) Invalidate();
                return;
            }

            if (!force && IsFresh) return;

            if (force) Invalidate();
            Interlocked.Exchange(ref _rerunPending, 1);
            if (Interlocked.CompareExchange(ref _inFlight, 1, 0) != 0) return;

            _ = Task.Run(() =>
            {
                try
                {
                    while (Interlocked.Exchange(ref _rerunPending, 0) != 0)
                    {
                        if (_isPaused())
                        {
                            Invalidate();
                            break;
                        }

                        int gen = Volatile.Read(ref _generation);
                        bool ok = false;
                        try
                        {
                            ok = probeAndApply();
                        }
                        catch
                        {
                        }

                        if (ok && Volatile.Read(ref _generation) == gen)
                        {
                            Interlocked.Exchange(ref _lastSuccessMs, Environment.TickCount64);
                        }
                    }
                }
                finally
                {
                    Interlocked.Exchange(ref _inFlight, 0);
                    if (Volatile.Read(ref _rerunPending) != 0)
                    {
                        if (_isPaused())
                        {
                            Invalidate();
                        }
                        else
                        {
                            scheduleRerun();
                        }
                    }
                }
            });
        }
    }

    internal static bool CanEditHostVideo => !App.Engine.Coordinator.IsHostSettingsLocked ||
        (App.Engine.SettingsService.Settings.AllowCaptureSettingsWhileControlled &&
         !App.Engine.SettingsService.Settings.HostLockWindowDuringRemote);

    private static bool IsHostLockedTab(int index) => index switch
    {
        CaptureSecurityTabIndex => !CanEditHostVideo,
        RemotePowerTabIndex => App.Engine.Coordinator.IsHostSettingsLocked,
        _ => false
    };

    private bool _loading = true;
    private bool _suppressNavSelection = false;
    private int _currentTabIndex = 0;
    private Storyboard? _tabTransitionStoryboard;
    private string? _headerLocalizedLanguage;
    private readonly bool[] _tabLoaded = new bool[TabCount];
    private readonly string?[] _tabLocalizedLanguage = new string?[TabCount];
    private readonly bool[] _tabValuesDirty = new bool[TabCount];
    private CancellationTokenSource? _postEntryCts;
    private CancellationTokenSource? _idleTabPreloadCts;
    private bool _sponsorQrLoaded;
    private IReadOnlyDictionary<string, string> _friendlyDisplays = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
    private readonly AsyncProbeSlot _displaysProbe;
    private readonly AsyncProbeSlot _gpusProbe;
    private readonly AsyncProbeSlot _networkAdaptersProbe;
    private readonly AsyncProbeSlot _systemServiceProbe;
    private readonly AsyncProbeSlot _driverStatusProbe;
    private readonly AsyncProbeSlot _hidMaestroProbe;
    private readonly AsyncProbeSlot _remotePowerProbe;
    private int _gpuProbeDeferredForSession;
    private volatile bool _isPageActive;
    private volatile bool _presentationPaused;
    private DisplayAreaWatcher? _displayWatcher;
    private bool _displayWatcherEnumerated;
    private CancellationTokenSource? _displayChangeDebounceCts;
    private CancellationTokenSource? _networkChangeDebounceCts;
    private readonly Dictionary<ComboBox, Action> _deferredComboRetries = [];

    private bool IsProbePaused() => _presentationPaused || !_isPageActive;

    public SettingsPage()
    {
        InitializeComponent();
        _tabLoaded[0] = true;
        _displaysProbe = new AsyncProbeSlot(ProbeCacheTtlMs, IsProbePaused);
        _gpusProbe = new AsyncProbeSlot(HeavyProbeCacheTtlMs, IsProbePaused);
        _networkAdaptersProbe = new AsyncProbeSlot(ProbeCacheTtlMs, IsProbePaused);
        _systemServiceProbe = new AsyncProbeSlot(ProbeCacheTtlMs, IsProbePaused);
        _driverStatusProbe = new AsyncProbeSlot(ProbeCacheTtlMs, IsProbePaused);
        _hidMaestroProbe = new AsyncProbeSlot(HeavyProbeCacheTtlMs, IsProbePaused);
        _remotePowerProbe = new AsyncProbeSlot(ProbeCacheTtlMs, IsProbePaused);
        AccentPicker.ColorCommitted += AccentPicker_ColorCommitted;
        Loaded += SettingsPage_Loaded;
        Unloaded += SettingsPage_Unloaded;
        LocalizationService.LanguageChanged += () => DispatcherQueue.TryEnqueue(() =>
        {
            _headerLocalizedLanguage = null;
            Array.Clear(_tabLocalizedLanguage);
            Array.Fill(_tabValuesDirty, true);
            if (!_isPageActive) return;
            ApplyHeaderLocalization();
            EnsureTabRealized(_currentTabIndex);
            EnsureTabDataLoaded(_currentTabIndex, forceRefresh: false);
        });
        if (App.MainWindowInstance != null)
        {
            App.MainWindowInstance.AutoStartChangedFromTray += () => DispatcherQueue.TryEnqueue(() =>
            {
                bool prev = _loading;
                _loading = true;
                LaunchOnStartupSwitch.IsOn = StartupHelper.IsAutoStartEnabled();
                ServiceAutoStartSwitch.IsOn = StartupHelper.IsServiceAutoStartEnabled();
                UpdateServiceAutoStartRowVisibility();
                _loading = prev;
            });
        }

        App.Engine.Coordinator.HostSettingsLockChanged += () => DispatcherQueue.TryEnqueue(ApplyHostSecurityLockState);
        App.Engine.Coordinator.HostSessionStarted += _ => DispatcherQueue.TryEnqueue(ApplyHostSecurityLockState);
        App.Engine.Coordinator.HostSessionEnded += _ => DispatcherQueue.TryEnqueue(ApplyHostSecurityLockState);
    }

    private void OnAccountSessionChanged()
        => DispatcherQueue.TryEnqueue(() =>
        {
            ApplyHostSecurityLockState();
            RenderDeviceManagementPanel();
        });

    private void OnSameAccountDevicesChanged(IReadOnlyList<AccountDeviceDto> _)
        => DispatcherQueue.TryEnqueue(RenderDeviceManagementPanel);

    private void OnSystemServiceStatusChanged()
        => DispatcherQueue.TryEnqueue(() =>
        {
            if (!_tabLoaded[CaptureSecurityTabIndex])
            {
                _systemServiceProbe.Invalidate();
                return;
            }
            RefreshHostSystemServiceRowStatus(force: true);
        });

    private void OnRemoteSessionStateChanged()
    {
        if (App.Engine.Coordinator.IsAnyRemoteSessionActive) return;
        if (Interlocked.Exchange(ref _gpuProbeDeferredForSession, 0) == 0) return;

        if (IsProbePaused() || !_tabLoaded[VideoTabIndex])
        {
            _gpusProbe.Invalidate();
            return;
        }

        DispatcherQueue.TryEnqueue(() =>
        {
            if (!IsLoaded || _presentationPaused || !_tabLoaded[VideoTabIndex])
            {
                _gpusProbe.Invalidate();
                return;
            }
            RefreshGpusAsync(force: true);
        });
    }

    private bool _openAccessSecurity;

    private void RevealAccessSecurity()
    {
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
        {
            if (!IsLoaded || _currentTabIndex != CaptureSecurityTabIndex || SecHostSecurityTitle == null) return;
            SettingsScrollViewer.UpdateLayout();
            SecHostSecurityTitle.StartBringIntoView(new BringIntoViewOptions
            {
                VerticalAlignmentRatio = 0, AnimationDesired = false
            });
        });
    }

    protected override void OnNavigatedTo(NavigationEventArgs e)
    {
        base.OnNavigatedTo(e);
        _openAccessSecurity = e.Parameter as string == "AccessSecurity";
        if (e.Parameter is string initialTab && !string.IsNullOrEmpty(initialTab))
        {
            int idx = GetTabIndex(initialTab);
            if (idx >= 0)
            {
                if (IsHostLockedTab(idx)) idx = 0;
                _currentTabIndex = idx;
            }
        }
    }

    private static string GetTabPanelName(int index) => index switch
    {
        0 => "PanelGeneral",
        1 => "PanelCaptureSecurity",
        2 => "PanelRemotePower",
        3 => "PanelVideo",
        4 => "PanelAudioInput",
        5 => "PanelNetwork",
        6 => "PanelDevices",
        7 => "PanelAdvanced",
        SponsorTabIndex => "PanelSponsor",
        _ => "PanelAbout"
    };

    private bool EnsureTabRealized(int index)
    {
        if (index is < 0 or >= TabCount) return false;
        bool prev = _loading;
        _loading = true;
        try
        {
            if (!_tabLoaded[index])
            {
                if (FindName(GetTabPanelName(index)) == null) return false;
                _tabLoaded[index] = true;
                _tabValuesDirty[index] = true;
            }

            bool needLocalize = !string.Equals(
                _tabLocalizedLanguage[index], LocalizationService.ActiveLanguage, StringComparison.OrdinalIgnoreCase);
            bool needValues = _tabValuesDirty[index] || needLocalize;
            if (!needLocalize && !needValues) return true;

            if (needLocalize)
            {
                ApplyTabLocalization(index);
                _tabLocalizedLanguage[index] = LocalizationService.ActiveLanguage;
            }

            if (needValues)
            {
                _tabValuesDirty[index] = false;
                LoadTabValues(index);
                ApplyTabHostSecurityLockState(index);
            }
        }
        finally
        {
            _loading = prev;
        }

        return true;
    }

    private void SettingsPage_Loaded(object sender, RoutedEventArgs e)
    {
        if (App.MainWindowInstance is { } window)
        {
            window.BackgroundChanged -= RefreshBackgroundSettings;
            window.BackgroundChanged += RefreshBackgroundSettings;
        }
        App.Engine.AccountService.SessionChanged -= OnAccountSessionChanged;
        App.Engine.AccountService.SessionChanged += OnAccountSessionChanged;
        App.Engine.AccountService.SameAccountDevicesChanged -= OnSameAccountDevicesChanged;
        App.Engine.AccountService.SameAccountDevicesChanged += OnSameAccountDevicesChanged;
        SystemServiceHelper.StatusChanged -= OnSystemServiceStatusChanged;
        SystemServiceHelper.StatusChanged += OnSystemServiceStatusChanged;
        InputDriverSetup.StateChanged -= RefreshInputDriverSettings;
        InputDriverSetup.StateChanged += RefreshInputDriverSettings;
        App.Engine.Coordinator.RemoteSessionStateChanged -= OnRemoteSessionStateChanged;
        App.Engine.Coordinator.RemoteSessionStateChanged += OnRemoteSessionStateChanged;
        App.Engine.SettingsService.OsdPositionLockChanged -= RefreshOsdPositionLock;
        App.Engine.SettingsService.OsdPositionLockChanged += RefreshOsdPositionLock;

        Array.Fill(_tabValuesDirty, true);

        _loading = true;
        try
        {
            if (!string.Equals(_headerLocalizedLanguage, LocalizationService.ActiveLanguage, StringComparison.OrdinalIgnoreCase))
            {
                ApplyHeaderLocalization();
            }
            if (IsHostLockedTab(_currentTabIndex))
            {
                _currentTabIndex = 0;
            }

            EnsureTabRealized(_currentTabIndex);
            ApplyTabSelectionImmediate(_currentTabIndex);
            if (_openAccessSecurity) RevealAccessSecurity();
            ApplyHostSecurityLockState(refreshAsync: false);
            if (App.IsPendingLanguageRestart)
            {
                LangRestartBar.Severity = InfoBarSeverity.Informational;
                LangRestartBar.Message = LocalizationService.GetString("Settings_LangRestartPendingMsg");
                LangRestartBar.IsOpen = true;
            }
        }
        finally
        {
            _loading = false;
        }

        _presentationPaused = App.MainWindowInstance?.PresentationPaused == true;
        _isPageActive = true;
        if (!_presentationPaused)
        {
            SchedulePostEntryWork();
        }
    }

    internal void SetPresentationPaused(bool paused)
    {
        bool wasPaused = _presentationPaused;
        _presentationPaused = paused;
        if (paused)
        {
            CancelPostEntryAndIdlePreload();
            StopLiveHardwareWatchers();
            return;
        }

        if (!IsLoaded) return;
        if (wasPaused)
        {
            SchedulePostEntryWork();
        }
        else
        {
            StartLiveHardwareWatchers();
        }
    }

    private void CancelPostEntryAndIdlePreload()
    {
        _postEntryCts?.Cancel();
        _postEntryCts?.Dispose();
        _postEntryCts = null;
        _idleTabPreloadCts?.Cancel();
        _idleTabPreloadCts?.Dispose();
        _idleTabPreloadCts = null;
    }

    private void SchedulePostEntryWork()
    {
        CancelPostEntryAndIdlePreload();
        var cts = new CancellationTokenSource();
        _postEntryCts = cts;
        // Let the 280ms sidebar slide-in animation complete smoothly before starting live hardware
        // watchers, active-tab async queries, or idle XAML realization of inactive tabs.
        _ = Task.Delay(320, cts.Token).ContinueWith(t =>
        {
            if (t.IsCanceled) return;
            DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
            {
                if (!IsLoaded || _presentationPaused || !ReferenceEquals(_postEntryCts, cts)) return;
                StartLiveHardwareWatchers();
                if (_tabTransitionStoryboard == null)
                {
                    EnsureTabDataLoaded(_currentTabIndex, forceRefresh: false);
                }
                ScheduleIdleTabPreload();
            });
        });
    }

    private void ScheduleIdleTabPreload()
    {
        _idleTabPreloadCts?.Cancel();
        _idleTabPreloadCts?.Dispose();
        var cts = new CancellationTokenSource();
        _idleTabPreloadCts = cts;
        QueueNextIdleTabPreload(cts, delayMs: 80);
    }

    private void QueueNextIdleTabPreload(CancellationTokenSource cts, int delayMs)
    {
        _ = Task.Delay(delayMs, cts.Token).ContinueWith(t =>
        {
            if (t.IsCanceled) return;
            DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
            {
                if (!IsLoaded || _presentationPaused || !ReferenceEquals(_idleTabPreloadCts, cts)) return;
                if (_tabTransitionStoryboard != null)
                {
                    QueueNextIdleTabPreload(cts, delayMs: 320);
                    return;
                }

                int nextTab = -1;
                for (int i = 1; i < TabCount; i++)
                {
                    if (!_tabLoaded[i])
                    {
                        nextTab = i;
                        break;
                    }
                }
                if (nextTab < 0) return;

                // Pure in-memory XAML realization + local text/value fill (no hardware/GPU probes).
                if (!EnsureTabRealized(nextTab)) return;
                QueueNextIdleTabPreload(cts, delayMs: 60);
            });
        });
    }

    private void StartLiveHardwareWatchers()
    {
        NetworkChange.NetworkAddressChanged -= OnSystemNetworkChanged;
        NetworkChange.NetworkAddressChanged += OnSystemNetworkChanged;
        NetworkChange.NetworkAvailabilityChanged -= OnSystemNetworkAvailabilityChanged;
        NetworkChange.NetworkAvailabilityChanged += OnSystemNetworkAvailabilityChanged;

        if (_displayWatcher != null) return;
        try
        {
            _displayWatcherEnumerated = false;
            var watcher = DisplayArea.CreateWatcher();
            watcher.EnumerationCompleted += OnDisplayWatcherEnumerationCompleted;
            watcher.Added += OnDisplayWatcherChanged;
            watcher.Removed += OnDisplayWatcherChanged;
            watcher.Updated += OnDisplayWatcherChanged;
            watcher.Start();
            _displayWatcher = watcher;
        }
        catch
        {
        }
    }

    private void StopLiveHardwareWatchers()
    {
        NetworkChange.NetworkAddressChanged -= OnSystemNetworkChanged;
        NetworkChange.NetworkAvailabilityChanged -= OnSystemNetworkAvailabilityChanged;

        _displayChangeDebounceCts?.Cancel();
        _displayChangeDebounceCts?.Dispose();
        _displayChangeDebounceCts = null;
        _networkChangeDebounceCts?.Cancel();
        _networkChangeDebounceCts?.Dispose();
        _networkChangeDebounceCts = null;

        if (_displayWatcher is { } watcher)
        {
            _displayWatcher = null;
            _displayWatcherEnumerated = false;
            try
            {
                watcher.EnumerationCompleted -= OnDisplayWatcherEnumerationCompleted;
                watcher.Added -= OnDisplayWatcherChanged;
                watcher.Removed -= OnDisplayWatcherChanged;
                watcher.Updated -= OnDisplayWatcherChanged;
                if (watcher.Status is DisplayAreaWatcherStatus.Started or DisplayAreaWatcherStatus.EnumerationCompleted)
                {
                    watcher.Stop();
                }
            }
            catch
            {
            }
        }
    }

    private void OnDisplayWatcherEnumerationCompleted(DisplayAreaWatcher sender, object args)
    {
        _displayWatcherEnumerated = true;
    }

    private void OnDisplayWatcherChanged(DisplayAreaWatcher sender, DisplayArea args)
    {
        if (!_displayWatcherEnumerated) return;
        DispatcherQueue.TryEnqueue(() =>
        {
            if (!IsLoaded) return;
            _displayChangeDebounceCts?.Cancel();
            _displayChangeDebounceCts?.Dispose();
            var cts = new CancellationTokenSource();
            _displayChangeDebounceCts = cts;
            _ = Task.Delay(200, cts.Token).ContinueWith(t =>
            {
                if (t.IsCanceled) return;
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (!IsLoaded || _presentationPaused || !ReferenceEquals(_displayChangeDebounceCts, cts)) return;
                    if (_tabLoaded[CaptureSecurityTabIndex] || _tabLoaded[VideoTabIndex])
                    {
                        RefreshDisplaysAsync(includeGpus: _tabLoaded[VideoTabIndex], forceDisplays: true, forceGpus: _tabLoaded[VideoTabIndex]);
                    }
                    else
                    {
                        _displaysProbe.Invalidate();
                        _gpusProbe.Invalidate();
                    }
                });
            });
        });
    }

    private void OnSystemNetworkAvailabilityChanged(object? sender, NetworkAvailabilityEventArgs e)
        => OnSystemNetworkChanged(sender, EventArgs.Empty);

    private void OnSystemNetworkChanged(object? sender, EventArgs e)
    {
        DispatcherQueue.TryEnqueue(() =>
        {
            if (!IsLoaded || _presentationPaused) return;
            _networkChangeDebounceCts?.Cancel();
            _networkChangeDebounceCts?.Dispose();
            var cts = new CancellationTokenSource();
            _networkChangeDebounceCts = cts;
            _ = Task.Delay(200, cts.Token).ContinueWith(t =>
            {
                if (t.IsCanceled) return;
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (!IsLoaded || _presentationPaused || !ReferenceEquals(_networkChangeDebounceCts, cts)) return;
                    if (_tabLoaded[NetworkTabIndex])
                    {
                        RefreshNetworkAdaptersAsync(force: true);
                    }
                    else
                    {
                        _networkAdaptersProbe.Invalidate();
                    }
                    if (_currentTabIndex == RemotePowerTabIndex && _tabLoaded[RemotePowerTabIndex])
                    {
                        RefreshHostRemotePowerRowStatus(force: true);
                    }
                    else
                    {
                        _remotePowerProbe.Invalidate();
                    }
                });
            });
        });
    }

    private void SettingsPage_Unloaded(object sender, RoutedEventArgs e)
    {
        _isPageActive = false;
        if (Interlocked.Exchange(ref _gpuProbeDeferredForSession, 0) != 0)
        {
            _gpusProbe.Invalidate();
        }
        SetPresentationPaused(true);
        ClearDeferredComboRetries();
        App.Engine.Coordinator.RemoteSessionStateChanged -= OnRemoteSessionStateChanged;
        App.Engine.SettingsService.OsdPositionLockChanged -= RefreshOsdPositionLock;
        InputDriverSetup.StateChanged -= RefreshInputDriverSettings;
        if (App.MainWindowInstance is { } window)
            window.BackgroundChanged -= RefreshBackgroundSettings;
        App.Engine.AccountService.SessionChanged -= OnAccountSessionChanged;
        App.Engine.AccountService.SameAccountDevicesChanged -= OnSameAccountDevicesChanged;
        SystemServiceHelper.StatusChanged -= OnSystemServiceStatusChanged;
    }

    private void ApplyHostSecurityLockState() => ApplyHostSecurityLockState(refreshAsync: true);

    private void ApplyHostSecurityLockState(bool refreshAsync)
    {
        if (NavTabCaptureSecurity == null) return;
        bool locked = App.Engine.Coordinator.IsHostSettingsLocked;

        NavTabCaptureSecurity.IsEnabled = CanEditHostVideo;
        if (NavTabRemotePower != null)
        {
            NavTabRemotePower.IsEnabled = !locked;
        }

        if (IsHostLockedTab(_currentTabIndex))
        {
            ApplyTabSelectionImmediate(0);
        }

        for (int i = 0; i < TabCount; i++)
        {
            if (_tabLoaded[i]) ApplyTabHostSecurityLockState(i);
        }

        if (!locked && refreshAsync)
        {
            if (_currentTabIndex == CaptureSecurityTabIndex && _tabLoaded[CaptureSecurityTabIndex])
            {
                RefreshHostSystemServiceRowStatus();
                RefreshHostDriverRowStatus();
            }
            else if (_currentTabIndex == RemotePowerTabIndex && _tabLoaded[RemotePowerTabIndex])
            {
                RefreshHostRemotePowerRowStatus();
            }
        }
    }

    private void ApplyTabHostSecurityLockState(int index)
    {
        if (!_tabLoaded[index]) return;
        bool locked = App.Engine.Coordinator.IsHostSettingsLocked;
        switch (index)
        {
            case 0:
                RefreshSessionClipboardControls(locked);
                ServiceAutoStartSwitch.IsEnabled = !locked;
                break;

            case CaptureSecurityTabIndex:
                HostVideoNotice.Visibility = locked ? Visibility.Visible : Visibility.Collapsed;
                var securityVisibility = locked ? Visibility.Collapsed : Visibility.Visible;
                SecHostSecurityTitle.Visibility = HostSecuritySettings.Visibility = securityVisibility;
                SecHostPermissionsTitle.Visibility = HostPermissionsSettings.Visibility = securityVisibility;
                SecHostAlertsTitle.Visibility = HostAlertsSettings.Visibility = securityVisibility;

                DeviceAliasBox.IsEnabled = !locked;
                CodePolicyCombo.IsEnabled = !locked;
                UseFixedCodeSwitch.IsEnabled = !locked;
                FixedCodeBox.IsEnabled = !locked && UseFixedCodeSwitch.IsOn;
                FixedCodeBox.AllowReveal = !locked;
                HostDisplayCombo.IsEnabled = !locked;
                HostFixedFrameRateSwitch.IsEnabled = CanEditHostVideo;
                HostDisplayBehaviorCombo.IsEnabled = !locked && WindowsCompatibility.SupportsVirtualDisplay;
                HostCaptureAudioSwitch.IsEnabled = !locked;
                HostAllowInputSwitch.IsEnabled = !locked;
                TermMinutes.IsEnabled = OpenLocalTerm.IsEnabled = !locked;
                HostCaptureCursorSwitch.IsEnabled = !locked;
                HostWakeDisplayOnConnectSwitch.IsEnabled = !locked;
                HostDisableEnergySaverSwitch.IsEnabled = !locked;
                HostAllowPrivacyScreenSwitch.IsEnabled = !locked && HostAllowInputSwitch.IsOn &&
                                                         WindowsCompatibility.SupportsPrivacyScreen;
                RefreshPrivacyWallpaperButtons();
                HostAllowDriverMgmtSwitch.IsEnabled = !locked;
                HostAllowVirtualKeyboardSwitch.IsEnabled = !locked && HostAllowInputSwitch.IsOn;
                ApplyHidMaestroUi();
                HostRequireDriverConfirmSwitch.IsEnabled = !locked && HostAllowDriverMgmtSwitch.IsOn;
                RefreshSessionClipboardControls(locked);
                HostAllowQuickLaunchSwitch.IsEnabled = !locked;
                HostNotifyOnConnectSwitch.IsEnabled = !locked;
                HostFlashTaskbarOnConnectSwitch.IsEnabled = !locked;
                HostPopupWindowOnConnectSwitch.IsEnabled = !locked;
                HostPopupWindowOnlyNonSameAccountSwitch.IsEnabled = !locked;
                HostLockWindowDuringRemoteSwitch.IsEnabled = !locked;
                HostLockScreenAfterSessionSwitch.IsEnabled = !locked;
                InstallSystemServiceBtn.IsEnabled = !locked && !_systemServiceOpBusy;
                InstallDriversBtn.IsEnabled = CanManageInputDrivers;
                InstallVddDriverBtn.IsEnabled = !locked && !_vddOpBusy && WindowsCompatibility.SupportsVirtualDisplay;
                if (locked)
                {
                    UninstallSystemServiceBtn.IsEnabled = false;
                    UninstallDriversBtn.IsEnabled = false;
                    UninstallVddDriverBtn.IsEnabled = false;
                }
                else
                {
                    ApplyHostSystemServiceRowUi();
                    ApplyHostDriverRowUi();
                }
                break;

            case RemotePowerTabIndex:
                bool powerProfileBlocked = App.Engine.AccountService.IsLoggedIn && !App.Engine.AccountService.IsProfileComplete;
                HostAllowRemotePowerSwitch.IsEnabled = !locked && !_wolOpBusy && !powerProfileBlocked;
                ConfigureWolBtn.IsEnabled = !locked && !_wolOpBusy && !powerProfileBlocked;
                if (locked)
                {
                    RestoreWolBtn.IsEnabled = false;
                    if (BtnRefreshRemotePowerStatus != null) BtnRefreshRemotePowerStatus.IsEnabled = false;
                    _remotePowerProbe.Invalidate();
                }
                else if (BtnRefreshRemotePowerStatus != null)
                {
                    BtnRefreshRemotePowerStatus.IsEnabled = !_wolOpBusy;
                }
                break;

            case VideoTabIndex:
                if (EncodeGpuCombo != null) EncodeGpuCombo.IsEnabled = !locked;
                break;

            case NetworkTabIndex:
                EnableEncryptionSwitch.IsEnabled = !locked;
                break;

            case DevicesTabIndex:
                RenderDeviceManagementPanel();
                break;

            case 7:
                AllowCaptureSettingsSwitch.IsEnabled = !locked;
                break;
        }
    }

    private void SettingsTabViewport_SizeChanged(object sender, SizeChangedEventArgs e)
    {
        if (e.NewSize.Width > 0 && e.NewSize.Height > 0)
        {
            SettingsTabViewport.Clip = new RectangleGeometry
            {
                Rect = new Windows.Foundation.Rect(0, 0, e.NewSize.Width, e.NewSize.Height)
            };
        }
    }

    public void SelectTab(string tabKey)
    {
        int targetIndex = GetTabIndex(tabKey);
        if (targetIndex < 0) return;
        if (IsHostLockedTab(targetIndex)) return;

        var navItem = GetNavItem(targetIndex);
        if (!Equals(SettingsNavView.SelectedItem, navItem))
        {
            _suppressNavSelection = true;
            SettingsNavView.SelectedItem = navItem;
            _suppressNavSelection = false;
        }

        SwitchSettingsTab(targetIndex);
        if (tabKey == "AccessSecurity") RevealAccessSecurity();
    }

    private void SettingsNavView_SelectionChanged(NavigationView sender, NavigationViewSelectionChangedEventArgs args)
    {
        if (_suppressNavSelection || PanelGeneral == null) return;
        if (args.SelectedItem is NavigationViewItem item && item.Tag is string tag)
        {
            int targetIndex = GetTabIndex(tag);
            if (IsHostLockedTab(targetIndex))
            {
                _suppressNavSelection = true;
                SettingsNavView.SelectedItem = GetNavItem(IsHostLockedTab(_currentTabIndex) ? 0 : _currentTabIndex);
                _suppressNavSelection = false;
                return;
            }

            if (targetIndex >= 0)
            {
                SwitchSettingsTab(targetIndex);
            }
        }
    }

    private void ApplyTabSelectionImmediate(int targetIndex)
    {
        EnsureTabRealized(targetIndex);
        _currentTabIndex = targetIndex;
        _suppressNavSelection = true;
        SettingsNavView.SelectedItem = GetNavItem(targetIndex);
        _suppressNavSelection = false;

        for (int i = 0; i < TabCount; i++)
        {
            if (!_tabLoaded[i]) continue;
            var (panel, translate) = GetTabParts(i);
            if (panel == null || translate == null) continue;
            panel.Visibility = i == targetIndex ? Visibility.Visible : Visibility.Collapsed;
            panel.Opacity = 1.0;
            translate.X = 0;
        }
    }

    private void SwitchSettingsTab(int targetIndex)
    {
        if (IsHostLockedTab(targetIndex)) return;
        int previousIndex = _currentTabIndex;
        if (targetIndex == previousIndex) return;

        _tabTransitionStoryboard?.Stop();
        EnsureTabRealized(targetIndex);
        _currentTabIndex = targetIndex;

        StackPanel? targetPanel = null;
        TranslateTransform? targetTranslate = null;

        for (int i = 0; i < TabCount; i++)
        {
            if (!_tabLoaded[i]) continue;
            var (panel, translate) = GetTabParts(i);
            if (panel == null || translate == null) continue;
            if (i == targetIndex)
            {
                targetPanel = panel;
                targetTranslate = translate;
            }
            else
            {
                panel.Visibility = Visibility.Collapsed;
                panel.Opacity = 1.0;
                translate.X = 0;
            }
        }

        if (targetPanel == null || targetTranslate == null) return;

        SettingsScrollViewer.ChangeView(null, 0, null, true);

        int direction = targetIndex > previousIndex ? 1 : -1;
        double width = SettingsTabViewport?.ActualWidth ?? 0;
        double slideOffset = Math.Min(100.0, Math.Max(width * 0.22, 64.0)) * direction;

        targetPanel.Visibility = Visibility.Visible;
        targetPanel.Opacity = 0;
        targetTranslate.X = slideOffset;

        var storyboard = new Storyboard();
        var slideDuration = new Duration(TimeSpan.FromMilliseconds(280));
        var fadeDuration = new Duration(TimeSpan.FromMilliseconds(200));
        var slideEasing = new ExponentialEase { Exponent = 5, EasingMode = EasingMode.EaseOut };
        var fadeEasing = new CubicEase { EasingMode = EasingMode.EaseOut };

        var slideAnim = new DoubleAnimation
        {
            To = 0,
            Duration = slideDuration,
            EasingFunction = slideEasing,
            EnableDependentAnimation = false
        };
        Storyboard.SetTarget(slideAnim, targetTranslate);
        Storyboard.SetTargetProperty(slideAnim, "X");

        var fadeAnim = new DoubleAnimation
        {
            To = 1.0,
            Duration = fadeDuration,
            EasingFunction = fadeEasing
        };
        Storyboard.SetTarget(fadeAnim, targetPanel);
        Storyboard.SetTargetProperty(fadeAnim, "Opacity");

        storyboard.Children.Add(slideAnim);
        storyboard.Children.Add(fadeAnim);

        _tabTransitionStoryboard = storyboard;
        int capturedTabIndex = targetIndex;
        storyboard.Completed += (_, _) =>
        {
            if (!ReferenceEquals(_tabTransitionStoryboard, storyboard)) return;
            targetTranslate.X = 0;
            targetPanel.Opacity = 1.0;
            _tabTransitionStoryboard = null;
            if (IsLoaded && !_presentationPaused && _currentTabIndex == capturedTabIndex)
            {
                EnsureTabDataLoaded(capturedTabIndex, forceRefresh: false);
            }
        };
        storyboard.Begin();
    }

    private void EnsureTabDataLoaded(int tabIndex, bool forceRefresh = false)
    {
        if (!_tabLoaded[tabIndex]) return;
        switch (tabIndex)
        {
            case 0:
                _ = RefreshLocalLogSizeAsync();
                break;
            case CaptureSecurityTabIndex:
                RefreshDisplaysOnlyAsync(force: forceRefresh);
                RefreshHostSystemServiceRowStatus(force: forceRefresh);
                RefreshHostDriverRowStatus(force: forceRefresh);
                RefreshHidMaestroSetting(forceRescan: forceRefresh);
                break;
            case RemotePowerTabIndex:
                RefreshHostRemotePowerRowStatus(force: forceRefresh);
                break;
            case VideoTabIndex:
                RefreshDisplaysOnlyAsync(force: forceRefresh);
                // Startup already enumerated GPUs via EngineService.Initialize(); avoid D3D11CreateDevice
                // stalls on normal tab visits unless startup list is empty or a display hot-plug invalidated it.
                if (forceRefresh || App.Engine.Gpus.Count == 0)
                {
                    RefreshGpusAsync(force: forceRefresh);
                }
                break;
            case NetworkTabIndex:
                RefreshNetworkAdaptersAsync(force: forceRefresh);
                break;
            case DevicesTabIndex:
                RenderDeviceManagementPanel();
                if (App.Engine.AccountService.IsLoggedIn)
                {
                    _ = RefreshSettingsDevicesAsync();
                }
                break;
            case SponsorTabIndex:
                if (!_sponsorQrLoaded)
                {
                    _sponsorQrLoaded = true;
                    SponsorQrImage.Source = QrCodeBitmap.Create(SponsorLink.NavigateUri.AbsoluteUri, targetPixels: 224);
                }
                break;
        }
    }

    private void SyncComboItems(ComboBox combo, IReadOnlyList<(string Content, object Tag)> desired, int selectedIndex,
        Action? retryOnClose = null)
    {
        bool same = combo.Items.Count == desired.Count;
        if (same)
        {
            for (int i = 0; i < desired.Count; i++)
            {
                if (combo.Items[i] is not ComboBoxItem existing ||
                    !string.Equals(existing.Content?.ToString(), desired[i].Content, StringComparison.Ordinal) ||
                    !Equals(existing.Tag, desired[i].Tag))
                {
                    same = false;
                    break;
                }
            }
        }

        if (!same)
        {
            // Never collapse an actively opened dropdown mid-selection; replay the sync right after it closes.
            if (combo.IsDropDownOpen)
            {
                if (retryOnClose != null)
                {
                    _deferredComboRetries[combo] = retryOnClose;
                    combo.DropDownClosed -= DeferredCombo_DropDownClosed;
                    combo.DropDownClosed += DeferredCombo_DropDownClosed;
                }
                return;
            }

            if (_deferredComboRetries.Remove(combo))
            {
                combo.DropDownClosed -= DeferredCombo_DropDownClosed;
            }

            combo.Items.Clear();
            foreach (var (content, tag) in desired)
            {
                combo.Items.Add(new ComboBoxItem { Content = content, Tag = tag });
            }
        }
        else if (_deferredComboRetries.Remove(combo))
        {
            combo.DropDownClosed -= DeferredCombo_DropDownClosed;
        }

        if (selectedIndex >= 0 && selectedIndex < combo.Items.Count && combo.SelectedIndex != selectedIndex)
        {
            combo.SelectedIndex = selectedIndex;
        }
    }

    private void DeferredCombo_DropDownClosed(object? sender, object e)
    {
        if (sender is not ComboBox combo) return;
        combo.DropDownClosed -= DeferredCombo_DropDownClosed;
        if (!_deferredComboRetries.Remove(combo, out var retry) || !IsLoaded) return;
        bool prev = _loading;
        _loading = true;
        try
        {
            retry();
        }
        finally
        {
            _loading = prev;
        }
    }

    private void ClearDeferredComboRetries()
    {
        foreach (var combo in _deferredComboRetries.Keys)
        {
            combo.DropDownClosed -= DeferredCombo_DropDownClosed;
        }
        _deferredComboRetries.Clear();
    }

    private void PopulateHostDisplayCombo()
    {
        if (HostDisplayCombo == null) return;
        var s = App.Engine.SettingsService.Settings;
        var desired = new List<(string Content, object Tag)>();
        foreach (var d in App.Engine.Displays)
        {
            desired.Add((DisplayHelper.FormatDisplayOption(d, _friendlyDisplays), d.Index));
        }

        if (desired.Count == 0)
        {
            desired.Add((LocalizationService.GetString("Host_DefaultDisplay"), 0));
        }

        int preferredIndex = P2PCoordinator.PreferredHostDisplay(s, App.Engine.Displays);
        int selectedIndex = 0;
        for (int i = 0; i < desired.Count; i++)
        {
            if (desired[i].Tag is int idx && idx == preferredIndex)
            {
                selectedIndex = i;
                break;
            }
        }

        SyncComboItems(HostDisplayCombo, desired, selectedIndex, PopulateHostDisplayCombo);
    }

    private void RefreshDisplaysAsync(bool includeGpus, bool forceDisplays = false, bool forceGpus = false)
    {
        RefreshDisplaysOnlyAsync(forceDisplays);
        if (includeGpus)
        {
            RefreshGpusAsync(forceGpus);
        }
    }

    private void RefreshDisplaysOnlyAsync(bool force = false)
    {
        _displaysProbe.Request(force,
            () =>
            {
                App.Engine.RefreshDisplays();
                var friendly = DisplayHelper.GetFriendlyMonitorNamesByGdiDevice();
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (!IsLoaded) return;
                    _friendlyDisplays = friendly;
                    var s = App.Engine.SettingsService.Settings;
                    bool prev = _loading;
                    _loading = true;
                    try
                    {
                        if (_tabLoaded[CaptureSecurityTabIndex]) PopulateHostDisplayCombo();
                        if (_tabLoaded[VideoTabIndex])
                        {
                            PopulateResolutionCombo(s.TargetWidth, s.TargetHeight);
                            PopulateFpsCombo(s.Fps);
                        }
                    }
                    finally
                    {
                        _loading = prev;
                    }
                });
                return true;
            },
            () => DispatcherQueue.TryEnqueue(() => RefreshDisplaysOnlyAsync(force: true)));
    }

    private void RefreshGpusAsync(bool force = false)
    {
        if (App.Engine.Coordinator.IsAnyRemoteSessionActive && App.Engine.Gpus.Count > 0)
        {
            if (force || !_gpusProbe.IsFresh)
            {
                if (force) _gpusProbe.Invalidate();
                Interlocked.Exchange(ref _gpuProbeDeferredForSession, 1);
            }
            return;
        }

        _gpusProbe.Request(force,
            () =>
            {
                if (App.Engine.Coordinator.IsAnyRemoteSessionActive && App.Engine.Gpus.Count > 0)
                {
                    Interlocked.Exchange(ref _gpuProbeDeferredForSession, 1);
                    return false;
                }

                App.Engine.RefreshGpus();
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (!IsLoaded) return;
                    bool prev = _loading;
                    _loading = true;
                    try
                    {
                        PopulateGpuCombos();
                    }
                    finally
                    {
                        _loading = prev;
                    }
                });
                return true;
            },
            () => DispatcherQueue.TryEnqueue(() => RefreshGpusAsync(force: true)));
    }

    private static int GetTabIndex(string tag) => tag switch
    {
        "General" => 0,
        "CaptureSecurity" or "AccessSecurity" => 1,
        "RemotePower" => 2,
        "Video" => 3,
        "AudioInput" => 4,
        "Network" => 5,
        "Devices" => 6,
        "Advanced" => 7,
        "Sponsor" => SponsorTabIndex,
        "About" => 9,
        _ => -1
    };

    private NavigationViewItem GetNavItem(int index) => index switch
    {
        0 => NavTabGeneral,
        1 => NavTabCaptureSecurity,
        2 => NavTabRemotePower,
        3 => NavTabVideo,
        4 => NavTabAudioInput,
        5 => NavTabNetwork,
        6 => NavTabDevices,
        7 => NavTabAdvanced,
        SponsorTabIndex => NavTabSponsor,
        _ => NavTabAbout
    };

    private (StackPanel? Panel, TranslateTransform? Translate) GetTabParts(int index) => index switch
    {
        0 => (PanelGeneral, PanelGeneralTranslate),
        1 => (PanelCaptureSecurity, PanelCaptureSecurityTranslate),
        2 => (PanelRemotePower, PanelRemotePowerTranslate),
        3 => (PanelVideo, PanelVideoTranslate),
        4 => (PanelAudioInput, PanelAudioInputTranslate),
        5 => (PanelNetwork, PanelNetworkTranslate),
        6 => (PanelDevices, PanelDevicesTranslate),
        7 => (PanelAdvanced, PanelAdvancedTranslate),
        SponsorTabIndex => (PanelSponsor, PanelSponsorTranslate),
        _ => (PanelAbout, PanelAboutTranslate)
    };

    private void LoadTabValues(int tabIndex)
    {
        if (!_tabLoaded[tabIndex]) return;
        bool prev = _loading;
        _loading = true;

        try
        {
            var s = App.Engine.SettingsService.Settings;
            var id = App.Engine.SettingsService.Identity;
            bool locked = App.Engine.Coordinator.IsHostSettingsLocked;

            switch (tabIndex)
            {
                case 0:
                    SelectByTag(LanguageCombo, s.Language);
                    SelectByTag(ThemeCombo, ((int)s.UiTheme).ToString());
                    SelectByTag(UiDisplayModeCombo, ((int)s.UiDisplayMode).ToString());
                    KeepAwakeSwitch.IsOn = s.KeepAwake;
                    CrashReportingSwitch.IsOn = Osmium.Core.Services.CrashReports.Enabled;
                    CloseToTraySwitch.IsOn = s.CloseToTray;
                    ConfirmRemoteWindowCloseSwitch.IsOn = s.ConfirmRemoteWindowClose;
                    HideToTrayOnMinimizeSwitch.IsOn = s.HideToTrayOnMinimize;
                    ShowLaunchAnimationSwitch.IsOn = s.ShowLaunchAnimation;
                    SessionClipboardSwitch.IsOn = s.AllowSessionClipboard;
                    RefreshSessionClipboardControls(locked);
                    SharedClipboardDefaultSwitch.IsOn = s.EnableSharedClipboard;
                    SharedClipboardImagesSwitch.IsOn = s.SharedClipboardSyncImages;
                    SharedClipboardMaxSizeBox.Value = Math.Clamp(s.SharedClipboardMaxSizeMb, 1, 64);
                    FileTransferDefaultSwitch.IsOn = s.EnableFileTransfer;
                    SelectByTag(FileTransferDirectionCombo, ((int)s.FileTransferDirection).ToString());
                    AllowStandaloneFileTransferSwitch.IsOn = s.AllowStandaloneFiles;
                    LaunchOnStartupSwitch.IsOn = StartupHelper.IsAutoStartEnabled();
                    ServiceAutoStartSwitch.IsOn = StartupHelper.IsServiceAutoStartEnabled();
                    UpdateServiceAutoStartRowVisibility();
                    break;

                case CaptureSecurityTabIndex:
                    PopulateHostDisplayCombo();
                    HostDisplayBehaviorCombo.SelectedIndex = Enum.IsDefined(s.HostDisplayBehavior)
                        ? (int)s.HostDisplayBehavior
                        : (int)HostDisplayBehavior.Unchanged;
                    UpdateHostDisplayBehaviorDescription();

                    SelectByTag(HostMaxResCombo, $"{s.HostMaxWidth}x{s.HostMaxHeight}");
                    HostLimitVideoRatesSwitch.IsOn = s.HostLimitVideoRates;
                    HostFixedFrameRateSwitch.IsOn = s.HostFixedFrameRate;
                    HostVideoRateLimits.Visibility = s.HostLimitVideoRates ? Visibility.Visible : Visibility.Collapsed;
                    SelectByTag(HostMaxFpsCombo, Math.Clamp(s.HostMaxFps, OsmiumSettings.MinStreamFps, OsmiumSettings.MaxStreamFps).ToString());
                    HostBitrateSlider.Value = Math.Clamp(s.HostMaxBitrateKbps, 2000, 500000);
                    HostBitrateLabel.Text = LocalizationService.Format("Settings_HostBitrateFmt", HostBitrateSlider.Value / 1000.0);

                    SelectByTag(HostCodecCombo, ((int)s.HostCodec).ToString());
                    SelectByTag(HostEncoderModeCombo, ((int)s.HostEncoderMode).ToString());

                    DeviceAliasBox.Text = id.DeviceName;
                    SelectByTag(CodePolicyCombo, ((int)id.RefreshPolicy).ToString());
                    UseFixedCodeSwitch.IsOn = id.UseFixedAccessCode;
                    FixedCodeBox.Password = id.FixedAccessCode;
                    FixedCodeBox.IsEnabled = !locked && id.UseFixedAccessCode;
                    FixedCodeBox.AllowReveal = !locked;

                    HostCaptureAudioSwitch.IsOn = s.HostCaptureAudio;
                    HostAllowInputSwitch.IsOn = s.HostAllowInputControl;
                    TermMinutes.Value = Math.Clamp(s.TerminalIdleMinutes, 1, 10080);
                    TermMinutes.IsEnabled = OpenLocalTerm.IsEnabled = !locked;
                    HostCaptureCursorSwitch.IsOn = s.HostCaptureCursor;
                    HostWakeDisplayOnConnectSwitch.IsOn = s.HostWakeDisplayOnConnect;
                    HostDisableEnergySaverSwitch.IsOn = s.HostDisableEnergySaverDuringSession;
                    HostAllowPrivacyScreenSwitch.IsOn = s.HostAllowPrivacyScreen;
                    HostAllowPrivacyScreenSwitch.IsEnabled = !locked && s.HostAllowInputControl &&
                                                              WindowsCompatibility.SupportsPrivacyScreen;
                    var privacyVisibility = WindowsCompatibility.SupportsPrivacyScreen ? Visibility.Visible : Visibility.Collapsed;
                    HostPrivacyScreenDivider.Visibility = RowHostAllowPrivacyScreen.Visibility = privacyVisibility;
                    HostPrivacyWallpaperDivider.Visibility = RowHostPrivacyWallpaper.Visibility = privacyVisibility;
                    RefreshPrivacyWallpaperButtons();
                    HostAllowDriverMgmtSwitch.IsOn = s.HostAllowRemoteDriverMgmt;
                    HostAllowVirtualKeyboardSwitch.IsOn = s.HostAllowVirtualKeyboard;
                    HostAllowVirtualKeyboardSwitch.IsEnabled = !locked && s.HostAllowInputControl;
                    ApplyHidMaestroUi();
                    HostRequireDriverConfirmSwitch.IsOn = s.HostRequireDriverConfirm;
                    HostRequireDriverConfirmSwitch.IsEnabled = !locked && s.HostAllowRemoteDriverMgmt;
                    HostAllowFileTransferSwitch.IsOn = s.HostAllowFileTransfer;
                    HostAllowQuickLaunchSwitch.IsOn = s.HostAllowQuickLaunch;
                    HostNotifyOnConnectSwitch.IsOn = s.HostNotifyOnConnect;
                    HostFlashTaskbarOnConnectSwitch.IsOn = s.HostFlashTaskbarOnConnect;
                    HostPopupWindowOnConnectSwitch.IsOn = s.HostPopupWindowOnConnect;
                    HostPopupWindowOnlyNonSameAccountSwitch.IsOn =
                        s.HostPopupWindowOnConnect && s.HostPopupWindowOnlyNonSameAccount;
                    HostLockWindowDuringRemoteSwitch.IsOn = s.HostLockWindowDuringRemote;
                    HostLockScreenAfterSessionSwitch.IsOn = s.HostLockScreenAfterSession;
                    ApplyHostSystemServiceRowUi();
                    ApplyHostDriverRowUi();
                    break;

                case RemotePowerTabIndex:
                    HostAllowRemotePowerSwitch.IsOn = s.HostAllowRemotePower;
                    break;

                case VideoTabIndex:
                    PopulateResolutionCombo(s.TargetWidth, s.TargetHeight);
                    if (s.Fps != OsmiumSettings.FollowHostFps)
                        s.Fps = OsmiumSettings.ResolveStreamFps(s.Fps);
                    PopulateFpsCombo(s.Fps);

                    UnlockBitrateSwitch.IsOn = s.UnlockBitrate;
                    AutoAdjustBitrateSwitch.IsOn = s.AutoAdjustBitrate;
                    UpdateBitrateSliderBoundsAndValue();

                    SelectByTag(WindowModeCombo, ((int)s.WindowMode).ToString());
                    SelectByTag(DisplayModeCombo, ((int)s.DisplayMode).ToString());
                    SelectByTag(ClientCodecCombo, ((int)s.VideoCodec).ToString());
                    SelectByTag(ClientDecoderCombo, ((int)s.VideoDecoderMode).ToString());
                    PopulateGpuCombos();

                    VsyncSwitch.IsOn = s.EnableVsync;
                    FramePacingSwitch.IsOn = s.EnableFramePacing;
                    FramePacingSwitch.IsEnabled = s.EnableVsync;
                    EnableHdrSwitch.IsOn = s.EnableHdr;
                    EnableYuv444Switch.IsOn = s.EnableYuv444;
                    PerfOverlaySwitch.IsOn = s.ShowPerformanceOverlay;
                    RefreshOsdPositionLock();
                    ConnWarningsSwitch.IsOn = s.ShowConnectionWarnings;
                    ConfWarningsSwitch.IsOn = s.ShowConfigurationWarnings;
                    break;

                case 4:
                    SelectByTag(AudioChannelsCombo, ((int)s.AudioChannels).ToString());
                    UpdateBossKeyText();
                    MuteHostSpeakersSwitch.IsOn = s.MuteHostSpeakers;
                    MuteOnFocusLossSwitch.IsOn = s.MuteOnFocusLoss;
                    AbsMouseSwitch.IsOn = s.AbsoluteMouseMode;
                    AbsTouchSwitch.IsOn = s.AbsoluteTouchMode;
                    SwapMouseSwitch.IsOn = s.SwapMouseButtons;
                    ReverseScrollSwitch.IsOn = s.ReverseScrollDirection;
                    MultiControllerSwitch.IsOn = s.MultiController;
                    SwapFaceButtonsSwitch.IsOn = s.SwapFaceButtons;
                    GamepadMouseSwitch.IsOn = s.GamepadMouse;
                    BackgroundGamepadSwitch.IsOn = s.BackgroundGamepad;
                    break;

                case NetworkTabIndex:
                    SignalingServerBox.Text = s.SignalingServerOverride;
                    StunPortBox.Value = s.StunPortOverride;
                    PopulatePacketSizeCombo(s.PacketSize);
                    SelectByTag(NetworkAdapterPolicyCombo, ((int)s.NetworkAdapterPolicy).ToString());
                    PopulateNetworkAdapterCombo(s.PreferredNetworkAdapterId);
                    RowPreferredNetworkAdapter.Visibility = s.NetworkAdapterPolicy != NetworkAdapterPolicy.Auto
                        ? Visibility.Visible : Visibility.Collapsed;
                    BypassProxySwitch.IsOn = s.BypassLocalProxy;
                    SelectByTag(ConnectionModeCombo, ((int)s.ConnectionMode).ToString());
                    AutomaticRelayFallbackSwitch.IsOn = s.AutomaticRelayFallback;
                    IPv6DirectSwitch.IsOn = s.EnableIPv6Direct;
                    ConservativeNatPunchSwitch.IsOn = s.ConservativeNatPunch;
                    EnableEncryptionSwitch.IsOn = s.EnableEncryption;
                    break;

                case DevicesTabIndex:
                    ShowSidebarDevicesSwitch.IsOn = s.ShowSameAccountDevicesInSidebar;
                    ShowLocalDeviceSwitch.IsOn = s.ShowLocalDeviceInSidebar;
                    RenderDeviceManagementPanel();
                    break;

                case 7:
                    LoadAdvancedValues();
                    break;

                case SponsorTabIndex:
                    if (!_sponsorQrLoaded)
                    {
                        _sponsorQrLoaded = true;
                        SponsorQrImage.Source = QrCodeBitmap.Create(SponsorLink.NavigateUri.AbsoluteUri, targetPixels: 224);
                    }
                    break;

                case 9:
                    AboutBuildText.Text = AppVersionInfo.BuildIdentifier;
                    break;
            }
        }
        finally
        {
            _loading = prev;
        }
    }

    private void ApplyHeaderLocalization()
    {
        _headerLocalizedLanguage = LocalizationService.ActiveLanguage;
        SettingsTitleText.Text = LocalizationService.GetString("Settings_PageTitle");
        NavTabGeneral.Content = LocalizationService.GetString("Tab_General");
        NavTabCaptureSecurity.Content = LocalizationService.GetString("Tab_CaptureSecurity");
        NavTabRemotePower.Content = LocalizationService.GetString("Tab_RemotePower");
        NavTabVideo.Content = LocalizationService.GetString("Tab_Video");
        NavTabAudioInput.Content = LocalizationService.GetString("Tab_AudioInput");
        NavTabNetwork.Content = LocalizationService.GetString("Tab_Network");
        NavTabDevices.Content = LocalizationService.GetString("Tab_Devices");
        NavTabAdvanced.Content = LocalizationService.GetString("Tab_Advanced");
        NavTabSponsor.Content = LocalizationService.GetString("Tab_Sponsor");
        NavTabAbout.Content = LocalizationService.GetString("Tab_About");
    }

    private void ApplyTabLocalization(int tabIndex)
    {
        if (!_tabLoaded[tabIndex]) return;
        bool prev = _loading;
        _loading = true;
        try
        {
            switch (tabIndex)
            {
                case 0:
                    RowLanguage.Title = LocalizationService.GetString("Set_Language");
                    RowTheme.Title = LocalizationService.GetString("Set_Theme");
                    LocalizeBackgroundSettings();
                    RowUiDisplayMode.Title = LocalizationService.GetString("Set_UiMode");
                    RowKeepAwake.Title = LocalizationService.GetString("Set_KeepAwake");
                    RowKeepAwake.Description = LocalizationService.GetString("Set_KeepAwakeDesc");
                    RowCloseToTray.Title = LocalizationService.GetString("Set_CloseToTray");
                    RowConfirmRemoteWindowClose.Title = LocalizationService.GetString("Set_ConfirmRemoteWindowClose");
                    RowHideToTrayOnMinimize.Title = LocalizationService.GetString("Set_HideToTrayOnMinimize");
                    RowShowLaunchAnimation.Title = LocalizationService.GetString("Set_ShowLaunchAnimation");
                    AutomationProperties.SetName(ShowLaunchAnimationSwitch, RowShowLaunchAnimation.Title);
                    RowLaunchOnStartup.Title = LocalizationService.GetString("Set_AutoStart");
                    RowLaunchOnStartup.Description = LocalizationService.GetString("Set_AutoStartDesc");
                    RowServiceAutoStart.Title = LocalizationService.GetString("Set_ServiceAutoStart");
                    RowServiceAutoStart.Description = LocalizationService.GetString("Set_ServiceAutoStartDesc");

                    SecClipboardTransferTitle.Text = LocalizationService.GetString("Set_SecClipboardTransfer");
                    RowSessionClipboard.Title = LocalizationService.GetString("Set_SessionClipboard");
                    RefreshSessionClipboardControls(App.Engine.Coordinator.IsHostSettingsLocked);
                    AutomationProperties.SetName(SessionClipboardSwitch, RowSessionClipboard.Title);
                    RowSharedClipboardDefault.Title = LocalizationService.GetString("Set_SharedClipboardDefault");
                    RowSharedClipboardDefault.Description = LocalizationService.GetString("Set_SharedClipboardDefaultDesc");
                    RowSharedClipboardImages.Title = LocalizationService.GetString("Set_SharedClipboardImages");
                    RowSharedClipboardImages.Description = LocalizationService.GetString("Set_SharedClipboardImagesDesc");
                    RowSharedClipboardMaxSize.Title = LocalizationService.GetString("Set_SharedClipboardMaxSize");
                    RowSharedClipboardMaxSize.Description = LocalizationService.GetString("Set_SharedClipboardMaxSizeDesc");
                    AutomationProperties.SetName(SharedClipboardMaxSizeBox, RowSharedClipboardMaxSize.Title);
                    RowFileTransferDefault.Title = LocalizationService.GetString("Set_FileTransferDefault");
                    RowFileTransferDefault.Description = LocalizationService.GetString("Set_FileTransferDefaultDesc");
                    RowFileTransferDirection.Title = LocalizationService.GetString("Set_FileTransferDirection");
                    RowFileTransferClearCache.Title = LocalizationService.GetString("Set_FileTransferClearCache");
                    RowFileTransferClearCache.Description = LocalizationService.GetString("Set_FileTransferClearCacheDesc");
                    ClearTransferCacheBtn.Content = LocalizationService.GetString("Set_ClearCacheBtn");
                    SecStandaloneFileTransferTitle.Text = LocalizationService.GetString("FileTransfer_Title");
                    RowAllowStandaloneFileTransfer.Title = LocalizationService.GetString("Host_StandaloneFileTransfer");
                    StandaloneFileTransferDescription.Text = LocalizationService.GetString("Host_StandaloneFileTransferDescription");

                    SecLocalLogsTitle.Text = LocalizationService.GetString("Set_SecLocalLogs");
                    RowLocalLogs.Title = LocalizationService.GetString("Set_LocalLogsTitle");
                    RowCrashReporting.Title = LocalizationService.GetString("Set_CrashReporting");
                    RowSteamPreferences.Title = LocalizationService.GetString("Steam_Settings");
                    RowSteamPreferences.Description = LocalizationService.GetString("Steam_PolicyHint");
                    BtnSteamPreferences.Content = LocalizationService.GetString("Steam_Manage");
                    RowCrashReporting.Description = LocalizationService.GetString("Set_CrashReportingDesc");
                    RowShellCredentials.Title = LocalizationService.GetString("Shell_Credentials");
                    RowShellCredentials.Description = LocalizationService.GetString("Shell_CredentialsDescription");
                    ManageShellCredentialsButton.Content = LocalizationService.GetString("Shell_ManageCredentials");
                    RowLocalLogs.Description = LocalizationService.GetString("Set_LocalLogsDesc");
                    OpenLogDirBtn.Content = LocalizationService.GetString("Set_OpenLogDirBtn");
                    ClearLogsBtn.Content = LocalizationService.GetString("Set_ClearLogsBtn");

                    LocalizationService.SetComboItems(FileTransferDirectionCombo,
                        ("Set_FileDirBidirectional", "0"),
                        ("Set_FileDirCtrlToHost", "1"),
                        ("Set_FileDirHostToCtrl", "2"));

                    LocalizationService.SetComboItems(LanguageCombo,
                        ("Set_LangAuto", "auto"), ("Set_LangZh", "zh-CN"), ("Set_LangEn", "en-US"));
                    LocalizationService.SetComboItems(ThemeCombo,
                        ("Set_ThemeLight", "0"), ("Set_ThemeDark", "1"), ("Set_ThemeSystem", "2"));
                    LocalizationService.SetComboItems(UiDisplayModeCombo,
                        ("Set_UiWindowed", "0"), ("Set_UiMaximized", "1"), ("Set_UiFullscreen", "2"));
                    break;

                case CaptureSecurityTabIndex:
                    SecHostVideoTitle.Text = LocalizationService.GetString("Host_SecVideo");
                    HostVideoNotice.Text = LocalizationService.GetString("Host_VideoNextConnection");
                    SecHostSecurityTitle.Text = LocalizationService.GetString("Host_SecSecurity");
                    SecHostPermissionsTitle.Text = LocalizationService.GetString("Host_SecPermissions");

                    RowHostDisplay.Title = LocalizationService.GetString("Host_RowDisplay");
                    RowHostDisplayBehavior.Title = LocalizationService.GetString("Host_DisplayBehavior");
                    HostDisplayBehaviorCombo.Items.Clear();
                    HostDisplayBehaviorCombo.Items.Add(LocalizationService.GetString("Host_DisplayBehaviorUnchanged"));
                    HostDisplayBehaviorCombo.Items.Add(LocalizationService.GetString("Host_DisplayBehaviorExtend"));
                    HostDisplayBehaviorCombo.Items.Add(LocalizationService.GetString("Host_DisplayBehaviorPrimary"));
                    HostDisplayBehaviorCombo.Items.Add(LocalizationService.GetString("Host_DisplayBehaviorOnly"));
                    HostDisplayBehaviorCombo.Items.Add(LocalizationService.GetString("Host_DisplayBehaviorMirrored"));
                    var displayBehavior = App.Engine.SettingsService.Settings.HostDisplayBehavior;
                    HostDisplayBehaviorCombo.SelectedIndex = Enum.IsDefined(displayBehavior)
                        ? (int)displayBehavior
                        : (int)HostDisplayBehavior.Unchanged;
                    UpdateHostDisplayBehaviorDescription();
                    RowHostMaxRes.Title = LocalizationService.GetString("Host_RowMaxRes");
                    RowHostMaxRes.Description = LocalizationService.GetString("Host_RowMaxResDesc");
                    RowHostLimitVideoRates.Title = LocalizationService.GetString("Host_LimitVideoRates");
                    RowHostFixedFrameRate.Title = LocalizationService.GetString("Host_FixedFrameRate");
                    RowHostFixedFrameRate.Description = LocalizationService.GetString("Host_FixedFrameRateDesc");
                    RowHostMaxFps.Title = LocalizationService.GetString("Host_RowMaxFps");
                    int hostMaxFps = Math.Clamp(App.Engine.SettingsService.Settings.HostMaxFps,
                        OsmiumSettings.MinStreamFps, OsmiumSettings.MaxStreamFps);
                    HostMaxFpsCombo.Items.Clear();
                    foreach (int fps in OsmiumSettings.StreamFpsPresets.Append(hostMaxFps).Distinct().Order())
                    {
                        HostMaxFpsCombo.Items.Add(new ComboBoxItem
                            { Content = LocalizationService.Format("Settings_FrameRateFmt", fps), Tag = fps.ToString() });
                    }
                    SelectByTag(HostMaxFpsCombo, hostMaxFps.ToString());
                    RowHostMaxBitrate.Title = LocalizationService.GetString("Host_RowMaxBitrate");
                    RowHostCodec.Title = LocalizationService.GetString("Host_RowCodec");
                    RowHostEncoderMode.Title = LocalizationService.GetString("Host_RowEncoderMode");

                    RowDeviceAlias.Title = LocalizationService.GetString("Host_RowAlias");
                    RowCodePolicy.Title = LocalizationService.GetString("Host_RowCodePolicy");
                    RowFixedSwitch.Title = LocalizationService.GetString("Host_RowFixedSwitch");
                    RowFixedBox.Title = LocalizationService.GetString("Host_RowFixedBox");
                    FixedCodeBox.PlaceholderText = LocalizationService.GetString("Host_FixedPlaceholder");

                    RowHostAudio.Title = LocalizationService.GetString("Host_RowAudio");
                    RowHostInput.Title = LocalizationService.GetString("Host_RowInput");
                    RowTermTimeout.Title = LocalizationService.GetString("Term_IdleTime");
                    RowTermTimeout.Description = LocalizationService.GetString("Term_IdleInfo");
                    RowLocalTerm.Title = LocalizationService.GetString("Term_Local");
                    RowLocalTerm.Description = LocalizationService.GetString("Term_LocalInfo");
                    OpenLocalTerm.Content = LocalizationService.GetString("Term_Manage");
                    RowHostCursor.Title = LocalizationService.GetString("Host_RowCursor");
                    RowHostWakeDisplayOnConnect.Title = LocalizationService.GetString("Host_RowWakeDisplayOnConnect");
                    RowHostWakeDisplayOnConnect.Description = LocalizationService.GetString("Host_RowWakeDisplayOnConnectDesc");
                    RowHostDisableEnergySaver.Title = LocalizationService.GetString("Host_RowDisableEnergySaver");
                    RowHostDisableEnergySaver.Description = LocalizationService.GetString("Host_RowDisableEnergySaverDesc");
                    RowHostAllowPrivacyScreen.Title = LocalizationService.GetString("Host_AllowPrivacyScreen");
                    RowHostAllowPrivacyScreen.Description = LocalizationService.GetString("Host_PrivacyScreenExitHint");
                    RowHostPrivacyWallpaper.Title = LocalizationService.GetString("Host_PrivacyWallpaper");
                    RowHostPrivacyWallpaper.Description = LocalizationService.GetString("Host_PrivacyWallpaperHint");
                    HostResetPrivacyWallpaperBtn.Content = LocalizationService.GetString("Host_PrivacyWallpaperReset");
                    RefreshPrivacyWallpaperButtons();
                    RowHostSystemService.Title = LocalizationService.GetString("Host_RowSystemService");
                    RowHostDrivers.Title = LocalizationService.GetString("Host_RowDrivers");
                    RowHostVddDriver.Title = LocalizationService.GetString("Host_RowVddDriver");
                    RowHostAllowRemoteDriverMgmt.Title = LocalizationService.GetString("Host_RowAllowDriverMgmt");
                    RowHostAllowRemoteDriverMgmt.Description = LocalizationService.GetString("Host_RowAllowDriverMgmtDesc");
                    RowHostAllowVirtualKeyboard.Title = LocalizationService.GetString("Host_RowAllowVirtualKeyboard");
                    RowHostAllowVirtualKeyboard.Description = LocalizationService.GetString("Host_RowAllowVirtualKeyboardDesc");
                    RowHostHidMaestro.Title = LocalizationService.GetString("Host_HidMaestro");
                    UninstallHidMaestroBtn.Content = LocalizationService.GetString("Host_DriversUninstallBtn");
                    ApplyHidMaestroUi();
                    RowHostRequireDriverConfirm.Title = LocalizationService.GetString("Host_RowRequireDriverConfirm");
                    RowHostRequireDriverConfirm.Description = LocalizationService.GetString("Host_RowRequireDriverConfirmDesc");
                    RowHostAllowFileTransfer.Title = LocalizationService.GetString("Host_RowAllowFileTransfer");
                    RowHostAllowFileTransfer.Description = LocalizationService.GetString("Host_RowAllowFileTransferDesc");
                    RowHostAllowQuickLaunch.Title = LocalizationService.GetString("Host_RowAllowQuickLaunch");
                    RowHostAllowQuickLaunch.Description = LocalizationService.GetString("Host_RowAllowQuickLaunchDesc");
                    SecHostAlertsTitle.Text = LocalizationService.GetString("Host_SecAlerts");
                    RowHostNotifyOnConnect.Title = LocalizationService.GetString("Host_RowNotifyOnConnect");
                    RowHostNotifyOnConnect.Description = LocalizationService.GetString("Host_RowNotifyOnConnectDesc");
                    RowHostFlashTaskbarOnConnect.Title = LocalizationService.GetString("Host_RowFlashTaskbarOnConnect");
                    RowHostFlashTaskbarOnConnect.Description = LocalizationService.GetString("Host_RowFlashTaskbarOnConnectDesc");
                    RowHostPopupWindowOnConnect.Title = LocalizationService.GetString("Host_RowPopupWindowOnConnect");
                    RowHostPopupWindowOnConnect.Description = LocalizationService.GetString("Host_RowPopupWindowOnConnectDesc");
                    RowHostPopupWindowOnlyNonSameAccount.Title =
                        LocalizationService.GetString("Host_RowPopupWindowOnlyNonSameAccount");
                    RowHostPopupWindowOnlyNonSameAccount.Description =
                        LocalizationService.GetString("Host_RowPopupWindowOnlyNonSameAccountDesc");
                    RowHostLockWindowDuringRemote.Title = LocalizationService.GetString("Set_HostLockWindowTitle");
                    RowHostLockWindowDuringRemote.Description = LocalizationService.GetString("Set_HostLockWindowDesc");
                    RowHostLockScreenAfterSession.Title = LocalizationService.GetString("Host_RowLockScreenAfterSession");
                    RowHostLockScreenAfterSession.Description = LocalizationService.GetString("Host_RowLockScreenAfterSessionDesc");
                    ApplyHostSystemServiceRowUi();
                    ApplyHostDriverRowUi();

                    HostMaxResCombo.Items.Clear();
                    HostMaxResCombo.Items.Add(new ComboBoxItem
                        { Content = LocalizationService.GetString("Host_ResNative"), Tag = "0x0" });
                    foreach (string res in new[]
                             {
                                 "7680x4320 - 8K", "5120x2880 - 5K", "3840x2160 - 4K",
                                 "3440x1440 - UWQHD", "2560x1440 - 2K", "1920x1080 - 1080p", "1280x720 - 720p"
                             })
                    {
                        HostMaxResCombo.Items.Add(new ComboBoxItem { Content = res, Tag = res.Split(' ')[0] });
                    }

                    HostCodecCombo.Items.Clear();
                    HostCodecCombo.Items.Add(new ComboBoxItem
                        { Content = LocalizationService.GetString("Host_CodecAuto"), Tag = "0" });
                    HostCodecCombo.Items.Add(new ComboBoxItem { Content = LocalizationService.GetString("Codec_H264"), Tag = "1" });
                    HostCodecCombo.Items.Add(new ComboBoxItem { Content = LocalizationService.GetString("Codec_HEVC"), Tag = "2" });
                    HostCodecCombo.Items.Add(new ComboBoxItem { Content = LocalizationService.GetString("Codec_AV1"), Tag = "3" });

                    LocalizationService.SetComboItems(
                        HostEncoderModeCombo,
                        ("Host_EncAuto", "0"),
                        ("Host_EncHw", "1"),
                        ("Host_EncSw", "2"));

                    LocalizationService.SetComboItems(
                        CodePolicyCombo,
                        ("Host_PolicyManual", "0"),
                        ("Host_PolicyAfterSession", "1"),
                        ("Host_PolicyOnStartup", "2"));
                    break;

                case RemotePowerTabIndex:
                    SecRemotePowerLocalTitle.Text = LocalizationService.GetString("Power_SecLocalTitle");
                    SecRemotePowerEnvTitle.Text = LocalizationService.GetString("Power_SecEnvTitle");
                    RowHostAllowRemotePower.Title = LocalizationService.GetString("Host_RowAllowRemotePower");
                    RowHostAllowRemotePower.Description = LocalizationService.GetString("Host_RowAllowRemotePowerDesc");
                    RowHostWolConfig.Title = LocalizationService.GetString("Power_RowWolConfigTitle");
                    ConfigureWolBtn.Content = LocalizationService.GetString("Host_ConfigureWolBtn");
                    RestoreWolBtn.Content = LocalizationService.GetString("Host_RestoreWolBtn");
                    RowRemotePowerNicInfo.Title = LocalizationService.GetString("Power_RowNicInfoTitle");
                    RowRemotePowerBiosTip.Title = LocalizationService.GetString("Power_RowBiosTipTitle");
                    RowRemotePowerBiosTip.Description = LocalizationService.GetString("Power_RowBiosTipDesc");
                    BtnRefreshRemotePowerStatus.Content = LocalizationService.GetString("Gamepad_RefreshBtn");
                    break;

                case VideoTabIndex:
                    RowClientRes.Title = LocalizationService.GetString("Set_ResTitle");
                    RowClientRes.Description = LocalizationService.GetString("Set_ResDesc");
                    BtnCustomRes.Content = LocalizationService.GetString("Set_CustomBtn");
                    RowClientFps.Title = LocalizationService.GetString("Set_FpsTitle");
                    BtnCustomFps.Content = LocalizationService.GetString("Set_CustomBtn");
                    RowClientBitrate.Title = LocalizationService.GetString("Set_BitrateTitle");
                    RowAutoBitrate.Title = LocalizationService.GetString("Set_AutoBitrate");
                    RowUnlockBitrate.Title = LocalizationService.GetString("Set_UnlockBitrate");
                    RowUnlockBitrate.Description = LocalizationService.GetString("Set_UnlockBitrateDesc");
                    RowWindowMode.Title = LocalizationService.GetString("Set_WindowMode");
                    RowDisplayMode.Title = LocalizationService.GetString("Set_DisplayMode");
                    RowDisplayMode.Description = LocalizationService.GetString("Set_DisplayModeDesc");
                    RowVsync.Title = LocalizationService.GetString("Set_Vsync");
                    RowFramePacing.Title = LocalizationService.GetString("Set_FramePacing");
                    RowFramePacing.Description = LocalizationService.GetString("Set_FramePacingDesc");
                    RowClientCodec.Title = LocalizationService.GetString("Set_Codec");
                    RowClientDecoder.Title = LocalizationService.GetString("Set_Decoder");
                    RowEncodeGpu.Title = LocalizationService.GetString("Set_EncodeGpu");
                    RowEncodeGpu.Description = LocalizationService.GetString("Set_EncodeGpuDesc");
                    RowDecodeGpu.Title = LocalizationService.GetString("Set_DecodeGpu");
                    RowDecodeGpu.Description = LocalizationService.GetString("Set_DecodeGpuDesc");
                    RowHdr.Title = LocalizationService.GetString("Set_Hdr");
                    RowHdr.Description = LocalizationService.GetString("Set_HdrDesc");
                    RowYuv444.Title = LocalizationService.GetString("Set_Yuv444");
                    RowPerfOverlay.Title = LocalizationService.GetString("Set_PerfOverlay");
                    RowOsdPositionLock.Title = LocalizationService.GetString("Session_OsdPositionLock");
                    RowOsdPositionLock.Description = LocalizationService.GetString("Set_OsdPositionLockDesc");
                    RowConnWarn.Title = LocalizationService.GetString("Set_ConnWarn");
                    RowConfWarn.Title = LocalizationService.GetString("Set_ConfWarn");

                    LocalizationService.SetComboItems(WindowModeCombo,
                        ("Set_WinFullscreen", "0"), ("Set_WinBorderless", "1"), ("Set_WinWindowed", "2"));
                    LocalizationService.SetComboItems(DisplayModeCombo,
                        ("Set_DisplayFit", "0"), ("Set_DisplayStretch", "1"), ("Set_DisplayOriginal", "2"));
                    LocalizationService.SetComboItems(ClientDecoderCombo,
                        ("Set_DecAuto", "0"), ("Set_DecHw", "1"), ("Set_DecSw", "2"));

                    ClientCodecCombo.Items.Clear();
                    ClientCodecCombo.Items.Add(new ComboBoxItem
                        { Content = LocalizationService.GetString("Host_CodecAuto"), Tag = "0" });
                    ClientCodecCombo.Items.Add(new ComboBoxItem { Content = LocalizationService.GetString("Codec_H264"), Tag = "1" });
                    ClientCodecCombo.Items.Add(new ComboBoxItem { Content = LocalizationService.GetString("Codec_HEVC"), Tag = "2" });
                    ClientCodecCombo.Items.Add(new ComboBoxItem { Content = LocalizationService.GetString("Codec_AV1"), Tag = "3" });
                    break;

                case 4:
                    RowAudioChannels.Title = LocalizationService.GetString("Set_AudioChannels");
                    RowMuteHost.Title = LocalizationService.GetString("Set_MuteHost");
                    RowMuteFocus.Title = LocalizationService.GetString("Set_MuteFocus");
                    RowBossKey.Title = LocalizationService.GetString("Set_BossKey");
                    UpdateBossKeyText();
                    RowAbsMouse.Title = LocalizationService.GetString("Set_AbsMouse");
                    RowAbsTouch.Title = LocalizationService.GetString("Set_AbsTouch");
                    RowSwapMouse.Title = LocalizationService.GetString("Set_SwapMouse");
                    RowReverseScroll.Title = LocalizationService.GetString("Set_ReverseScroll");
                    RowMultiGamepad.Title = LocalizationService.GetString("Set_MultiGamepad");
                    RowSwapFace.Title = LocalizationService.GetString("Set_SwapFace");
                    RowGamepadMouse.Title = LocalizationService.GetString("Set_GamepadMouse");
                    RowBgGamepad.Title = LocalizationService.GetString("Set_BgGamepad");

                    LocalizationService.SetComboItems(AudioChannelsCombo,
                        ("Set_AudioStereo", "0"), ("Set_Audio51", "1"), ("Set_Audio71", "2"));
                    break;

                case NetworkTabIndex:
                    RowSignalingServer.Title = LocalizationService.GetString("Set_SignalingServer");
                    RowSignalingServer.Description = LocalizationService.GetString("Set_SignalingServerDesc");
                    SignalingServerBox.PlaceholderText = OsmiumSettings.FixedSignalingServerUrl;
                    RowBypassProxy.Title = LocalizationService.GetString("Set_BypassProxy");
                    RowConnectionMode.Title = LocalizationService.GetString("Set_ConnectionMode");
                    RowConnectionMode.Description = LocalizationService.GetString("Set_ConnectionModeDesc");
                    RowAutomaticRelayFallback.Title = LocalizationService.GetString("Session_AutomaticRelayFallback");
                    RowAutomaticRelayFallback.Description = LocalizationService.GetString("Session_AutomaticRelayFallbackDesc");
                    LocalizationService.SetComboItems(ConnectionModeCombo,
                        ("Set_ConnModeAuto", "0"), ("Set_ConnModePunch", "1"), ("Set_ConnModeDirect", "2"),
                        ("Set_ConnModeRelay", "3"));
                    RowIPv6Direct.Title = LocalizationService.GetString("Set_IPv6Direct");
                    RowIPv6Direct.Description = LocalizationService.GetString("Set_IPv6DirectDesc");
                    RowConservativeNatPunch.Title = LocalizationService.GetString("Set_ConservativeNatPunch");
                    RowConservativeNatPunch.Description = LocalizationService.GetString("Set_ConservativeNatPunchDesc");
                    RowUdpPort.Title = LocalizationService.GetString("Set_UdpPort");
                    RowUdpPort.Description = LocalizationService.GetString("Set_UdpPortDesc");
                    RowPacketSize.Title = LocalizationService.GetString("Set_Mtu");
                    RowPacketSize.Description = LocalizationService.GetString("Set_MtuDesc");
                    PopulatePacketSizeCombo(App.Engine.SettingsService.Settings.PacketSize);
                    RowNetworkAdapterPolicy.Title = LocalizationService.GetString("Set_AdapterPolicy");
                    RowNetworkAdapterPolicy.Description = LocalizationService.GetString("Set_AdapterPolicyDesc");
                    LocalizationService.SetComboItems(NetworkAdapterPolicyCombo,
                        ("Set_AdapterPolicyAuto", "0"),
                        ("Set_AdapterPolicyPrefer", "1"),
                        ("Set_AdapterPolicyOnly", "2"));
                    SelectByTag(NetworkAdapterPolicyCombo, ((int)App.Engine.SettingsService.Settings.NetworkAdapterPolicy).ToString());
                    RowPreferredNetworkAdapter.Title = LocalizationService.GetString("Set_PreferredAdapter");
                    RowPreferredNetworkAdapter.Description = LocalizationService.GetString("Set_PreferredAdapterDesc");
                    PopulateNetworkAdapterCombo(App.Engine.SettingsService.Settings.PreferredNetworkAdapterId);
                    RowPreferredNetworkAdapter.Visibility = App.Engine.SettingsService.Settings.NetworkAdapterPolicy != NetworkAdapterPolicy.Auto
                        ? Visibility.Visible : Visibility.Collapsed;
                    RowEnableEncryption.Title = LocalizationService.GetString("Set_EnableEncryption");
                    RowEnableEncryption.Description = LocalizationService.GetString("Set_EnableEncryptionDesc");
                    break;

                case DevicesTabIndex:
                    RowShowSidebarDevices.Title = LocalizationService.GetString("Set_ShowSidebarDevices");
                    RowShowSidebarDevices.Description = LocalizationService.GetString("Set_ShowSidebarDevicesDesc");
                    RowShowLocalDevice.Title = LocalizationService.GetString("Set_ShowLocalDevice");
                    RowShowLocalDevice.Description = LocalizationService.GetString("Set_ShowLocalDeviceDesc");
                    RowSettingsDevicesHeader.Title = LocalizationService.GetString("Set_DevicesSectionTitle");
                    BtnRefreshSettingsDevices.Content = LocalizationService.GetString("Gamepad_RefreshBtn");
                    RowDevicesLoginPrompt.Title = LocalizationService.GetString("Set_DevicesLoginPromptTitle");
                    RowDevicesLoginPrompt.Description = LocalizationService.GetString("Set_DevicesLoginPromptDesc");
                    BtnDevicesGoLogin.Content = LocalizationService.GetString("Assist_GoLoginBtn");
                    RenderDeviceManagementPanel();
                    break;

                case 7:
                    ApplyAdvancedLocalization();
                    break;

                case SponsorTabIndex:
                    SponsorLink.Content = LocalizationService.GetString("Set_SponsorLink");
                    SponsorQrHint.Text = LocalizationService.GetString("Set_SponsorQrHint");
                    AutomationProperties.SetName(SponsorQrImage, SponsorQrHint.Text);
                    break;

                case 9:
                    AboutBrandTitleText.Text = LocalizationService.GetString("About_ProductFamily");
                    AboutOsmiumProjectText.Text = LocalizationService.GetString("About_ForkProject");
                    AboutRepoOsmiumLink.Content = LocalizationService.GetString("About_OsmiumRepository");
                    AboutUpstreamOsmiumProjectText.Text = LocalizationService.GetString("About_UpstreamProject");
                    AboutRepoUpstreamOsmiumLink.Content = LocalizationService.GetString("About_UpstreamRepository");
                    AboutOsmiumWebProjectText.Text = LocalizationService.GetString("About_WebProject");
                    AboutRepoWebLink.Content = LocalizationService.GetString("About_WebRepository");
                    AboutPlatformWebText.Text = LocalizationService.GetString("About_PlatformWeb");
                    AboutPlatformWindowsText.Text = LocalizationService.GetString("About_PlatformWindows");
                    AboutPlatformAndroidText.Text = LocalizationService.GetString("About_PlatformAndroid");
                    AboutPlatformMacText.Text = LocalizationService.GetString("About_PlatformMac");
                    var iosLabel = LocalizationService.GetString("About_PlatformIos");
                    Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(AboutPlatformIosLogo, iosLabel);
                    ToolTipService.SetToolTip(AboutPlatformIosLogo, iosLabel);
                    AboutCloudLabel.Text = LocalizationService.GetString("About_CloudProviderLabel");
                    AboutCloudLambda.Text = LocalizationService.GetString("About_CloudProviderLambda");
                    AboutCloudJoin.Text = LocalizationService.GetString("About_CloudProviderAnd");
                    AboutCloudAliyun.Text = LocalizationService.GetString("About_CloudProviderAliyun");
                    AboutFooterCopyrightText.Text = LocalizationService.GetString("About_Copyright");
                    AboutVersionText.Text = AppVersionInfo.DisplayVersion;
                    RowAboutVersion.Title = LocalizationService.GetString("About_RowVersion");
                    RowAboutBuild.Title = LocalizationService.GetString("About_RowBuild");
                    RowAboutCheckUpdate.Title = LocalizationService.GetString("About_RowCheckUpdate");
                    BtnAboutCheckUpdate.Content = LocalizationService.GetString("About_CheckUpdateBtn");
                    RowAboutErrorCodes.Title = LocalizationService.GetString("CodeRef_Title");
                    BtnAboutErrorCodes.Content = LocalizationService.GetString("CodeRef_View");
                    AboutPlatformsSupportedText.Text = LocalizationService.GetString("About_PlatformsSupported");
                    AboutPlatformLinuxText.Text = LocalizationService.GetString("About_PlatformLinuxLabel");
                    break;
            }
        }
        finally
        {
            _loading = prev;
        }
    }

    private void HostDisplayCombo_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading || App.Engine.Coordinator.IsHostSettingsLocked ||
            HostDisplayCombo.SelectedItem is not ComboBoxItem { Tag: int index }) return;
        var display = App.Engine.Displays.FirstOrDefault(d => d.Index == index);
        var s = App.Engine.SettingsService.Settings;
        s.HostDisplayIndex = display.IsPrimary != 0 ? -1 : index;
        s.HostDisplayName = display.IsPrimary != 0 ? string.Empty : display.DeviceName;
        App.Engine.SettingsService.SaveSettings();
    }

    private void CodePolicyCombo_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading || App.Engine.Coordinator.IsHostSettingsLocked ||
            CodePolicyCombo.SelectedItem is not ComboBoxItem item || !int.TryParse(item.Tag?.ToString(), out int policy)) return;
        App.Engine.SettingsService.Identity.RefreshPolicy = (AccessCodeRefreshPolicy)policy;
        App.Engine.SettingsService.SaveIdentity();
    }

    private void HostVideoSettingChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading || !CanEditHostVideo || sender is not ComboBox { SelectedItem: ComboBoxItem item }) return;
        var s = App.Engine.SettingsService.Settings;
        string? tag = item.Tag?.ToString();
        if (ReferenceEquals(sender, HostMaxResCombo))
        {
            if (tag?.Split('x') is not [var width, var height] ||
                !int.TryParse(width, out int w) || !int.TryParse(height, out int h)) return;
            s.HostMaxWidth = w;
            s.HostMaxHeight = h;
        }
        else if (!int.TryParse(tag, out int value)) return;
        else if (ReferenceEquals(sender, HostMaxFpsCombo)) s.HostMaxFps = value;
        else if (ReferenceEquals(sender, HostCodecCombo)) s.HostCodec = (VideoCodecPreference)value;
        else if (ReferenceEquals(sender, HostEncoderModeCombo)) s.HostEncoderMode = (HardwarePreference)value;
        else return;

        App.Engine.SettingsService.SaveSettings();
    }

    private void HostLimitVideoRatesSwitch_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading || !CanEditHostVideo) return;
        var settings = App.Engine.SettingsService;
        bool enabled = HostLimitVideoRatesSwitch.IsOn;
        settings.Settings.HostLimitVideoRates = enabled;
        HostVideoRateLimits.Visibility = enabled ? Visibility.Visible : Visibility.Collapsed;
        settings.SaveSettings();
    }

    private void UpdateHostDisplayBehaviorDescription() =>
        RowHostDisplayBehavior.Description = HostDisplayBehaviorCombo.SelectedIndex == (int)HostDisplayBehavior.Mirrored
            ? LocalizationService.GetString("Host_DisplayBehaviorMirroredDesc") : string.Empty;

    private void HostDisplayBehaviorCombo_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading || App.Engine.Coordinator.IsHostSettingsLocked || HostDisplayBehaviorCombo.SelectedIndex < 0)
            return;
        var settings = App.Engine.SettingsService;
        settings.Settings.HostDisplayBehavior = (HostDisplayBehavior)HostDisplayBehaviorCombo.SelectedIndex;
        UpdateHostDisplayBehaviorDescription();
        settings.SaveSettings();
    }

    private void HostBitrateSlider_ValueChanged(object sender, RangeBaseValueChangedEventArgs e)
    {
        if (_loading || HostBitrateLabel == null) return;
        HostBitrateLabel.Text = LocalizationService.Format("Settings_HostBitrateFmt", e.NewValue / 1000.0);
        if (!CanEditHostVideo) return;
        App.Engine.SettingsService.Settings.HostMaxBitrateKbps = (int)e.NewValue;
        App.Engine.SettingsService.SaveSettings();
    }

    private void HostFixedFrameRateSwitch_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading || !CanEditHostVideo) return;
        var settings = App.Engine.SettingsService;
        settings.Settings.HostFixedFrameRate = HostFixedFrameRateSwitch.IsOn;
        settings.SaveSettings();
    }

    private async void DeviceAliasBox_LostFocus(object sender, RoutedEventArgs e)
    {
        if (_loading || App.Engine.Coordinator.IsHostSettingsLocked) return;
        string name = DeviceAliasBox.Text.Trim();
        if (!string.IsNullOrEmpty(name))
        {
            App.Engine.SettingsService.Identity.DeviceName = name;
            App.Engine.SettingsService.SaveIdentity();
            App.MainWindowInstance?.ApplyLocalization();
            await App.Engine.SyncSignalingStatusAsync();
        }
    }

    private void FixedCodeSetting_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading || App.Engine.Coordinator.IsHostSettingsLocked) return;
        FixedCodeError.Visibility = Visibility.Collapsed;
        var settings = App.Engine.SettingsService;
        FixedCodeBox.IsEnabled = UseFixedCodeSwitch.IsOn;
        if (!UseFixedCodeSwitch.IsOn)
        {
            if (settings.AccessMode == HostAccessMode.Fixed) settings.SetAccessMode(HostAccessMode.Temporary);
            return;
        }
        if (!settings.SetAccessMode(HostAccessMode.Fixed)) FixedCodeBox.Focus(FocusState.Programmatic);
    }

    private void FixedCodeBox_LostFocus(object sender, RoutedEventArgs e)
    {
        if (_loading || App.Engine.Coordinator.IsHostSettingsLocked || !UseFixedCodeSwitch.IsOn) return;
        var settings = App.Engine.SettingsService;
        FixedCodeError.Visibility = Visibility.Collapsed;
        if (settings.SetAccessMode(HostAccessMode.Fixed, FixedCodeBox.Password)) return;
        FixedCodeBox.Password = settings.Identity.FixedAccessCode;
        UseFixedCodeSwitch.IsOn = settings.AccessMode == HostAccessMode.Fixed;
        ShowFixedCodeError();
    }

    private void ShowFixedCodeError()
    {
        FixedCodeError.Text = LocalizationService.GetString("Host_FixedPlaceholder");
        FixedCodeError.Visibility = Visibility.Visible;
    }

    private async void StandaloneFileTransfer_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        var settings = App.Engine.SettingsService.Settings;
        bool enabled = AllowStandaloneFileTransferSwitch.IsOn;
        if (settings.AllowStandaloneFiles == enabled) return;
        settings.StandaloneFileTransferEnabled = enabled;
        settings.StandaloneFileTransferExplicitlyEnabled = enabled;
        App.Engine.SettingsService.SaveSettings();
        await App.Engine.SyncSignalingStatusAsync();
    }

    private ShellAssistanceWindow? _hostTerminals;

    private void OpenLocalTerm_Click(object sender, RoutedEventArgs e)
    {
        if (App.Engine.Coordinator.IsHostSettingsLocked) return;
        if (_hostTerminals is { } active) { active.Activate(); return; }
        var panel = new ShellAssistanceWindow(App.Engine.Coordinator.LocalTerminalControl, "");
        _hostTerminals = panel;
        panel.Closed += (_, _) => _hostTerminals = null;
        panel.Activate();
    }

    private void TermMinutes_Changed(NumberBox sender, NumberBoxValueChangedEventArgs args)
    {
        if (_loading || App.Engine.Coordinator.IsHostSettingsLocked || !double.IsFinite(args.NewValue)) return;
        var settings = App.Engine.SettingsService.Settings;
        int minutes = Math.Clamp((int)Math.Round(args.NewValue), 1, 10080);
        if (settings.TerminalIdleMinutes == minutes) return;
        settings.TerminalIdleMinutes = minutes;
        App.Engine.SettingsService.SaveSettings();
    }

    private void HostPermissionSwitch_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading || App.Engine.Coordinator.IsHostSettingsLocked) return;
        var s = App.Engine.SettingsService.Settings;
        s.HostCaptureAudio = HostCaptureAudioSwitch.IsOn;
        bool inputChanged = s.HostAllowInputControl != HostAllowInputSwitch.IsOn;
        s.HostAllowInputControl = HostAllowInputSwitch.IsOn;
        if (inputChanged) App.Engine.Coordinator.EnforceHostPermissions();
        s.HostCaptureCursor = HostCaptureCursorSwitch.IsOn;
        s.HostWakeDisplayOnConnect = HostWakeDisplayOnConnectSwitch.IsOn;
        s.HostDisableEnergySaverDuringSession = HostDisableEnergySaverSwitch.IsOn;
        s.HostAllowPrivacyScreen = HostAllowPrivacyScreenSwitch.IsOn;
        HostAllowPrivacyScreenSwitch.IsEnabled = s.HostAllowInputControl && WindowsCompatibility.SupportsPrivacyScreen;
        s.HostAllowRemoteDriverMgmt = HostAllowDriverMgmtSwitch.IsOn;
        s.HostAllowVirtualKeyboard = HostAllowVirtualKeyboardSwitch.IsOn;
        HostAllowVirtualKeyboardSwitch.IsEnabled = s.HostAllowInputControl;
        RefreshHidMaestroSetting();
        s.HostRequireDriverConfirm = HostRequireDriverConfirmSwitch.IsOn;
        s.HostAllowFileTransfer = HostAllowFileTransferSwitch.IsOn;
        AllowStandaloneFileTransferSwitch.IsOn = s.AllowStandaloneFiles;
        bool quickLaunchChanged = s.HostAllowQuickLaunch != HostAllowQuickLaunchSwitch.IsOn;
        s.HostAllowQuickLaunch = HostAllowQuickLaunchSwitch.IsOn;
        s.HostNotifyOnConnect = HostNotifyOnConnectSwitch.IsOn;
        s.HostFlashTaskbarOnConnect = HostFlashTaskbarOnConnectSwitch.IsOn;
        s.HostLockWindowDuringRemote = HostLockWindowDuringRemoteSwitch.IsOn;
        s.HostLockScreenAfterSession = HostLockScreenAfterSessionSwitch.IsOn;
        HostRequireDriverConfirmSwitch.IsEnabled = s.HostAllowRemoteDriverMgmt;
        App.Engine.SettingsService.SaveSettings();
        if (inputChanged || quickLaunchChanged)
        {
            _ = App.Engine.SyncSignalingStatusAsync();
        }
    }

    private void HostPopupWindowSwitch_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading || App.Engine.Coordinator.IsHostSettingsLocked) return;
        var s = App.Engine.SettingsService.Settings;

        if (ReferenceEquals(sender, HostPopupWindowOnlyNonSameAccountSwitch))
        {
            bool onlyNonSame = HostPopupWindowOnlyNonSameAccountSwitch.IsOn;
            s.HostPopupWindowOnlyNonSameAccount = onlyNonSame;
            if (onlyNonSame && !s.HostPopupWindowOnConnect)
            {
                s.HostPopupWindowOnConnect = true;
                bool prev = _loading;
                _loading = true;
                try
                {
                    HostPopupWindowOnConnectSwitch.IsOn = true;
                }
                finally
                {
                    _loading = prev;
                }
            }
        }
        else
        {
            bool popup = HostPopupWindowOnConnectSwitch.IsOn;
            s.HostPopupWindowOnConnect = popup;
            if (!popup && s.HostPopupWindowOnlyNonSameAccount)
            {
                s.HostPopupWindowOnlyNonSameAccount = false;
                bool prev = _loading;
                _loading = true;
                try
                {
                    HostPopupWindowOnlyNonSameAccountSwitch.IsOn = false;
                }
                finally
                {
                    _loading = prev;
                }
            }
        }

        App.Engine.SettingsService.SaveSettings();
    }

    private void PopulateResolutionCombo(int currentW, int currentH)
    {
        if (ClientResCombo == null) return;
        var entries = new List<(int w, int h, string label)>
        {
            (1280, 720, "720p - 1280×720"),
            (1920, 1080, "1080p - 1920×1080"),
            (2560, 1440, "1440p - 2560×1440"),
            (3440, 1440, "UWQHD - 3440×1440"),
            (3840, 2160, "4K - 3840×2160"),
            (5120, 2880, "5K - 5120×2880"),
            (7680, 4320, "8K - 7680×4320")
        };

        var nativeSizes = new HashSet<(int Width, int Height)>();
        foreach (var d in App.Engine.Displays)
        {
            if (d.Width <= 0 || d.Height <= 0 || !nativeSizes.Add((d.Width, d.Height))) continue;
            if (!entries.Any(x => x.w == d.Width && x.h == d.Height))
            {
                entries.Add((d.Width, d.Height,
                    LocalizationService.Format("Set_ResNativeLabel", d.Index + 1, d.Width, d.Height)));
            }
        }

        entries = entries.OrderBy(e => (long)e.w * e.h).ToList();
        entries.Insert(0, (0, 0, LocalizationService.GetString("Set_ResAutoHost")));

        var desired = new List<(string Content, object Tag)>(entries.Count + 1);
        int matchedIdx = -1;
        for (int i = 0; i < entries.Count; i++)
        {
            var e = entries[i];
            desired.Add((NativeOptionLabel(e.label, nativeSizes.Contains((e.w, e.h))), $"{e.w}x{e.h}"));
            if (e.w == currentW && e.h == currentH)
                matchedIdx = i;
        }

        if (matchedIdx < 0)
        {
            desired.Add((LocalizationService.Format("Set_ResCustomLabel", currentW, currentH), $"{currentW}x{currentH}"));
            matchedIdx = desired.Count - 1;
        }

        SyncComboItems(ClientResCombo, desired, matchedIdx, () =>
        {
            var s = App.Engine.SettingsService.Settings;
            PopulateResolutionCombo(s.TargetWidth, s.TargetHeight);
        });
    }

    private static string NativeOptionLabel(string label, bool isNative) =>
        isNative ? LocalizationService.Format("Set_NativeOptionFmt", label) : label;

    private void PopulateFpsCombo(int currentFps)
    {
        if (ClientFpsCombo == null) return;
        var desired = new List<(string Content, object Tag)>
        {
            (LocalizationService.GetString("Set_FpsFollowHost"), OsmiumSettings.FollowHostFps.ToString())
        };
        var rates = new SortedSet<int>(OsmiumSettings.StreamFpsPresets);
        if (currentFps >= OsmiumSettings.MinStreamFps && currentFps <= OsmiumSettings.MaxStreamFps)
            rates.Add(currentFps);
        foreach (var d in App.Engine.Displays)
        {
            if (d.RefreshRate is >= 24 and <= OsmiumSettings.MaxStreamFps) rates.Add(d.RefreshRate);
        }

        string currentTag = currentFps.ToString();
        int matchedIdx = 0;
        foreach (int r in rates)
        {
            bool isNative = App.Engine.Displays.Any(d => d.RefreshRate == r);
            string tag = r.ToString();
            desired.Add((NativeOptionLabel(LocalizationService.Format("Settings_FrameRateFmt", r), isNative), tag));
            if (tag == currentTag) matchedIdx = desired.Count - 1;
        }

        SyncComboItems(ClientFpsCombo, desired, matchedIdx, () =>
            PopulateFpsCombo(App.Engine.SettingsService.Settings.Fps));
    }

    private void PopulateGpuCombos()
    {
        if (EncodeGpuCombo == null || DecodeGpuCombo == null) return;
        var s = App.Engine.SettingsService.Settings;
        PopulateSingleGpuCombo(EncodeGpuCombo, forEncode: true, s.PreferredEncoderGpuId, s.PreferredEncoderGpuName);
        PopulateSingleGpuCombo(DecodeGpuCombo, forEncode: false, s.PreferredDecoderGpuId, s.PreferredDecoderGpuName);
    }

    private void PopulateSingleGpuCombo(ComboBox combo, bool forEncode, string savedId, string savedName)
    {
        var desired = new List<(string Content, object Tag)>
        {
            (LocalizationService.GetString("Set_GpuAuto"), string.Empty)
        };

        var gpus = App.Engine.Gpus;
        var nameTotals = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        foreach (var gpu in gpus)
        {
            string n = gpu.Name;
            nameTotals[n] = nameTotals.TryGetValue(n, out int c) ? c + 1 : 1;
        }

        var nameSeen = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        string normalizedSaved = (savedId ?? string.Empty).Trim();
        int matchedIndex = 0;
        bool matchedSaved = string.IsNullOrEmpty(normalizedSaved) ||
                            string.Equals(normalizedSaved, "auto", StringComparison.OrdinalIgnoreCase);

        foreach (var gpu in gpus)
        {
            string displayName = string.IsNullOrWhiteSpace(gpu.Name) ? gpu.Id : gpu.Name;
            int seen = nameSeen.TryGetValue(gpu.Name, out int prevSeen) ? prevSeen + 1 : 1;
            nameSeen[gpu.Name] = seen;
            if (nameTotals.TryGetValue(gpu.Name, out int total) && total > 1)
            {
                displayName = $"{displayName} #{seen}";
            }

            if (forEncode && gpu.SupportsHardwareEncode == 0)
            {
                displayName += LocalizationService.GetString("Set_GpuNoHwEncodeSuffix");
            }
            else if (!forEncode && gpu.SupportsHardwareDecode == 0)
            {
                displayName += LocalizationService.GetString("Set_GpuNoHwDecodeSuffix");
            }

            desired.Add((displayName, gpu.Id));

            if (!matchedSaved && string.Equals(gpu.Id, normalizedSaved, StringComparison.OrdinalIgnoreCase))
            {
                matchedIndex = desired.Count - 1;
                matchedSaved = true;
            }
        }

        if (!matchedSaved)
        {
            string missingLabel = !string.IsNullOrWhiteSpace(savedName)
                ? LocalizationService.Format("Set_GpuUnavailableNamedFmt", savedName.Trim())
                : LocalizationService.GetString("Set_GpuUnavailableGeneric");
            desired.Add((missingLabel, normalizedSaved));
            matchedIndex = desired.Count - 1;
        }

        SyncComboItems(combo, desired, matchedIndex, PopulateGpuCombos);
    }

    private void UpdateBitrateSliderBoundsAndValue()
    {
        var s = App.Engine.SettingsService.Settings;
        ClientBitrateSlider.Maximum = s.UnlockBitrate ? 500000 : 150000;
        s.BitrateKbps = Math.Clamp(s.BitrateKbps, 500, (int)ClientBitrateSlider.Maximum);
        ClientBitrateSlider.Value = s.BitrateKbps;

        int rec = GetRecommendedClientBitrate(s);
        ClientBitrateLabel.Text = LocalizationService.Format("Settings_ClientBitrateFmt", s.BitrateKbps / 1000.0);
        ResetBitrateButton.Content = LocalizationService.Format("Set_ResetRec", $"{rec / 1000.0:F0}");
        ResetBitrateButton.Visibility = s.BitrateKbps != rec ? Visibility.Visible : Visibility.Collapsed;
    }

    private void MaybeAutoAdjustBitrate()
    {
        var s = App.Engine.SettingsService.Settings;
        if (s.AutoAdjustBitrate)
        {
            s.BitrateKbps = GetRecommendedClientBitrate(s);
        }

        bool prev = _loading;
        _loading = true;
        try
        {
            UpdateBitrateSliderBoundsAndValue();
        }
        finally
        {
            _loading = prev;
        }
    }

    private static int GetRecommendedClientBitrate(OsmiumSettings settings)
    {
        int fps = OsmiumSettings.ResolveStreamFps(settings.Fps);
        return OsmiumSettings.GetDefaultBitrateKbps(settings.TargetWidth, settings.TargetHeight, fps, settings.EnableYuv444);
    }

    private static void SelectByTag(ComboBox combo, string tagValue)
    {
        for (int i = 0; i < combo.Items.Count; i++)
        {
            if (combo.Items[i] is ComboBoxItem item && item.Tag?.ToString() == tagValue)
            {
                combo.SelectedIndex = i;
                return;
            }
        }

        if (combo.Items.Count > 0) combo.SelectedIndex = 0;
    }

    private void AboutRepoOsmiumLink_Click(object sender, RoutedEventArgs e)
        => OpenExternalUrl(AppVersionInfo.ForkRepositoryUrl);

    private void AboutRepoUpstreamOsmiumLink_Click(object sender, RoutedEventArgs e)
        => OpenExternalUrl("https://github.com/OsmiumRemote/Osmium");

    private async void BtnAboutCheckUpdate_Click(object sender, RoutedEventArgs e)
    {
        var app = App.CurrentApp;
        if (app == null) return;

        BtnAboutCheckUpdate.IsEnabled = false;
        AboutUpdateStatusText.Text = LocalizationService.GetString("About_CheckingUpdate");
        ManualUpdateResult result;
        try
        {
            result = await app.CheckForUpdateManuallyAsync();
        }
        catch
        {
            result = ManualUpdateResult.Failed;
        }

        if (result == ManualUpdateResult.HandedOff) return;
        AboutUpdateStatusText.Text = result switch
        {
            ManualUpdateResult.Busy => LocalizationService.GetString("FastUpdate_Busy"),
            ManualUpdateResult.Cancelled => string.Empty,
            ManualUpdateResult.Available => LocalizationService.GetString("About_UpdateFound"),
            ManualUpdateResult.UpToDate => LocalizationService.GetString("About_UpToDate"),
            _ => LocalizationService.GetString("About_CheckUpdateFailed")
        };
        BtnAboutCheckUpdate.IsEnabled = true;
    }

    private void AboutRepoWebLink_Click(object sender, RoutedEventArgs e)
        => OpenExternalUrl("https://github.com/OsmiumRemote/OsmiumWeb");

    private static void OpenExternalUrl(string url)
    {
        if (string.IsNullOrWhiteSpace(url)) return;
        try
        {
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo
            {
                FileName = url,
                UseShellExecute = true
            });
        }
        catch
        {
        }
    }
}
