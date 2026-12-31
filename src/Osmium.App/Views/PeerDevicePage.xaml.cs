using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Navigation;
using Osmium.App.Helpers;
using Osmium.App.Services;
using Osmium.Core.Models;
using Osmium.Core.Network;
using Windows.ApplicationModel.DataTransfer;

namespace Osmium.App.Views;

public sealed partial class PeerDevicePage : Page
{
    private string _targetDeviceId = string.Empty;
    private PeerSessionTarget? _displayedSession;
    private bool _isConnecting;
    private bool _wallpaperViewOnly;
    private bool _isPowerBusy;
    private int _wallpaperVersion;
    private bool? _appliedWallpaperDark;
    private bool? _appliedWallpaperOffline;
    private bool? _appliedWallpaperBlurred;
    private string? _appliedWallpaperIdentity;
    private bool _isControllingOverlayVisible;
    private Storyboard? _wallpaperFadeStoryboard;
    private Storyboard? _overlayFadeStoryboard;
    private readonly DispatcherTimer _durationTimer = new();
    private readonly DispatcherTimer _cooldownTimer = new();
    private readonly HeroCardShadowController _heroShadow = new();

    public PeerDevicePage()
    {
        InitializeComponent();
        _durationTimer.Interval = TimeSpan.FromSeconds(1);
        _durationTimer.Tick += (_, _) => UpdateControllingDuration();

        _cooldownTimer.Interval = TimeSpan.FromMilliseconds(200);
        _cooldownTimer.Tick += (_, _) => UpdateDockCooldownState();

        Loaded += PeerDevicePage_Loaded;
        Unloaded += PeerDevicePage_Unloaded;
        ActualThemeChanged += (_, _) =>
        {
            _ = UpdateWallpaperAsync();
            UpdateHeroRoundedClip();
        };

        PopupCornerHelper.AttachMenuFlyout(PeerHeaderFlyout, PeerStatePill);
        PopupCornerHelper.AttachMenuFlyout(DockMoreFlyout, HeroCardClipGrid);
    }

    protected override void OnNavigatedTo(NavigationEventArgs e)
    {
        base.OnNavigatedTo(e);
        if (e.Parameter is string devId && !string.IsNullOrWhiteSpace(devId))
        {
            string normalized = DeviceIdentity.NormalizeDeviceId(devId);
            if (!string.Equals(_targetDeviceId, normalized, StringComparison.OrdinalIgnoreCase))
            {
                _targetDeviceId = normalized;
                _appliedWallpaperIdentity = null;
            }
        }
    }

    private void PeerDevicePage_Loaded(object sender, RoutedEventArgs e)
    {
        LocalizationService.LanguageChanged += OnLanguageChanged;
        App.Engine.AccountService.SameAccountDevicesChanged -= OnDevicesChanged;
        App.Engine.AccountService.SameAccountDevicesChanged += OnDevicesChanged;
        App.Engine.DeviceWallpapers.WallpaperChanged -= OnDeviceWallpaperChanged;
        App.Engine.DeviceWallpapers.WallpaperChanged += OnDeviceWallpaperChanged;
        App.Engine.Coordinator.ConnectCooldownChanged -= OnCooldownChanged;
        App.Engine.Coordinator.ConnectCooldownChanged += OnCooldownChanged;
        App.Engine.Coordinator.HostSessionStarted -= OnHostSessionStarted;
        App.Engine.Coordinator.HostSessionStarted += OnHostSessionStarted;
        App.Engine.Coordinator.HostSessionEnded -= OnHostSessionEnded;
        App.Engine.Coordinator.HostSessionEnded += OnHostSessionEnded;
        App.Engine.Coordinator.ExtendedDisplaysChanged -= OnExtendedDisplaysChanged;
        App.Engine.Coordinator.ExtendedDisplaysChanged += OnExtendedDisplaysChanged;

        SetPresentationPaused(App.MainWindowInstance?.PresentationPaused == true);
    }

    private bool _presenting;

    internal void SetPresentationPaused(bool paused)
    {
        _presenting = !paused && IsLoaded;
        if (!_presenting)
        {
            ++_wallpaperVersion;
            _durationTimer.Stop();
            _cooldownTimer.Stop();
            _wallpaperFadeStoryboard?.Stop();
            _wallpaperFadeStoryboard = null;
            _overlayFadeStoryboard?.Stop();
            _overlayFadeStoryboard = null;
            _isControllingOverlayVisible = false;
            PeerControllingOverlay.Visibility = Visibility.Collapsed;
            HeroWallpaperImage.Source = null;
            HeroWallpaperBackImage.Source = null;
            _heroShadow.Release();
            return;
        }
        UpdateHeroRoundedClip();
        ApplyLocalization();
        RefreshPeerDeviceState();
    }

    private void PeerDevicePage_Unloaded(object sender, RoutedEventArgs e)
    {
        LocalizationService.LanguageChanged -= OnLanguageChanged;
        App.Engine.AccountService.SameAccountDevicesChanged -= OnDevicesChanged;
        App.Engine.DeviceWallpapers.WallpaperChanged -= OnDeviceWallpaperChanged;
        App.Engine.Coordinator.ConnectCooldownChanged -= OnCooldownChanged;
        App.Engine.Coordinator.HostSessionStarted -= OnHostSessionStarted;
        App.Engine.Coordinator.HostSessionEnded -= OnHostSessionEnded;
        App.Engine.Coordinator.ExtendedDisplaysChanged -= OnExtendedDisplaysChanged;
        SetPresentationPaused(true);
    }

    private void OnExtendedDisplaysChanged()
        => DispatcherQueue.TryEnqueue(RefreshPeerDeviceState);

    private void OnDevicesChanged(IReadOnlyList<AccountDeviceDto> _)
        => DispatcherQueue.TryEnqueue(RefreshPeerDeviceState);

    private void OnDeviceWallpaperChanged(string deviceId)
    {
        if (!string.Equals(deviceId, _targetDeviceId, StringComparison.OrdinalIgnoreCase)) return;
        DispatcherQueue.TryEnqueue(() => _ = UpdateWallpaperAsync());
    }

    private void OnHostSessionStarted(HostSessionActiveInfo _)
        => DispatcherQueue.TryEnqueue(RefreshPeerDeviceState);

    private void OnHostSessionEnded(string _)
        => DispatcherQueue.TryEnqueue(RefreshPeerDeviceState);

    private void OnCooldownChanged(int _)
        => DispatcherQueue.TryEnqueue(UpdateDockCooldownState);

    private void HeroCardClipGrid_SizeChanged(object sender, SizeChangedEventArgs e)
        => UpdateHeroRoundedClip();

    private void UpdateHeroRoundedClip()
    {
        if (_presenting)
            _heroShadow.Update(HeroCardShadowHost, HeroCardClipGrid, HeroWallpaperArea, ActualTheme == ElementTheme.Dark);
    }

    private void OnLanguageChanged() => DispatcherQueue.TryEnqueue(() =>
    {
        if (!IsLoaded) return;
        ApplyLocalization();
        RefreshPeerDeviceState();
    });

    private void ApplyLocalization()
    {
        DockFileTransferLabel.Text = LocalizationService.GetString("FileTransfer_Title");
        AutomationProperties.SetName(DockFileTransferBtn, DockFileTransferLabel.Text);
        MenuViewOnlyItem.Text = LocalizationService.GetString("Peer_ViewOnlyAction");
        MenuTerminalItem.Text = LocalizationService.GetString("Term_Title");
        MenuRenameItem.Text = LocalizationService.GetString("Set_DeviceRenameTitle");
        MenuDeviceAnnotationsItem.Text = LocalizationService.GetString("DeviceAnnotation_Edit");
        MenuCopyIdItem.Text = LocalizationService.GetString("Peer_CopyIdAction");
        MenuRefreshItem.Text = LocalizationService.GetString("Gamepad_RefreshBtn");
        MenuRemoteUpdateCheckItem.Text = FlyoutRemoteUpdateCheck.Text = LocalizationService.GetString("Peer_RemoteUpdateCheck");
        MenuRemoteUpdateItem.Text = FlyoutRemoteUpdate.Text = LocalizationService.GetString("Peer_RemoteUpdateInstall");

        BannerDisconnectBtn.Content = LocalizationService.GetString("Home_DisconnectBtn");
        BannerDisconnectDisplayBtn.Content = LocalizationService.GetString("ExtDisplay_DisconnectAction");
        MenuBlacklistControllerItem.Text = LocalizationService.GetString("Peer_BlockControllerMenu");

        DockViewOnlyLabel.Text = LocalizationService.GetString("Peer_ViewOnlyAction");
        AutomationProperties.SetName(DockViewOnlyBtn, DockViewOnlyLabel.Text);
        DockWakeLabel.Text = LocalizationService.GetString("Power_ActionWake");
        DockRestartLabel.Text = LocalizationService.GetString("Power_ActionRestart");
        DockShutdownLabel.Text = LocalizationService.GetString("Power_ActionShutdown");

        FlyoutRenameDevice.Text = LocalizationService.GetString("Set_DeviceRenameTitle");
        FlyoutCopyId.Text = LocalizationService.GetString("Peer_CopyIdAction");
        FlyoutRefresh.Text = LocalizationService.GetString("Gamepad_RefreshBtn");
        FlyoutManageDevices.Text = LocalizationService.GetString("Acc_TabDevices");

        MetaOsLabel.Text = LocalizationService.GetString("Peer_MetaOs");
        MetaIpLabel.Text = LocalizationService.GetString("Peer_MetaIp");
        MetaActiveLabel.Text = LocalizationService.GetString("Peer_MetaLastActive");

        UpdateDockCooldownState();
    }

    private void WallpaperConnectBtn_PointerEntered(object sender, PointerRoutedEventArgs e)
    {
        if (WallpaperConnectBtn.IsEnabled) SetWallpaperHover(true);
    }

    private void WallpaperConnectBtn_PointerExited(object sender, PointerRoutedEventArgs e)
        => SetWallpaperHover(false);

    private void WallpaperConnectBtn_IsEnabledChanged(object sender, DependencyPropertyChangedEventArgs e)
    {
        if (e.NewValue is false && WallpaperConnectPrompt != null)
            SetWallpaperHover(false);
    }

    private void SetWallpaperHover(bool hovered)
    {
        WallpaperConnectPrompt.Opacity = hovered ? 1 : 0;
        WallpaperStatusLayer.Opacity = hovered ? 0 : 1;
    }

    private void UpdateDockCooldownState()
    {
        if (!_presenting) return;
        if (!IsLoaded) return;
        var dev = App.Engine.AccountService.FindPeerDevice(_targetDeviceId);
        // Being controlled by someone else no longer blocks outgoing control (issue #28), but a
        // device that already has its own session window should not be opened twice.
        bool alreadyControlling = App.Engine.Coordinator.IsControllingDevice(_targetDeviceId);
        int remMs = alreadyControlling ? 0 : App.Engine.Coordinator.RemainingConnectCooldownMs;
        bool canConnect = !alreadyControlling && remMs <= 0 && !_isConnecting &&
                          dev is { IsComputerDevice: true, IsOnline: true, AllowRemote: true };
        if (remMs > 0)
        {
            int secs = Math.Max(1, (int)Math.Ceiling(remMs / 1000.0));
            MenuConnectItem.Text = LocalizationService.Format("Assist_ConnectCooldownFmt", secs);
            if (!_cooldownTimer.IsEnabled) _cooldownTimer.Start();
        }
        else
        {
            MenuConnectItem.Text = LocalizationService.GetString("Peer_ConnectAction");
            if (_cooldownTimer.IsEnabled) _cooldownTimer.Stop();
        }

        _wallpaperViewOnly = dev is { IsOnline: true, AllowRemote: true, AllowInput: false };
        WallpaperConnectLabel.Text = LocalizationService.GetString(
            _wallpaperViewOnly ? "Peer_StartViewingAction" : "Peer_StartControlAction");
        AutomationProperties.SetName(WallpaperConnectBtn, WallpaperConnectLabel.Text);
        string? hint = _wallpaperViewOnly ? LocalizationService.GetString("Peer_InputUnavailableHint") : null;
        ToolTipService.SetToolTip(MenuConnectItem, hint);
        ToolTipService.SetToolTip(WallpaperConnectBtn, hint);
        AutomationProperties.SetHelpText(MenuConnectItem, hint ?? string.Empty);
        AutomationProperties.SetHelpText(WallpaperConnectBtn, hint ?? string.Empty);
        WallpaperConnectBtn.IsEnabled = canConnect;
        DockViewOnlyBtn.IsEnabled = canConnect;
        MenuConnectItem.IsEnabled = MenuTerminalItem.IsEnabled = canConnect && !_wallpaperViewOnly;
        MenuViewOnlyItem.IsEnabled = canConnect;
    }

    private static bool IsSelfAccountController(AccountDeviceDto dev)
    {
        string currentUid = App.Engine.AccountService.CurrentUserId;
        return !string.IsNullOrWhiteSpace(dev.ControllerUserId) &&
               !string.IsNullOrWhiteSpace(currentUid) &&
               string.Equals(dev.ControllerUserId, currentUid, StringComparison.OrdinalIgnoreCase);
    }

    internal void RefreshPeerDeviceState()
    {
        if (!_presenting || !IsLoaded) return;
        var dev = App.Engine.AccountService.FindPeerDevice(_targetDeviceId);
        UpdateRemoteUpdateMenu(dev);
        DeviceAnnotationDialogHelper.ShowNote(DeviceNoteText, dev?.Note);
        MenuDeviceAnnotationsItem.IsEnabled = dev != null && App.Engine.AccountService.IsLoggedIn &&
            !App.Engine.AccountService.IsLocked && !App.Engine.Coordinator.IsHostStreaming;
        bool showFileTransfer = dev?.IsComputerDevice == true;
        ColDockFileTransfer.Width = showFileTransfer ? new GridLength(1, GridUnitType.Star) : new GridLength(0);
        DockFileTransferBtn.Visibility = showFileTransfer ? Visibility.Visible : Visibility.Collapsed;
        DockFileTransferDivider.Visibility = DockFileTransferBtn.Visibility;
        DockFileTransferBtn.IsEnabled = dev?.IsOnline == true;
        _displayedSession = PeerSessionTarget.From(dev);
        BannerDisconnectBtn.Visibility = CanDisconnectPeer() ? Visibility.Visible : Visibility.Collapsed;
        MenuBlacklistControllerItem.Visibility = CanBlacklistController(dev) ? Visibility.Visible : Visibility.Collapsed;
        bool hostStreaming = App.Engine.Coordinator.IsHostStreaming;
        if (dev == null)
        {
            PeerDeviceNameText.Text = DeviceIdentity.FormatDeviceId(_targetDeviceId);
            PeerDeviceIdText.Text = string.Empty;
            SetPillState(online: false, streaming: false);
            ActivePeerBanner.Visibility = Visibility.Collapsed;
            ActivePeerBanner.IsExpanded = false;
            UpdateDockPowerState(null);
            MenuRenameItem.IsEnabled = false;
            FlyoutRenameDevice.IsEnabled = false;
            UpdatePeerControllingOverlay(false);
            UpdateDockCooldownState();
            _ = UpdateWallpaperAsync();
            return;
        }

        PeerDeviceNameText.Text = dev.DeviceName;
        PeerDeviceIdText.Text = dev.FormattedDeviceId;
        MetaOsValue.Text = dev.OsVersion;
        MetaIpValue.Text = string.IsNullOrWhiteSpace(dev.LastIp) ? "-" : dev.LastIp;
        MetaActiveValue.Text = dev.LastActiveText;

        MenuRenameItem.IsEnabled = !hostStreaming;
        FlyoutRenameDevice.IsEnabled = !hostStreaming;

        string? localBadge = App.LocalSessionBadge(dev);
        SetPillState(dev.IsOnline, dev.IsBeingControlled, localBadge);

        var activeExt = App.Engine.Coordinator.FindExtendedDisplayByDevice(_targetDeviceId);
        bool isMobilePeer = !dev.IsComputerDevice;
        bool canActAsExtDisplay = activeExt != null || P2PCoordinator.CanInviteAsExtendedDisplay(dev);
        bool showExtDisplayDock = canActAsExtDisplay && isMobilePeer;

        ColDockViewOnly.Width = isMobilePeer ? new GridLength(0) : new GridLength(1, GridUnitType.Star);
        DockViewOnlyBtn.Visibility = isMobilePeer ? Visibility.Collapsed : Visibility.Visible;
        MenuConnectItem.Visibility = isMobilePeer ? Visibility.Collapsed : Visibility.Visible;
        MenuViewOnlyItem.Visibility = isMobilePeer ? Visibility.Collapsed : Visibility.Visible;

        ColDockExtDisplay.Width = showExtDisplayDock ? new GridLength(1, GridUnitType.Star) : new GridLength(0);
        DockExtendedDisplayBtn.Visibility = showExtDisplayDock ? Visibility.Visible : Visibility.Collapsed;
        DockExtDisplayDivider.Visibility = showExtDisplayDock ? Visibility.Visible : Visibility.Collapsed;
        MenuExtendedDisplayItem.Visibility = canActAsExtDisplay ? Visibility.Visible : Visibility.Collapsed;

        string extActionText = activeExt != null
            ? LocalizationService.GetString("ExtDisplay_DisconnectAction")
            : LocalizationService.GetString("ExtDisplay_UseAsAction");
        DockExtendedDisplayLabel.Text = extActionText;
        MenuExtendedDisplayItem.Text = extActionText;
        bool canToggleExt = canActAsExtDisplay && !_isConnecting && (activeExt != null || dev.IsOnline);
        DockExtendedDisplayBtn.IsEnabled = canToggleExt;
        MenuExtendedDisplayItem.IsEnabled = canToggleExt;

        bool isSelfAccount = IsSelfAccountController(dev);
        bool showControl = dev.IsBeingControlled && localBadge != "Peer_ViewOnlyAction";
        var bannerDisplay = dev.IsBeingControlled ? null : activeExt;
        BannerDisconnectDisplayBtn.Visibility = bannerDisplay != null ? Visibility.Visible : Visibility.Collapsed;
        if (bannerDisplay != null)
        {
            ActivePeerBannerTitle.Text = LocalizationService.Format(
                "ExtDisplay_ActiveBannerTitleFmt",
                bannerDisplay.Width,
                bannerDisplay.Height,
                bannerDisplay.RefreshRate);
            ActivePeerBannerMessage.Text = LocalizationService.Format(
                "ExtDisplay_ActiveBannerDescFmt",
                string.IsNullOrWhiteSpace(bannerDisplay.DeviceName) ? LocalizationService.Format("ExtDisplay_NumberFmt", bannerDisplay.DisplayIndex + 1) : bannerDisplay.DeviceName);
            if (ActivePeerBanner.Visibility != Visibility.Visible)
            {
                ActivePeerBanner.IsExpanded = false;
                ActivePeerBanner.Visibility = Visibility.Visible;
            }

            PeerControllingTitleText.Text = ActivePeerBannerTitle.Text;
        }
        else if (showControl)
        {
            string who;
            string whom;
            if (isSelfAccount)
            {
                who = App.Engine.AccountService.ResolveAccountDeviceName(
                    dev.ControllerDeviceId,
                    !string.IsNullOrWhiteSpace(dev.ControllerDeviceName)
                        ? dev.ControllerDeviceName
                        : DeviceIdentity.FormatDeviceId(dev.ControllerDeviceId ?? string.Empty));
                whom = dev.DeviceName;
            }
            else
            {
                who = !string.IsNullOrWhiteSpace(dev.ControllerUserName)
                    ? dev.ControllerUserName
                    : (!string.IsNullOrWhiteSpace(dev.ControllerDeviceName)
                        ? dev.ControllerDeviceName
                        : LocalizationService.GetString("Acc_DefaultUser"));
                whom = !string.IsNullOrWhiteSpace(dev.HostDisplayName)
                    ? dev.HostDisplayName
                    : dev.DeviceName;
            }

            ActivePeerBannerTitle.Text = LocalizationService.Format("Session_WhoControllingWhomFmt", who, whom);
            ActivePeerBannerMessage.Text = !string.IsNullOrWhiteSpace(dev.ControllerDeviceId)
                ? DeviceIdentity.FormatDeviceId(dev.ControllerDeviceId)
                : dev.DeviceName;
            if (ActivePeerBanner.Visibility != Visibility.Visible)
            {
                ActivePeerBanner.IsExpanded = false;
                ActivePeerBanner.Visibility = Visibility.Visible;
            }

            PeerControllingTitleText.Text = LocalizationService.Format("Session_ControllingOverlayFmt", who, whom);
        }
        else
        {
            ActivePeerBanner.Visibility = Visibility.Collapsed;
            ActivePeerBanner.IsExpanded = false;
        }

        UpdateDockPowerState(dev);
        UpdatePeerControllingOverlay(showControl);
        UpdateDockCooldownState();
        _ = UpdateWallpaperAsync();
    }

    private void FileTransfer_Click(object sender, RoutedEventArgs e) =>
        App.MainWindowInstance?.NavigateToFileTransfer(_targetDeviceId);

    private void UpdateDockPowerState(AccountDeviceDto? dev)
    {
        if (DockWakeBtn == null || DockRestartBtn == null || DockShutdownBtn == null) return;

        bool supportsPower = dev != null && dev.IsComputerDevice && dev.AllowRemotePower;
        bool showWake = supportsPower && !dev!.IsOnline;
        bool showOnlinePower = supportsPower && dev!.IsOnline;

        DockWakeBtn.Visibility = showWake ? Visibility.Visible : Visibility.Collapsed;
        DockWakeDivider.Visibility = showWake ? Visibility.Visible : Visibility.Collapsed;
        ColDockWake.Width = showWake ? new GridLength(1, GridUnitType.Star) : new GridLength(0);

        DockRestartBtn.Visibility = showOnlinePower ? Visibility.Visible : Visibility.Collapsed;
        DockRestartDivider.Visibility = showOnlinePower ? Visibility.Visible : Visibility.Collapsed;
        ColDockRestart.Width = showOnlinePower ? new GridLength(1, GridUnitType.Star) : new GridLength(0);

        DockShutdownBtn.Visibility = showOnlinePower ? Visibility.Visible : Visibility.Collapsed;
        DockShutdownDivider.Visibility = showOnlinePower ? Visibility.Visible : Visibility.Collapsed;
        ColDockShutdown.Width = showOnlinePower ? new GridLength(1, GridUnitType.Star) : new GridLength(0);

        if (!supportsPower || dev == null) return;

        bool hostStreaming = App.Engine.Coordinator.IsHostStreaming;
        bool profileComplete = App.Engine.AccountService.IsProfileComplete;
        bool canControl = !hostStreaming && App.Engine.AccountService.IsLoggedIn && profileComplete && !_isPowerBusy;
        bool hasMacs = dev.WolMacs.Count > 0;

        DockWakeBtn.IsEnabled = canControl && hasMacs;
        DockRestartBtn.IsEnabled = canControl;
        DockShutdownBtn.IsEnabled = canControl;

        string? wakeTip = !profileComplete
            ? LocalizationService.GetString("Power_ProfileIncompleteHint")
            : (!hasMacs ? LocalizationService.GetString("Power_TargetNoMacHint") : null);
        string? onlineTip = !profileComplete
            ? LocalizationService.GetString("Power_ProfileIncompleteHint")
            : null;
        ToolTipService.SetToolTip(DockWakeBtn, wakeTip);
        ToolTipService.SetToolTip(DockRestartBtn, onlineTip);
        ToolTipService.SetToolTip(DockShutdownBtn, onlineTip);
    }

    private void UpdatePeerControllingOverlay(bool streaming)
    {
        if (PeerControllingOverlay == null) return;

        if (streaming)
        {
            UpdateControllingDuration();
            if (!_durationTimer.IsEnabled)
            {
                _durationTimer.Start();
            }

            if (_isControllingOverlayVisible && PeerControllingOverlay.Visibility == Visibility.Visible)
            {
                return;
            }
        }
        else
        {
            _durationTimer.Stop();
            if (!_isControllingOverlayVisible && PeerControllingOverlay.Visibility == Visibility.Collapsed)
            {
                return;
            }
        }

        _isControllingOverlayVisible = streaming;
        _overlayFadeStoryboard?.Stop();
        if (streaming)
        {
            PeerControllingOverlay.Visibility = Visibility.Visible;
        }

        double targetOpacity = streaming ? 1.0 : 0.0;
        var sb = new Storyboard();
        var fadeAnim = new DoubleAnimation
        {
            To = targetOpacity,
            Duration = new Duration(TimeSpan.FromMilliseconds(streaming ? 280 : 220)),
            EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut }
        };
        Storyboard.SetTarget(fadeAnim, PeerControllingOverlay);
        Storyboard.SetTargetProperty(fadeAnim, "Opacity");
        sb.Children.Add(fadeAnim);

        _overlayFadeStoryboard = sb;
        sb.Completed += (_, _) =>
        {
            if (!ReferenceEquals(_overlayFadeStoryboard, sb)) return;
            PeerControllingOverlay.Opacity = targetOpacity;
            if (!streaming)
            {
                PeerControllingOverlay.Visibility = Visibility.Collapsed;
            }

            _overlayFadeStoryboard = null;
        };
        sb.Begin();
    }

    private void SetPillState(bool online, bool streaming, string? localBadge = null)
    {
        string bgKey, fgKey, textKey;
        if (localBadge != null)
        {
            bgKey = "OsmiumBadgeInfoBg";
            fgKey = "OsmiumBadgeInfoFg";
            textKey = localBadge;
        }
        else if (streaming)
        {
            bgKey = "OsmiumBadgeDangerBg";
            fgKey = "OsmiumBadgeDangerFg";
            textKey = "Status_Streaming";
        }
        else if (online)
        {
            bgKey = "OsmiumBadgeSuccessBg";
            fgKey = "OsmiumBadgeSuccessFg";
            textKey = "Status_Online";
        }
        else
        {
            bgKey = "OsmiumBadgeNeutralBg";
            fgKey = "OsmiumBadgeNeutralFg";
            textKey = "Status_Offline";
        }

        if (Application.Current.Resources[bgKey] is Brush bg) PeerStatePill.Background = bg;
        if (Application.Current.Resources[fgKey] is Brush fg) PeerStatePillText.Foreground = fg;
        PeerStatePillText.Text = LocalizationService.GetString(textKey);
    }

    private void UpdateControllingDuration()
    {
        var dev = App.Engine.AccountService.FindPeerDevice(_targetDeviceId);
        if (dev == null || !dev.IsBeingControlled) return;

        DateTimeOffset startUtc = dev.SessionStartedAt > 0
            ? DateTimeOffset.FromUnixTimeMilliseconds(dev.SessionStartedAt)
            : DateTimeOffset.UtcNow;
        TimeSpan elapsed = DateTimeOffset.UtcNow - startUtc;
        if (elapsed < TimeSpan.Zero) elapsed = TimeSpan.Zero;

        PeerControllingDurationText.Text = elapsed.TotalHours >= 1.0
            ? $"{(int)elapsed.TotalHours:D2}:{elapsed.Minutes:D2}:{elapsed.Seconds:D2}"
            : $"{elapsed.Minutes:D2}:{elapsed.Seconds:D2}";
    }
}
