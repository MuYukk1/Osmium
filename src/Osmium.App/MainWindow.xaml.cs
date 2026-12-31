using System.Runtime.InteropServices;
using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Osmium.App.Controls;
using Osmium.App.Helpers;
using Osmium.App.Services;
using Osmium.App.Views;
using Osmium.Core.Models;
using Osmium.Core.Network;
using Osmium.Core.Services;
using Windows.UI.ViewManagement;

namespace Osmium.App;

public sealed partial class MainWindow : Window
{
    private string? _pendingSettingsTab;
    private string? _pendingAccountTab;
    private IntPtr _hwnd;
    private AppWindow? _appWindow;
    private TrayIconHelper? _trayIcon;
    private TaskbarFlashHelper? _taskbarFlasher;
    private bool _forceExit;
    private bool _isHiddenInTray;
    internal bool PresentationPaused { get; private set; }
    private bool _isRemoteWindowLocked;
    private bool _remoteLockDisconnecting;
    private HostSessionActiveInfo? _remoteLockSessionInfo;
    private DateTimeOffset _remoteLockStartedAtUtc;
    private DispatcherTimer? _remoteLockTimer;
    private string? _sidebarLocalMenuDeviceId;
    private readonly Dictionary<string, NavigationViewItem> _peerDeviceNavItems = new(StringComparer.Ordinal);

    public event Action? AutoStartChangedFromTray;

    public MainWindow()
    {
        InitializeComponent();

        try
        {
            SystemBackdrop = new MicaBackdrop();
        }
        catch
        {
            RootShellGrid.Background = (Brush)Application.Current.Resources["ApplicationPageBackgroundThemeBrush"];
        }

        ImmersiveWindowHelper.SetCustomTitleBar(this, AppTitleBar);
        if (!ExtendsContentIntoTitleBar)
        {
            AppTitleBar.Visibility = Visibility.Collapsed;
            TitleBarRow.Height = new GridLength(0);
        }
        ImmersiveWindowHelper.EnsureTopInsetFixAttached(this);

        Activated += (_, args) =>
        {
            ImmersiveWindowHelper.SyncContentBridges(this);
            if (args.WindowActivationState != WindowActivationState.Deactivated)
            {
                _taskbarFlasher?.NotifyWindowActivated(
                    _hwnd,
                    isPointerActivated: args.WindowActivationState == WindowActivationState.PointerActivated);
            }
        };
        SizeChanged += (_, _) => ImmersiveWindowHelper.SyncContentBridges(this);
        RootShellGrid.ActualThemeChanged += (_, _) =>
        {
            ImmersiveWindowHelper.ApplyImmersiveFrame(this, RootShellGrid.ActualTheme == ElementTheme.Dark);
            if (_background != null) ShellBackgroundImage.Opacity = BackgroundOpacity();
        };
        RootShellGrid.Loaded += RestoreBackground;
        RootShellGrid.AddHandler(
            UIElement.PointerPressedEvent,
            new Microsoft.UI.Xaml.Input.PointerEventHandler((_, _) => _taskbarFlasher?.Clear(_hwnd)),
            handledEventsToo: true);

        _taskbarFlasher = new TaskbarFlashHelper();
        ConfigureWindowIconAndSize();
        ApplyTheme(App.Engine.SettingsService.Settings.UiTheme);
        ApplyLocalization();
        PopupCornerHelper.Install(this, RootShellGrid);
        ContentFrame.Navigated += (_, _) =>
            DispatcherQueue.TryEnqueue(() => PopupCornerHelper.AttachToTree(ContentFrame));

        App.Engine.Coordinator.ConfirmIncomingConnectionAsync = ConfirmIncomingConnectionOnUiAsync;
        App.Engine.Coordinator.ConfirmDriverActionAsync = ConfirmDriverActionOnUiAsync;
        App.Engine.Coordinator.ConfirmPortMappingAsync = ConfirmPortMappingOnUiAsync;
        App.Engine.Coordinator.ConfirmShellAsync = ConfirmShellOnUiAsync;
        App.Engine.Coordinator.RequestAdminTerminalAsync = RequestAdminTerminalOnUiAsync;
        App.Engine.Coordinator.HostSessionStarted += info =>
            DispatcherQueue.TryEnqueue(() => OnHostSessionStarted(info));
        App.Engine.Coordinator.HostSessionEnded += _ => DispatcherQueue.TryEnqueue(OnHostSessionEnded);
        App.Engine.Coordinator.HostCleanupDeferred += () => DispatcherQueue.TryEnqueue(() =>
            ShowHostNotification(HostConnectionNotification.GetCleanupMessage()));
        App.Engine.QuickLaunch.AppLaunchedOnHost += args =>
            DispatcherQueue.TryEnqueue(() => OnQuickLaunchAppStartedOnHost(args));
        App.Engine.AccountService.SessionChanged += () => DispatcherQueue.TryEnqueue(() =>
        {
            ApplyLocalization();
            SyncSameAccountPeerNavItems();
        });
        App.Engine.AccountService.SameAccountDevicesChanged += _ =>
            DispatcherQueue.TryEnqueue(SyncSameAccountPeerNavItems);
        App.Engine.AccountService.MailDeliveryRejected += OnMailDeliveryRejected;
        App.Engine.Signaling.StateChanged += OnDevicePresenceChanged;
        Closed += (_, _) => App.Engine.Signaling.StateChanged -= OnDevicePresenceChanged;
        LocalizationService.LanguageChanged += () => DispatcherQueue.TryEnqueue(() =>
        {
            ApplyLocalization();
            UpdateTrayTooltip();
        });
        Closed += (_, _) =>
        {
            App.Engine.AccountService.MailDeliveryRejected -= OnMailDeliveryRejected;
            if (_appWindow != null) _appWindow.Changed -= MainWindow_AppWindowChanged;
            SetPresentationPaused(true);
            ReleaseBackground();
            (LaunchSplashHost.Child as LaunchSplashControl)?.Dismiss();
            StopSidebarTransition();
            StopLanNavigation();
            _remoteLockTimer?.Stop();
            _remoteLockTimer = null;
            ImmersiveWindowHelper.SetCloseAndMinimizeBlocked(this, false);
            _taskbarFlasher?.Dispose();
            _taskbarFlasher = null;
            _trayIcon?.Dispose();
            _trayIcon = null;
        };

        NavView.SelectedItem = GetDefaultDeviceNavItem();
        InitializeLanNavigation();
    }

    internal void ShowLaunchSplash()
    {
        if (!new UISettings().AnimationsEnabled) return;

        CrashReports.TrackView(typeof(LaunchSplashControl), CrashUiAction.LoadingSplash);
        try
        {
            var splash = new LaunchSplashControl();
            splash.Completed += LaunchSplash_Completed;
            LaunchSplashHost.Child = splash;
        }
        catch (Exception error) when (WindowManagerHelper.IsMissingResource(error))
        {
            LaunchSplashHost.Child = null;
            WindowManagerHelper.ReportResourceFailure(typeof(LaunchSplashControl), error);
        }
    }

    private void LaunchSplash_Completed(object? sender, EventArgs e)
    {
        if (sender is LaunchSplashControl splash)
        {
            splash.Completed -= LaunchSplash_Completed;
            LaunchSplashHost.Child = null;
            if (_background != null) RenderBackground();
        }
    }

    private NavigationViewItem GetDefaultDeviceNavItem()
    {
        if (NavView?.MenuItems != null && !NavView.MenuItems.Contains(NavOverviewItem))
        {
            foreach (object item in NavView.MenuItems)
            {
                if (item is NavigationViewItem navItem &&
                    navItem.Tag is string tag &&
                    tag.StartsWith("PeerDevice:", StringComparison.Ordinal))
                {
                    return navItem;
                }
            }
        }

        return NavOverviewItem;
    }

    public bool IsDarkThemeActive => RootShellGrid.ActualTheme == ElementTheme.Dark;

    public void ApplyTheme(AppThemePreference preference)
    {
        RootShellGrid.RequestedTheme = preference switch
        {
            AppThemePreference.Light => ElementTheme.Light,
            AppThemePreference.Dark => ElementTheme.Dark,
            _ => ElementTheme.Default
        };

        bool isDark = preference == AppThemePreference.Dark ||
                      (preference == AppThemePreference.System &&
                       Application.Current.RequestedTheme == ApplicationTheme.Dark);

        ImmersiveWindowHelper.ApplyImmersiveFrame(this, isDark);
    }

    public void ApplyLocalization()
    {
        AppNameText.Text = Title = LocalizationService.GetString("App_Name");
        NavHeaderThisDevice.Content = LocalizationService.GetString("Nav_SectionThisDevice");
        NavHeaderRemote.Content = LocalizationService.GetString("Nav_SectionRemoteAssist");
        NavFeedbackText.Text = LocalizationService.GetString("Feedback_Title");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(NavFeedbackItem, NavFeedbackText.Text);
        ToolTipService.SetToolTip(NavFeedbackItem, NavFeedbackText.Text);
        NavSuggestionText.Text = LocalizationService.GetString("Feedback_Suggest");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(NavSuggestionItem, NavSuggestionText.Text);
        ToolTipService.SetToolTip(NavSuggestionItem, NavSuggestionText.Text);
        NavMessageCenterText.Text = LocalizationService.GetString("MessageCenter_Title");
        UpdateMessageCenterBadge();

        NavRemoteConnectText.SetShortcutName(LocalizationService.GetString("Nav_ConnectWorkspace"));
        NavQuickLaunchText.SetShortcutName(LocalizationService.GetString("Nav_QuickLaunch"));
        NavGamepadText.SetShortcutName(LocalizationService.GetString("Nav_GamepadMapper"));
        NavPortMappingText.SetShortcutName(LocalizationService.GetString("Nav_PortMapping"));
        NavHeaderLan.Content = LocalizationService.GetString("Lan_Title");
        ApplyLanLayout();

        string accountLabel = App.Engine.AccountService.IsLoggedIn &&
                              !string.IsNullOrWhiteSpace(App.Engine.AccountService.CurrentUsername)
            ? App.Engine.AccountService.CurrentUsername
            : LocalizationService.GetString("Nav_Account");
        NavAccountText.Text = accountLabel;
        ToolTipService.SetToolTip(NavAccountItem, accountLabel);

        NavSettingsText.Text = LocalizationService.GetString("Nav_Settings");
        RemoteLockTitleText.Text = LocalizationService.GetString("RemoteLock_Title");
        RemoteLockControllerLabelText.Text = LocalizationService.GetString("RemoteLock_ControllerLabel");
        RemoteLockModeLabelText.Text = LocalizationService.GetString("RemoteLock_ModeLabel");
        RemoteLockDurationLabelText.Text = LocalizationService.GetString("RemoteLock_DurationLabel");
        BtnRemoteLockDisconnect.Content = LocalizationService.GetString("RemoteLock_DisconnectBtn");
        if (_isRemoteWindowLocked)
        {
            UpdateRemoteLockSessionDisplay();
        }

        SyncSameAccountPeerNavItems();
    }

    private void OnDevicePresenceChanged(SignalingConnectionState state, string message) =>
        DispatcherQueue.TryEnqueue(SyncSameAccountPeerNavItems);

    internal void RefreshControlStatus()
    {
        SyncSameAccountPeerNavItems();
        if (ContentFrame.Content is PeerDevicePage peer) peer.RefreshPeerDeviceState();
    }

    public void SyncSameAccountPeerNavItems()
    {
        if (NavView?.MenuItems == null) return;

        string localDisplay = App.Engine.AccountService.GetEffectiveLocalDeviceName();
        bool localOnline = App.Engine.Signaling.State == SignalingConnectionState.Connected;
        var account = App.Engine.AccountService;
        var local = account.FindPeerDevice(App.Engine.SettingsService.Identity.DeviceId);
        bool localControlled = App.Engine.Coordinator.IsHostStreaming;
        NavOverviewLabel.Update(localDisplay, localOnline, isLocal: true,
            tagColor: account.IsLoggedIn ? local?.TagColor : null, isBeingControlled: localControlled);
        string localStatus = localControlled ? "Nav_LocalControlledBadge" : localOnline ? "Status_Online" : "Status_Offline";
        ToolTipService.SetToolTip(NavOverviewItem, $"{localDisplay} - {LocalizationService.GetString(localStatus)}");

        var settings = App.Engine.SettingsService.Settings;
        var hiddenIds = settings.HiddenSidebarDeviceIds;
        string localId = DeviceIdentity.NormalizeDeviceId(App.Engine.SettingsService.Identity.DeviceId);
        string? localMenuDeviceId = App.Engine.AccountService.IsLoggedIn && localId.Length > 0 ? localId : null;
        if (_sidebarLocalMenuDeviceId != localMenuDeviceId)
        {
            _sidebarLocalMenuDeviceId = localMenuDeviceId;
            NavOverviewItem.ContextFlyout = localMenuDeviceId == null ? null : CreateDeviceSidebarMenu(localId, isLocal: true);
        }
        var peers = App.Engine.AccountService.IsLoggedIn && settings.ShowSameAccountDevicesInSidebar
            ? App.Engine.AccountService.SameAccountDevices
                .Where(d =>
                {
                    if (!d.SupportsRemoteHost || string.IsNullOrWhiteSpace(d.DeviceId)) return false;
                    string norm = DeviceIdentity.NormalizeDeviceId(d.DeviceId);
                    if (string.Equals(norm, localId, StringComparison.Ordinal)) return false;
                    return hiddenIds == null || !hiddenIds.Contains(norm);
                })
                .ToList()
            : [];

        var activeIds = new HashSet<string>(
            peers.Select(p => DeviceIdentity.NormalizeDeviceId(p.DeviceId)),
            StringComparer.Ordinal);

        bool removedSelectedPeer = false;
        foreach (string existingId in _peerDeviceNavItems.Keys.ToList())
        {
            if (!activeIds.Contains(existingId))
            {
                var itemToRemove = _peerDeviceNavItems[existingId];
                if (ReferenceEquals(NavView.SelectedItem, itemToRemove))
                {
                    removedSelectedPeer = true;
                }
                NavView.MenuItems.Remove(itemToRemove);
                _peerDeviceNavItems.Remove(existingId);
            }
        }

        string currentUserId = App.Engine.AccountService.CurrentUserId;
        foreach (var peer in peers)
        {
            string devId = DeviceIdentity.NormalizeDeviceId(peer.DeviceId);
            string baseName = string.IsNullOrWhiteSpace(peer.DeviceName)
                ? DeviceIdentity.FormatDeviceId(devId)
                : peer.DeviceName;
            string tooltipText =
                $"{baseName} - {LocalizationService.GetString(peer.IsOnline ? "Status_Online" : "Status_Offline")}";
            string? localBadge = App.LocalSessionBadge(peer);
            if (localBadge != null)
            {
                tooltipText = $"{baseName} - {LocalizationService.GetString(localBadge)}";
            }
            else if (peer.IsBeingControlled)
            {
                tooltipText = $"{baseName} - {LocalizationService.GetString("Nav_ControlledDeviceBadge")}";
                bool isSameAccountCtrl = !string.IsNullOrWhiteSpace(peer.ControllerUserId) &&
                                         string.Equals(peer.ControllerUserId, currentUserId,
                                             StringComparison.OrdinalIgnoreCase);
                string who = isSameAccountCtrl
                    ? App.Engine.AccountService.ResolveAccountDeviceName(peer.ControllerDeviceId,
                        peer.ControllerDeviceName)
                    : (!string.IsNullOrWhiteSpace(peer.ControllerUserName)
                        ? peer.ControllerUserName
                        : (peer.ControllerDeviceName ?? string.Empty));
                if (!string.IsNullOrWhiteSpace(who))
                {
                    tooltipText =
                        $"{baseName} - {LocalizationService.Format("Session_WhoControllingWhomFmt", who, baseName)}";
                }
            }

            if (_peerDeviceNavItems.TryGetValue(devId, out var existingItem))
            {
                if (existingItem.Content is DevicePresenceLabel label)
                    label.Update(baseName, peer.IsOnline, tagColor: peer.TagColor, isBeingControlled: peer.IsBeingControlled, localBadge: localBadge);

                ToolTipService.SetToolTip(existingItem, tooltipText);
            }
            else
            {
                var labelBlock = new DevicePresenceLabel();
                labelBlock.Update(baseName, peer.IsOnline, tagColor: peer.TagColor, isBeingControlled: peer.IsBeingControlled, localBadge: localBadge);

                var navItem = new NavigationViewItem
                {
                    Tag = "PeerDevice:" + devId,
                    HorizontalContentAlignment = HorizontalAlignment.Stretch,
                    Content = labelBlock,
                    ContextFlyout = CreateDeviceSidebarMenu(devId, isLocal: false)
                };
                ToolTipService.SetToolTip(navItem, tooltipText);

                int insertIdx = NavView.MenuItems.IndexOf(NavHeaderRemote);
                if (insertIdx >= 0)
                {
                    NavView.MenuItems.Insert(insertIdx, navItem);
                }
                else
                {
                    NavView.MenuItems.Add(navItem);
                }

                _peerDeviceNavItems[devId] = navItem;
            }
        }

        bool showLocalInSidebar = settings.ShowLocalDeviceInSidebar || peers.Count == 0;
        NavHeaderThisDevice.Content = LocalizationService.GetString(
            showLocalInSidebar ? "Nav_SectionThisDevice" : "Nav_SectionMyDevices");

        bool removedSelectedLocal = false;
        bool localPresent = NavView.MenuItems.Contains(NavOverviewItem);
        if (showLocalInSidebar && !localPresent)
        {
            int headerIdx = NavView.MenuItems.IndexOf(NavHeaderThisDevice);
            if (headerIdx >= 0)
            {
                NavView.MenuItems.Insert(headerIdx + 1, NavOverviewItem);
            }
            else
            {
                NavView.MenuItems.Insert(0, NavOverviewItem);
            }
        }
        else if (!showLocalInSidebar && localPresent)
        {
            removedSelectedLocal = ReferenceEquals(NavView.SelectedItem, NavOverviewItem);
            NavView.MenuItems.Remove(NavOverviewItem);
        }

        NavigationViewItem? firstPeerItem = peers.Count > 0 &&
            _peerDeviceNavItems.TryGetValue(DeviceIdentity.NormalizeDeviceId(peers[0].DeviceId), out var fp)
                ? fp
                : null;

        if (removedSelectedLocal || removedSelectedPeer)
        {
            NavView.SelectedItem = !showLocalInSidebar && firstPeerItem != null
                ? firstPeerItem
                : NavOverviewItem;
        }
    }

    private MenuFlyout CreateDeviceSidebarMenu(string deviceId, bool isLocal)
    {
        var account = App.Engine.AccountService;
        var menu = new MenuFlyout();
        var rename = new MenuFlyoutItem();
        var annotations = new MenuFlyoutItem();
        var remove = new MenuFlyoutItem();
        menu.Items.Add(rename);
        menu.Items.Add(annotations);
        menu.Items.Add(remove);

        AccountDeviceDto? FindDevice() => account.SameAccountDevices.FirstOrDefault(
            d => DeviceIdentity.NormalizeDeviceId(d.DeviceId) == deviceId);
        bool CanManage() => account.IsLoggedIn && !App.Engine.Coordinator.IsHostStreaming &&
                            RootShellGrid.XamlRoot != null;
        menu.Opening += (_, _) =>
        {
            rename.Text = LocalizationService.GetString("Set_DeviceRenameBtn");
            annotations.Text = LocalizationService.GetString("DeviceAnnotation_Edit");
            annotations.IsEnabled = CanManage() && !account.IsLocked && FindDevice() != null;
            remove.Text = LocalizationService.GetString("Acc_RemoveDeviceBtn");
            rename.IsEnabled = remove.IsEnabled = CanManage();
        };
        rename.Click += async (_, _) =>
        {
            if (!CanManage()) return;
            var device = FindDevice();
            if (device == null && isLocal)
            {
                var identity = App.Engine.SettingsService.Identity;
                var localName = string.IsNullOrWhiteSpace(identity.DeviceName) ? Environment.MachineName : identity.DeviceName;
                device = new AccountDeviceDto { DeviceId = deviceId, DeviceName = localName, RawDeviceName = localName };
            }
            if (device == null) return;
            var (updated, _) = await DeviceRenameDialogHelper.ShowAsync(RootShellGrid.XamlRoot, RootShellGrid.ActualTheme, device);
            if (updated) SyncSameAccountPeerNavItems();
        };
        annotations.Click += async (_, _) =>
        {
            if (CanManage() && !account.IsLocked && FindDevice() is { } device)
                await DeviceAnnotationDialogHelper.ShowAsync(RootShellGrid.XamlRoot, RootShellGrid.ActualTheme, device);
        };
        remove.Click += async (_, _) =>
        {
            if (!CanManage()) return;
            var device = FindDevice();
            string name = string.IsNullOrWhiteSpace(device?.DeviceName)
                ? (isLocal ? account.GetEffectiveLocalDeviceName() : DeviceIdentity.FormatDeviceId(deviceId))
                : device.DeviceName;
            var dialog = new ContentDialog
            {
                XamlRoot = RootShellGrid.XamlRoot,
                RequestedTheme = RootShellGrid.ActualTheme,
                Title = LocalizationService.GetString("Set_DeviceSignOutTitle"),
                Content = LocalizationService.Format(isLocal ? "Set_DeviceSignOutSelfBodyFmt" : "Set_DeviceSignOutBodyFmt", name),
                PrimaryButtonText = remove.Text,
                CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
                DefaultButton = ContentDialogButton.Close
            };
            if (await dialog.ShowAsync() != ContentDialogResult.Primary || !CanManage()) return;
            var result = await account.RemoveDeviceAsync(deviceId);
            if (result.Ok)
            {
                var settings = App.Engine.SettingsService;
                if (settings.Settings.HiddenSidebarDeviceIds?.Remove(deviceId) == true) settings.SaveSettings();
                SyncSameAccountPeerNavItems();
                return;
            }
            dialog.Content = account.FormatFriendlyError(result.Code, result.HttpStatusCode);
            dialog.PrimaryButtonText = string.Empty;
            await dialog.ShowAsync();
        };
        return menu;
    }

    private void ConfigureWindowIconAndSize()
    {
        try
        {
            _hwnd = WinRT.Interop.WindowNative.GetWindowHandle(this);
            var windowId = Win32Interop.GetWindowIdFromWindow(_hwnd);
            var appWindow = AppWindow.GetFromWindowId(windowId);
            _appWindow = appWindow;

            WindowManagerHelper.ResizeWithDpi(appWindow, this, 1084, 760);
            WindowManagerHelper.CenterWindowOnScreen(appWindow, 1084, 760);

            if (appWindow.Presenter is OverlappedPresenter op)
            {
                op.PreferredMinimumWidth = 860;
                op.PreferredMinimumHeight = 600;
            }

            WindowManagerHelper.TrySetAppIcon(this);

            switch (App.Engine.SettingsService.Settings.UiDisplayMode)
            {
                case UiWindowDisplayMode.Maximized:
                    if (appWindow.Presenter is OverlappedPresenter opMax) opMax.Maximize();
                    break;
                case UiWindowDisplayMode.Fullscreen:
                    appWindow.SetPresenter(AppWindowPresenterKind.FullScreen);
                    break;
            }

            appWindow.Closing += MainWindow_AppWindowClosing;
            appWindow.Changed += MainWindow_AppWindowChanged;
            EnsureTrayIcon();
            SyncTrayIconVisibility();
        }
        catch
        {
        }
    }

    private void EnsureTrayIcon()
    {
        if (_trayIcon != null) return;
        string iconPath = Path.Combine(AppContext.BaseDirectory, "Assets", "osmium.ico");
        _trayIcon = new TrayIconHelper(
            iconPath,
            onRestore: () => DispatcherQueue.TryEnqueue(RestoreFromTray),
            onToggleAutoStart: () => DispatcherQueue.TryEnqueue(async () =>
            {
                bool next = !StartupHelper.IsAutoStartEnabled();
                StartupHelper.SetAutoStartEnabled(next);
                if (!next && StartupHelper.IsServiceAutoStartEnabled())
                {
                    await StartupHelper.DisableServiceAutoStartAsync();
                }

                AutoStartChangedFromTray?.Invoke();
            }),
            onDisconnectHost: () =>
                DispatcherQueue.TryEnqueue(() => _ = Task.Run(() => App.Engine.Coordinator.StopHostSession())),
            onExit: () => DispatcherQueue.TryEnqueue(ExitFromTray),
            onSystemShutdown: ForceExit,
            getSnapshot: BuildTrayMenuSnapshot);
    }

    private TrayMenuSnapshot BuildTrayMenuSnapshot()
    {
        bool streaming = App.Engine.Coordinator.IsHostStreaming;
        return new TrayMenuSnapshot(
            OpenLabel: LocalizationService.GetString("Tray_OpenMain"),
            AutoStartLabel: LocalizationService.GetString("Tray_AutoStart"),
            AutoStartChecked: StartupHelper.IsAutoStartEnabled(),
            ShowDisconnect: streaming,
            DisconnectLabel: LocalizationService.GetString("Tray_DisconnectHost"),
            ExitLabel: LocalizationService.GetString("Tray_Exit"),
            Tooltip: BuildTrayTooltip(),
            ShowExit: !_isRemoteWindowLocked);
    }

    private static string BuildTrayTooltip()
    {
        if (!App.Engine.Coordinator.IsHostStreaming)
        {
            return LocalizationService.GetString("App_Name");
        }

        var info = App.Engine.Coordinator.ActiveHostSessionInfo;
        if (info != null && (!string.IsNullOrWhiteSpace(info.ControllerDisplayName) ||
                             !string.IsNullOrWhiteSpace(info.HostDisplayName)))
        {
            bool isSameAccount = info.IsSameAccount ||
                                 (App.Engine.AccountService.IsLoggedIn &&
                                  !string.IsNullOrWhiteSpace(info.ControllerUserId) &&
                                  string.Equals(info.ControllerUserId, App.Engine.AccountService.CurrentUserId,
                                      StringComparison.OrdinalIgnoreCase));
            string who = isSameAccount
                ? App.Engine.AccountService.ResolveAccountDeviceName(info.PeerDeviceId, info.ControllerDeviceName)
                : (string.IsNullOrWhiteSpace(info.ControllerDisplayName) ? info.PeerName : info.ControllerDisplayName);
            string whom = isSameAccount
                ? App.Engine.AccountService.GetEffectiveLocalDeviceName()
                : (string.IsNullOrWhiteSpace(info.HostDisplayName)
                    ? App.Engine.AccountService.GetEffectiveLocalDeviceName()
                    : info.HostDisplayName);
            return $"Osmium - {LocalizationService.Format("Session_WhoControllingWhomFmt", who, whom)}";
        }

        return LocalizationService.GetString("Tray_TooltipControlling");
    }

    private static bool IsSameAccountHostSession(HostSessionActiveInfo info)
    {
        return info.IsSameAccount ||
               (App.Engine.AccountService.IsLoggedIn &&
                !string.IsNullOrWhiteSpace(info.ControllerUserId) &&
                string.Equals(info.ControllerUserId, App.Engine.AccountService.CurrentUserId,
                    StringComparison.OrdinalIgnoreCase));
    }

    private static bool ShouldPopupHostWindowOnConnect(OsmiumSettings settings, HostSessionActiveInfo info)
    {
        if (!settings.HostPopupWindowOnConnect) return false;
        if (settings.HostPopupWindowOnlyNonSameAccount && IsSameAccountHostSession(info)) return false;
        return true;
    }

    private void OnHostSessionStarted(HostSessionActiveInfo info)
    {
        SyncSameAccountPeerNavItems();
        var settings = App.Engine.SettingsService.Settings;
        if (settings.HostLockWindowDuringRemote)
        {
            EnterRemoteWindowLockMode(info);
        }
        else if (!App.Engine.QuickLaunch.HasActiveSessionGuard &&
                 ShouldPopupHostWindowOnConnect(settings, info))
        {
            NavigateToLocalHome();
            RestoreFromTray();
        }

        SyncTrayIconVisibility();
        UpdateTrayTooltip();

        if (settings.HostNotifyOnConnect)
        {
            string who = HostConnectionNotification.ResolveControllerName(App.Engine, info);
            ShowHostNotification(HostConnectionNotification.GetMessage(who));
        }

        if (settings.HostFlashTaskbarOnConnect)
        {
            _taskbarFlasher?.SetSolidRed(_hwnd);
        }
    }

    private void EnterRemoteWindowLockMode(HostSessionActiveInfo info)
    {
        _isRemoteWindowLocked = true;
        _remoteLockDisconnecting = false;
        _remoteLockSessionInfo = info;
        _remoteLockStartedAtUtc = App.Engine.Coordinator.HostSessionStartedAtUtc ?? DateTimeOffset.UtcNow;

        BtnRemoteLockDisconnect.IsEnabled = true;
        AppTitleBar.Visibility = Visibility.Collapsed;
        NavView.Visibility = Visibility.Collapsed;
        RemoteLockOverlay.Visibility = Visibility.Visible;
        UpdateRemoteLockSessionDisplay();

        RestoreFromTray();

        try
        {
            if (_appWindow?.Presenter is OverlappedPresenter op)
            {
                op.IsMinimizable = false;
                op.SetBorderAndTitleBar(true, false);
            }
        }
        catch
        {
        }

        ImmersiveWindowHelper.SetCloseAndMinimizeBlocked(this, true);
        ImmersiveWindowHelper.SyncContentBridges(this);

        if (_remoteLockTimer == null)
        {
            _remoteLockTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
            _remoteLockTimer.Tick += (_, _) => UpdateRemoteLockDuration();
        }

        if (!_remoteLockTimer.IsEnabled)
        {
            _remoteLockTimer.Start();
        }
    }

    private void ExitRemoteWindowLockMode()
    {
        if (!_isRemoteWindowLocked) return;
        _isRemoteWindowLocked = false;
        _remoteLockDisconnecting = false;
        _remoteLockSessionInfo = null;
        _remoteLockTimer?.Stop();

        ImmersiveWindowHelper.SetCloseAndMinimizeBlocked(this, false);

        try
        {
            if (_appWindow?.Presenter is OverlappedPresenter op)
            {
                op.IsMinimizable = true;
                op.SetBorderAndTitleBar(true, true);
            }

            ImmersiveWindowHelper.SetCustomTitleBar(this, AppTitleBar);
            ImmersiveWindowHelper.ApplyImmersiveFrame(this, IsDarkThemeActive);
        }
        catch
        {
        }

        RemoteLockOverlay.Visibility = Visibility.Collapsed;
        AppTitleBar.Visibility = ExtendsContentIntoTitleBar ? Visibility.Visible : Visibility.Collapsed;
        NavView.Visibility = Visibility.Visible;
        BtnRemoteLockDisconnect.IsEnabled = true;
    }

    private void UpdateRemoteLockSessionDisplay()
    {
        if (_remoteLockSessionInfo is { } info)
        {
            string who = HostConnectionNotification.ResolveControllerName(App.Engine, info);
            string formattedId = DeviceIdentity.FormatDeviceId(info.PeerDeviceId);
            RemoteLockControllerValueText.Text =
                string.Equals(who, formattedId, StringComparison.Ordinal) || string.IsNullOrWhiteSpace(formattedId)
                    ? who
                    : $"{who} ({formattedId})";
        }
        else
        {
            RemoteLockControllerValueText.Text = "-";
        }

        RemoteLockModeValueText.Text = LocalizationService.GetString(
            App.Engine.Coordinator.IsHostViewOnly ? "RemoteLock_ModeViewOnly" : "RemoteLock_ModeFull");
        UpdateRemoteLockDuration();
    }

    private void UpdateRemoteLockDuration()
    {
        var elapsed = DateTimeOffset.UtcNow - _remoteLockStartedAtUtc;
        if (elapsed < TimeSpan.Zero) elapsed = TimeSpan.Zero;
        RemoteLockDurationValueText.Text = elapsed.TotalHours >= 1
            ? $"{(int)elapsed.TotalHours:D2}:{elapsed.Minutes:D2}:{elapsed.Seconds:D2}"
            : $"{elapsed.Minutes:D2}:{elapsed.Seconds:D2}";
    }

    private void BtnRemoteLockDisconnect_Click(object sender, RoutedEventArgs e)
    {
        if (_remoteLockDisconnecting) return;
        _remoteLockDisconnecting = true;
        BtnRemoteLockDisconnect.IsEnabled = false;
        _ = Task.Run(() => App.Engine.Coordinator.StopHostSession());
    }

    private void OnQuickLaunchAppStartedOnHost(Osmium.Core.Services.QuickLaunchHostStartedEventArgs args)
    {
        EnsureTrayIcon();
        string title = LocalizationService.GetString("Host_AlertQuickLaunchTitle");
        string body;
        if (args.IsLocalLaunch)
        {
            body = LocalizationService.Format("Host_AlertQuickLaunchLocalBodyFmt", args.AppName);
        }
        else
        {
            string who = App.Engine.AccountService.ResolveAccountDeviceName(
                args.RequesterDeviceId,
                DeviceIdentity.FormatDeviceId(args.RequesterDeviceId));
            body = LocalizationService.Format("Host_AlertQuickLaunchRemoteBodyFmt", who, args.AppName);
        }

        _trayIcon?.ShowNotification(title, body);
    }

    private void ShowHostNotification((string Title, string Body) message)
    {
        EnsureTrayIcon();
        bool sent = (Application.Current as App)?.TryShowHostConnectionNotification(message.Title, message.Body) ??
                    (_trayIcon?.ShowNotification(message.Title, message.Body) == true);
        if (!sent) App.Engine.Logging.Warn("Windows did not accept the host session notification.");
    }

    private void OnHostSessionEnded()
    {
        SyncSameAccountPeerNavItems();
        ExitRemoteWindowLockMode();
        _taskbarFlasher?.Clear(_hwnd);
        SyncTrayIconVisibility();
        UpdateTrayTooltip();
    }

    private void UpdateTrayTooltip()
    {
        _trayIcon?.UpdateTooltip(BuildTrayTooltip());
    }

    public void SyncTrayIconVisibility()
    {
        EnsureTrayIcon();
        var s = App.Engine.SettingsService.Settings;
        bool show = s.CloseToTray || s.HideToTrayOnMinimize || _isHiddenInTray ||
                    App.Engine.Coordinator.IsHostStreaming;
        _trayIcon?.SetVisible(show, BuildTrayTooltip());
    }

    private void SetPresentationPaused(bool paused)
    {
        if (PresentationPaused == paused) return;
        PresentationPaused = paused;
        if (paused)
        {
            StopSidebarTransition();
            _backgroundTransition?.Stop();
            _backgroundTransition = null;
            ShellBackgroundPrevious.Source = null;
            ShellBackgroundImage.Source = null;
        }
        else if (LaunchSplashHost.Child == null && _background != null)
        {
            ShellBackgroundImage.Source = _background.Bitmap;
            ShellBackgroundImage.Opacity = BackgroundOpacity();
        }

        if (ContentFrame.Content is AccountPage account) account.SetPresentationPaused(paused);
        if (ContentFrame.Content is RemoteHomePage home) home.SetPresentationPaused(paused);
        if (ContentFrame.Content is PeerDevicePage peer) peer.SetPresentationPaused(paused);
        if (ContentFrame.Content is SettingsPage settings) settings.SetPresentationPaused(paused);
        if (paused) WallpaperHelper.ReleaseCachedImages();
    }

    public void HideToTray()
    {
        if (_forceExit || _isRemoteWindowLocked || _appWindow == null) return;
        (LaunchSplashHost.Child as LaunchSplashControl)?.Dismiss();
        _isHiddenInTray = true;
        EnsureTrayIcon();
        _trayIcon?.SetVisible(true, BuildTrayTooltip());
        SetPresentationPaused(true);
        _appWindow.Hide();
    }

    public void RestoreFromTray()
    {
        if (_appWindow == null) return;
        if (_appWindow.Presenter is OverlappedPresenter op && op.State == OverlappedPresenterState.Minimized)
        {
            op.Restore();
        }

        _isHiddenInTray = false;
        SetPresentationPaused(false);
        _appWindow.Show();
        BringWindowToForeground();
        SyncTrayIconVisibility();
        DispatcherQueue.TryEnqueue(() => PopupCornerHelper.AttachToTree(ContentFrame));
    }

    private void BringWindowToForeground()
    {
        if (_hwnd == IntPtr.Zero)
        {
            Activate();
            return;
        }

        ShowWindow(_hwnd, IsIconic(_hwnd) ? SwRestore : SwShow);

        IntPtr fgHwnd = GetForegroundWindow();
        uint fgThread = fgHwnd != IntPtr.Zero ? GetWindowThreadProcessId(fgHwnd, out _) : 0;
        uint curThread = GetCurrentThreadId();
        bool attached = false;

        try
        {
            if (fgThread != 0 && fgThread != curThread)
            {
                attached = AttachThreadInput(curThread, fgThread, true);
            }

            SetWindowPos(_hwnd, HwndTopmost, 0, 0, 0, 0, SwpNoMove | SwpNoSize | SwpShowWindow);
            SetWindowPos(_hwnd, HwndNoTopmost, 0, 0, 0, 0, SwpNoMove | SwpNoSize | SwpShowWindow);
            BringWindowToTop(_hwnd);
            SetForegroundWindow(_hwnd);
            Activate();
        }
        finally
        {
            if (attached)
            {
                AttachThreadInput(curThread, fgThread, false);
            }
        }
    }

    public async void ForceExit()
    {
        await CloseFileTransferWindowsAsync();
        if (_forceExit) return;
        _forceExit = true;
        ExitRemoteWindowLockMode();
        _taskbarFlasher?.Dispose();
        _taskbarFlasher = null;
        _trayIcon?.Dispose();
        _trayIcon = null;
        Close();
    }

    private void ExitFromTray()
    {
        if (_isRemoteWindowLocked) return;
        ForceExit();
    }
}
