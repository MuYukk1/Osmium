using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Osmium.App.Helpers;
using Osmium.App.Services;
using Osmium.Core.Interop;
using Osmium.Core.Models;
using Osmium.Core.Network;
using Osmium.Core.Services;

namespace Osmium.App.Views;

public sealed partial class RemoteHomePage : Page
{
    private int _wallpaperVersion;
    private bool? _appliedWallpaperDark;
    private bool? _appliedWallpaperOffline;
    private bool? _appliedWallpaperBlurred;
    private string? _appliedWallpaperIdentity;
    private bool _isControllingOverlayVisible;
    private bool _systemServiceBarDismissed;
    private Storyboard? _wallpaperFadeStoryboard;
    private Storyboard? _overlayFadeStoryboard;
    private readonly DispatcherTimer _hostDurationTimer = new();
    private readonly HeroCardShadowController _heroShadow = new();
    private DateTimeOffset? _fallbackHostStartUtc;

    public RemoteHomePage()
    {
        InitializeComponent();
        _hostDurationTimer.Interval = TimeSpan.FromSeconds(1);
        _hostDurationTimer.Tick += (_, _) => UpdateHostDurationDisplay();

        Loaded += RemoteHomePage_Loaded;
        Unloaded += RemoteHomePage_Unloaded;
        ActualThemeChanged += (_, _) =>
        {
            UpdateHeroWallpaper();
            UpdateHeroRoundedClip();
        };
        PopupCornerHelper.AttachMenuFlyout(DeviceHeaderFlyout, HostStatePill);
        PopupCornerHelper.AttachMenuFlyout(DockMoreFlyout, HeroCardClipGrid);
    }

    private bool _subscribed;
    private volatile bool _presenting;
    private int _statsQueued;

    private void OnLanguageChanged() => Dispatch(ApplyLocalization);
    private void OnHostStatusChanged() => Dispatch(UpdateHostStatusPill);
    private void OnExtendedDisplaysChanged() => Dispatch(UpdateExtendedDisplaysCard);
    private void OnSignalingChanged(SignalingConnectionState _, string detail) => OnHostStatusChanged();

    private void Dispatch(Action render)
    {
        if (!_presenting) return;
        DispatcherQueue.TryEnqueue(() =>
        {
            if (_presenting && IsLoaded) render();
        });
    }

    private void OnHostStarted(HostSessionActiveInfo info) => Dispatch(() =>
    {
        _fallbackHostStartUtc = DateTimeOffset.UtcNow;
        string peerLabel = IsSameAccountController(info)
            ? App.Engine.AccountService.ResolveAccountDeviceName(info.PeerDeviceId,
                !string.IsNullOrWhiteSpace(info.ControllerDeviceName) ? info.ControllerDeviceName : info.PeerName)
            : info.PeerName;
        ActiveHostBannerMessage.Text = $"{peerLabel} - {DeviceIdentity.FormatDeviceId(info.PeerDeviceId)}";
        UpdateHostStatusPill();
    });

    private void OnHostEnded(string _) => Dispatch(() =>
    {
        _fallbackHostStartUtc = null;
        ActiveHostBannerMessage.Text = "";
        UpdateHostStatusPill();
    });

    private void OnHostStats(OsmiumHostStats stats)
    {
        if (!_presenting || Interlocked.Exchange(ref _statsQueued, 1) != 0) return;
        if (!DispatcherQueue.TryEnqueue(() =>
        {
            Interlocked.Exchange(ref _statsQueued, 0);
            if (!_presenting || !IsLoaded || ActiveHostBanner.Visibility != Visibility.Visible) return;
            ActiveHostBannerMessage.Text =
                $"{stats.CaptureWidth}×{stats.CaptureHeight} @ {stats.Fps:F1} FPS - {stats.BitrateMbps:F2} Mbps - RTT {stats.RttMs} ms";
        })) Interlocked.Exchange(ref _statsQueued, 0);
    }

    private void OnAccountStateChanged()
        => Dispatch(() =>
        {
            UpdateDeviceHeader();
            UpdateHostControllingHeadline();
            UpdateExtendedDisplaysCard();
        });

    private void OnAccountDevicesChanged(IReadOnlyList<AccountDeviceDto> _)
        => OnAccountStateChanged();

    private void OnSystemServiceStatusChanged()
        => Dispatch(UpdateSystemServiceBar);

    private void OnMainWindowActivated(object sender, WindowActivatedEventArgs args)
    {
        if (args.WindowActivationState != WindowActivationState.Deactivated)
        {
            UpdateHeroWallpaper();
        }
    }

    private void RemoteHomePage_Loaded(object sender, RoutedEventArgs e)
    {
        if (_subscribed) return;
        _subscribed = true;
        var engine = App.Engine;
        LocalizationService.LanguageChanged += OnLanguageChanged;
        engine.Signaling.StateChanged += OnSignalingChanged;
        engine.Coordinator.HostSessionStarted += OnHostStarted;
        engine.Coordinator.HostStatsUpdated += OnHostStats;
        engine.Coordinator.HostSessionEnded += OnHostEnded;
        engine.Coordinator.HostSettingsLockChanged += OnHostStatusChanged;
        engine.Coordinator.RemoteSessionStateChanged += OnHostStatusChanged;
        engine.Coordinator.ExtendedDisplaysChanged += OnExtendedDisplaysChanged;
        App.Engine.AccountService.SessionChanged -= OnAccountStateChanged;
        App.Engine.AccountService.SessionChanged += OnAccountStateChanged;
        App.Engine.AccountService.SameAccountDevicesChanged -= OnAccountDevicesChanged;
        App.Engine.AccountService.SameAccountDevicesChanged += OnAccountDevicesChanged;
        SystemServiceHelper.StatusChanged -= OnSystemServiceStatusChanged;
        SystemServiceHelper.StatusChanged += OnSystemServiceStatusChanged;
        if (App.MainWindowInstance != null)
        {
            App.MainWindowInstance.Activated -= OnMainWindowActivated;
            App.MainWindowInstance.Activated += OnMainWindowActivated;
        }

        SetPresentationPaused(App.MainWindowInstance?.PresentationPaused == true);
    }

    internal void SetPresentationPaused(bool paused)
    {
        _presenting = !paused && _subscribed;
        if (!_presenting)
        {
            ++_wallpaperVersion;
            _hostDurationTimer.Stop();
            _wallpaperFadeStoryboard?.Stop();
            _wallpaperFadeStoryboard = null;
            _overlayFadeStoryboard?.Stop();
            _overlayFadeStoryboard = null;
            _isControllingOverlayVisible = false;
            HostControllingOverlay.Visibility = Visibility.Collapsed;
            ActiveHostBanner.Visibility = Visibility.Collapsed;
            ActiveHostBannerMessage.Text = "";
            HeroWallpaperBackImage.Source = null;
            HeroWallpaperImage.Source = null;
            _heroShadow.Release();
            return;
        }
        _fallbackHostStartUtc = App.Engine.Coordinator.HostSessionStartedAtUtc;
        UpdateHeroRoundedClip();
        ApplyLocalization();
    }

    private void RemoteHomePage_Unloaded(object sender, RoutedEventArgs e)
    {
        _subscribed = false;
        SetPresentationPaused(true);
        var engine = App.Engine;
        LocalizationService.LanguageChanged -= OnLanguageChanged;
        engine.Signaling.StateChanged -= OnSignalingChanged;
        engine.Coordinator.HostSessionStarted -= OnHostStarted;
        engine.Coordinator.HostStatsUpdated -= OnHostStats;
        engine.Coordinator.HostSessionEnded -= OnHostEnded;
        engine.Coordinator.HostSettingsLockChanged -= OnHostStatusChanged;
        engine.Coordinator.RemoteSessionStateChanged -= OnHostStatusChanged;
        engine.Coordinator.ExtendedDisplaysChanged -= OnExtendedDisplaysChanged;
        App.Engine.AccountService.SessionChanged -= OnAccountStateChanged;
        App.Engine.AccountService.SameAccountDevicesChanged -= OnAccountDevicesChanged;
        SystemServiceHelper.StatusChanged -= OnSystemServiceStatusChanged;
        if (App.MainWindowInstance != null)
        {
            App.MainWindowInstance.Activated -= OnMainWindowActivated;
        }

    }

    private void HeroCardClipGrid_SizeChanged(object sender, SizeChangedEventArgs e)
    {
        UpdateHeroRoundedClip();
    }

    private void UpdateHeroRoundedClip()
    {
        if (_presenting)
            _heroShadow.Update(HeroCardShadowHost, HeroCardClipGrid, HeroWallpaperArea, ActualTheme == ElementTheme.Dark);
    }

    private async void UpdateHeroWallpaper()
    {
        if (!_presenting || HeroWallpaperImage == null || HeroWallpaperBackImage == null) return;

        bool isDark = ActualTheme == ElementTheme.Dark;
        bool isOffline = App.Engine.Signaling.State != SignalingConnectionState.Connected;
        bool isBlurred = App.Engine.Coordinator.IsHostStreaming;
        int version = ++_wallpaperVersion;

        var (localPath, identity) = await Task.Run(() =>
        {
            string? path = WindowsWallpaperHelper.ResolveCurrentDesktopWallpaperPath();
            string id = WallpaperHelper.GetWallpaperIdentityKey(path);
            return (path, id);
        });
        if (version != _wallpaperVersion) return;

        if (_appliedWallpaperDark == isDark &&
            _appliedWallpaperOffline == isOffline &&
            _appliedWallpaperBlurred == isBlurred &&
            string.Equals(_appliedWallpaperIdentity, identity, StringComparison.Ordinal) &&
            HeroWallpaperImage.Source != null)
        {
            return;
        }

        var targetSource = await WallpaperHelper.GetHeroWallpaperVariantAsync(
            isDark,
            grayscale: isOffline,
            blur: isBlurred,
            preferSecondary: false,
            decodeWidth: 1280,
            customImagePath: localPath);
        if (version != _wallpaperVersion || targetSource == null) return;

        _appliedWallpaperDark = isDark;
        _appliedWallpaperOffline = isOffline;
        _appliedWallpaperBlurred = isBlurred;
        _appliedWallpaperIdentity = identity;

        ApplyHeroWallpaperWithTransition(targetSource);
    }

    private void ApplyHeroWallpaperWithTransition(ImageSource targetSource)
    {
        if (HeroWallpaperImage == null || HeroWallpaperBackImage == null) return;

        if (HeroWallpaperImage.Source == null)
        {
            _wallpaperFadeStoryboard?.Stop();
            HeroWallpaperBackImage.Source = null;
            HeroWallpaperBackImage.Opacity = 0;
            HeroWallpaperImage.Opacity = 0;
            HeroWallpaperImage.Source = targetSource;

            var firstFade = new Storyboard();
            var firstAnim = new DoubleAnimation
            {
                From = 0,
                To = 1.0,
                Duration = new Duration(TimeSpan.FromMilliseconds(380)),
                EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut }
            };
            Storyboard.SetTarget(firstAnim, HeroWallpaperImage);
            Storyboard.SetTargetProperty(firstAnim, "Opacity");
            firstFade.Children.Add(firstAnim);

            _wallpaperFadeStoryboard = firstFade;
            firstFade.Completed += (_, _) =>
            {
                if (!ReferenceEquals(_wallpaperFadeStoryboard, firstFade)) return;
                HeroWallpaperBackImage.Source = null;
                HeroWallpaperBackImage.Opacity = 0;
                HeroWallpaperImage.Opacity = 1.0;
                _wallpaperFadeStoryboard = null;
            };
            firstFade.Begin();
            return;
        }

        if (ReferenceEquals(HeroWallpaperImage.Source, targetSource))
        {
            return;
        }

        if (_wallpaperFadeStoryboard == null || HeroWallpaperImage.Opacity >= 0.45)
        {
            HeroWallpaperBackImage.Source = HeroWallpaperImage.Source;
        }

        HeroWallpaperBackImage.Opacity = 1.0;

        _wallpaperFadeStoryboard?.Stop();
        HeroWallpaperImage.Opacity = 0;
        HeroWallpaperImage.Source = targetSource;

        var storyboard = new Storyboard();
        var fadeAnim = new DoubleAnimation
        {
            From = 0,
            To = 1.0,
            Duration = new Duration(TimeSpan.FromMilliseconds(420)),
            EasingFunction = new CubicEase { EasingMode = EasingMode.EaseInOut }
        };
        Storyboard.SetTarget(fadeAnim, HeroWallpaperImage);
        Storyboard.SetTargetProperty(fadeAnim, "Opacity");
        storyboard.Children.Add(fadeAnim);

        _wallpaperFadeStoryboard = storyboard;
        storyboard.Completed += (_, _) =>
        {
            if (!ReferenceEquals(_wallpaperFadeStoryboard, storyboard)) return;
            HeroWallpaperBackImage.Source = null;
            HeroWallpaperBackImage.Opacity = 0;
            HeroWallpaperImage.Opacity = 1.0;
            _wallpaperFadeStoryboard = null;
        };
        storyboard.Begin();
    }

    private static bool IsSameAccountController(HostSessionActiveInfo info)
    {
        if (info.IsSameAccount) return true;
        var acc = App.Engine.AccountService;
        return acc.IsLoggedIn &&
               !string.IsNullOrWhiteSpace(info.ControllerUserId) &&
               string.Equals(info.ControllerUserId, acc.CurrentUserId, StringComparison.OrdinalIgnoreCase);
    }

    private void UpdateDeviceHeader()
    {
        var account = App.Engine.AccountService;
        DeviceNameText.Text = account.GetEffectiveLocalDeviceName();
        bool loggedIn = account.IsLoggedIn;
        var device = loggedIn ? account.FindPeerDevice(App.Engine.SettingsService.Identity.DeviceId) : null;
        DeviceAnnotationDialogHelper.ShowNote(LocalDeviceNoteText, device?.Note);
        MenuLocalDeviceAnnotationsItem.Visibility = device != null ? Visibility.Visible : Visibility.Collapsed;
        MenuLocalDeviceAnnotationsItem.IsEnabled = !account.IsLocked && !App.Engine.Coordinator.IsHostStreaming;
        MenuRenameLocalDeviceItem.Visibility = loggedIn ? Visibility.Visible : Visibility.Collapsed;
        MenuRenameLocalDeviceItem.IsEnabled = loggedIn && !App.Engine.Coordinator.IsHostStreaming;
    }

    private async void EditLocalDeviceAnnotations_Click(object sender, RoutedEventArgs e)
    {
        var account = App.Engine.AccountService;
        if (XamlRoot is { } root && account.IsLoggedIn && !account.IsLocked && !App.Engine.Coordinator.IsHostStreaming &&
            account.FindPeerDevice(App.Engine.SettingsService.Identity.DeviceId) is { } device)
            await DeviceAnnotationDialogHelper.ShowAsync(root, ActualTheme, device);
    }

    private void UpdateHostControllingHeadline()
    {
        var info = App.Engine.Coordinator.ActiveHostSessionInfo;
        if (App.Engine.Coordinator.IsHostStreaming && info != null)
        {
            bool isSameAccount = IsSameAccountController(info);
            string localName = App.Engine.AccountService.GetEffectiveLocalDeviceName();
            string who;
            string whom;
            if (isSameAccount)
            {
                string rawCtrl = !string.IsNullOrWhiteSpace(info.ControllerDeviceName)
                    ? info.ControllerDeviceName
                    : info.PeerName;
                who = App.Engine.AccountService.ResolveAccountDeviceName(info.PeerDeviceId, rawCtrl);
                whom = localName;
            }
            else
            {
                who = string.IsNullOrWhiteSpace(info.ControllerDisplayName)
                    ? info.PeerName
                    : info.ControllerDisplayName;
                whom = string.IsNullOrWhiteSpace(info.HostDisplayName) ? localName : info.HostDisplayName;
            }

            ActiveHostBannerTitle.Text = LocalizationService.Format("Session_WhoControllingWhomFmt", who, whom);
            HostControllingTitleText.Text = LocalizationService.Format("Session_ControllingOverlayFmt", who, whom);
            BlacklistHostControllerBtn.Visibility =
                App.Engine.AccountService.IsLoggedIn &&
                !string.IsNullOrWhiteSpace(info.ControllerUserId) &&
                !isSameAccount
                    ? Visibility.Visible
                    : Visibility.Collapsed;
        }
        else
        {
            ActiveHostBannerTitle.Text = LocalizationService.GetString("Title_HostStreaming");
            HostControllingTitleText.Text = LocalizationService.GetString("Home_HostControllingOverlay");
            BlacklistHostControllerBtn.Visibility = Visibility.Collapsed;
        }
    }
}
