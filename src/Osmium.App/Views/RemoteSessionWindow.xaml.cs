using System.Collections.Concurrent;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using Microsoft.UI;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using ShapesPath = Microsoft.UI.Xaml.Shapes.Path;
using Osmium.App.Helpers;
using Osmium.App.Services;
using Osmium.Core.Services;
using Osmium.Core.Interop;
using Osmium.Core.Models;
using Osmium.Core.Network;
using Windows.ApplicationModel.DataTransfer;
using Windows.Foundation;
using Windows.Graphics;
using Windows.System;
using WinRT;
using WinRT.Interop;
using DispatcherQueueTimer = Microsoft.UI.Dispatching.DispatcherQueueTimer;

namespace Osmium.App.Views;

public sealed partial class RemoteSessionWindow : Window
{
    private const int GwlWndProc = -4;
    private const int GclpHCursor = -12;
    private const int IdcArrow = 32512;
    private const int IdcPin = 32671;
    private const int IdcPerson = 32672;
    private const uint GaRoot = 2;
    private const uint GaRootOwner = 3;
    private const uint WmSize = 0x0005;
    private const uint WmActivate = 0x0006;
    private const uint WmShowWindow = 0x0018;
    private const uint WmSettingChange = 0x001A;
    private const uint SpiSetCursors = 0x0057;
    private const uint WmActivateApp = 0x001C;
    private const uint WmDpiChanged = 0x02E0;
    private const uint WmInput = 0x00FF;
    private const uint WmSetCursor = 0x0020;
    private const uint WmDisplayChange = 0x007E;
    private const uint WmMouseActivate = 0x0021;
    private const uint WmNcDestroy = 0x0082;
    private const uint WmNcLButtonDblClk = 0x00A3;
    private const uint WmSysCommand = 0x0112;
    private const uint ScMove = 0xF010;
    private const uint ScMinimize = 0xF020;
    private const uint SizeMinimized = 1;
    private const uint SwpNoMove = 0x0002;
    private const uint SwpNoZOrder = 0x0004;
    private const uint SwpNoActivate = 0x0010;
    private const uint WmMouseMove = 0x0200;
    private const uint WmParentNotify = 0x0210;
    private const uint WmSizing = 0x0214;
    private const uint WmPointerUpdate = 0x0245;
    private const uint WmPointerEnter = 0x0249;
    private const uint WmKeyDown = 0x0100;
    private const uint WmKeyUp = 0x0101;
    private const uint WmSysKeyDown = 0x0104;
    private const uint WmSysKeyUp = 0x0105;
    private const uint RidInput = 0x10000003;
    private const uint RimTypeMouse = 0;
    private const uint RidevInputSink = 0x00000100;
    private const uint RidevRemove = 0x00000001;
    private const ushort MouseMoveAbsolute = 0x0001;
    private const int WhKeyboardLl = 13;
    private const uint MapVkVscToVkEx = 3;

    private sealed class SubclassedWindowEntry
    {
        public required WeakReference<RemoteSessionWindow> Window
        {
            get;
            init;
        }

        public required IntPtr PrevWndProc
        {
            get;
            init;
        }
    }

    private static readonly ConcurrentDictionary<IntPtr, SubclassedWindowEntry> SubclassedWindows = new();

    private delegate IntPtr WndProcDelegate(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam);

    private delegate IntPtr LowLevelKeyboardProc(int nCode, IntPtr wParam, IntPtr lParam);

    private delegate bool EnumWindowsProc(IntPtr hwnd, IntPtr lParam);

    private RemoteSessionLaunchArgs _launchArgs = null!;
    private bool IsViewOnly => _launchArgs?.ViewOnly == true;
    private readonly Stopwatch _sessionClock = new();
    private int _clientConfirmSent;
    private volatile bool _sessionMutuallyEstablished;
    private long _lastConfirmRetryTickMs;
    private readonly DispatcherQueueTimer _uiTimer;
    private readonly DispatcherQueueTimer _gamepadTimer;
    private readonly DispatcherQueueTimer _toastHideTimer;
    private readonly DispatcherQueueTimer _bandwidthNoticeTimer;
    private readonly DispatcherQueueTimer _fullscreenBarHideTimer;

    private IntPtr _hwnd;
    private AppWindow? _appWindow;
    private IntPtr _clientHandle = IntPtr.Zero;
    private volatile bool _isClosed;
    private volatile bool _remoteSessionEnded;
    private volatile bool _isWindowFocused = true;
    private bool _isFullscreen;
    private bool _isUpdatingUi;
    private volatile int _openFlyoutCount;
    private volatile bool _pointerInTopBar;

    private OsmiumClientStartedDelegate? _startedDel;
    private OsmiumClientStatsDelegate? _statsDel;
    private OsmiumClientEndedDelegate? _endedDel;
    private OsmiumClientStatusJsonDelegate? _statusJsonDel;
    private OsmiumClientCursorShapeDelegate? _cursorShapeDel;
    private OsmiumLogDelegate? _logDel;

    private readonly object _subclassLock = new();
    private readonly List<IntPtr> _ownedSubclassedHwnds = [];
    private readonly Dictionary<IntPtr, IntPtr> _savedClassCursors = new();
    private WndProcDelegate? _wndProcDel;
    private EnumWindowsProc? _enumChildDel;
    private IntPtr _wndProcPtr = IntPtr.Zero;
    private static readonly object RawMouseRegistrationLock = new();
    private static IntPtr _rawMouseTarget;
    private IntPtr _blankCursor = IntPtr.Zero;
    private InputCursor? _winUiBlankCursor;
    private readonly Dictionary<int, InputCursor> _remoteInputCursors = new();

    private volatile bool _isCursorCaptured;
    private bool _cursorHidden;
    private bool _userPausedVirtualCapture;
    private bool _hasPrevRawAbs;
    private int _prevRawAbsX;
    private int _prevRawAbsY;

    private readonly object _mousePacerLock = new();
    private readonly ManualResetEventSlim _mousePacerWake = new(false);
    private volatile bool _mousePacerStop;
    private Thread? _mousePacerThread;
    private bool _timerPeriodActive;
    private double _pendingRelX;
    private double _pendingRelY;
    private bool _hasPendingAbsMove;
    private long _lastMouseSendTicks;
    private float _lastSentNormX = -1f;
    private float _lastSentNormY = -1f;
    private volatile int _surfLeftPx;
    private volatile int _surfTopPx;
    private volatile int _surfWidthPx;
    private volatile int _surfHeightPx;
    private volatile int _cachedStreamWidth;
    private volatile int _cachedStreamHeight;

    private volatile int _targetMouseSamplingHz = 80;

    private sealed class DisplayTabVisual
    {
        public int DisplayIndex
        {
            get;
            init;
        }

        public Grid RootGrid
        {
            get;
            init;
        } = null!;

        public ShapesPath FillPath
        {
            get;
            init;
        } = null!;

        public ShapesPath StrokePath
        {
            get;
            init;
        } = null!;

        public Button SwitchButton
        {
            get;
            init;
        } = null!;

        public FontIcon Icon
        {
            get;
            init;
        } = null!;

        public TextBlock TitleBlock
        {
            get;
            init;
        } = null!;

        public bool IsHovered
        {
            get;
            set;
        }
    }

    private OsmiumClientStats _latestStats;
    private long _lastStatsSampleTime;
    private double? _receivedVideoFps;
    private HostSessionStatusDto _hostStatus = new();
    private HostFpsLimitDto? _shownWindowsFpsLimit;
    private List<HostStatusDisplayDto> _renderedTabs = [];
    private readonly List<DisplayTabVisual> _tabVisuals = [];
    private volatile int _pendingDisplaySwitchIndex = -1;
    private string? _pendingDisplaySwitchKey;
    private int _displaySwitchOrigin;
    private string? _displaySwitchOriginKey;
    private bool _rememberDisplaySwitch;
    private uint _displaySwitchOriginFrameId;
    private uint _displaySwitchStartFrame;
    private long _displaySwitchDeadline;
    private bool WaitingForDisplaySwitch => _pendingDisplaySwitchIndex >= 0 && Volatile.Read(ref _displaySwitchDeadline) != 0;
    private bool _isDebugDialogOpen;
    private List<OsmiumAudioDeviceInfo> _localMicDevices = [];
    private bool _firstVideoFrameSeen;
    private bool _pipelineInitFailed;
    private int _lastScaleNativeW = 1920;
    private int _lastScaleNativeH = 1080;
    private bool _hasAdaptedToStreamAspect;
    private bool _hasRememberedWindowSize;
    private bool _sessionPlacementApplied;
    private RemoteSessionWindowSize? _lastWindowPlacement;
    private int _lastAutoSizedHostW;
    private int _lastAutoSizedHostH;
    private int _lastSwapChainPxW;
    private int _lastSwapChainPxH;
    private float _lastSwapChainScale;
    private Storyboard? _toastStoryboard;

    private int _targetScalePercent;
    private int _targetCustomWidth;
    private int _targetCustomHeight;
    private int _currentFps;
    private int _fpsPreference;
    private bool _hasSessionFpsOverride;
    private int _maxBitrateKbps;
    private int _requestedBitrateKbps;
    private int _videoParamsRoute;
    private bool _autoAdjustBitrate;
    private bool _enableHdr;
    private bool _hasReceivedHostHdrStatus;
    private bool _hostHdrAvailable;
    private bool _enableYuv444;
    private bool _enableVsync;
    private volatile int _mouseMode;
    private bool _virtualSpeakerEnabled;
    private OsmiumMicState _micState;
    private string _selectedLocalMicId = string.Empty;
    private RemoteSessionProfile? _savedProfile;
    private RemoteSessionProfile _profileOverrides = new() { IsSparse = true };
    private int _preferredBitrateKbps;
    private int _displayIndex = -1;
    private string? _displayKey;
    private bool _privacyScreenWanted;
    private bool _sessionRestoreDone;

    private RemoteSessionWindow()
    {
        CrashReports.TrackView(typeof(RemoteSessionWindow), CrashUiAction.Creating);
        InitializeComponent();

        _uiTimer = DispatcherQueue.CreateTimer();
        _uiTimer.Interval = TimeSpan.FromMilliseconds(250);
        _uiTimer.Tick += UiTimer_Tick;

        _gamepadTimer = DispatcherQueue.CreateTimer();
        _gamepadTimer.Interval = TimeSpan.FromMilliseconds(16);
        _gamepadTimer.Tick += (_, _) => PollGamepads();

        _toastHideTimer = DispatcherQueue.CreateTimer();
        _toastHideTimer.Interval = TimeSpan.FromSeconds(3.2);
        _toastHideTimer.Tick += (_, _) =>
        {
            _toastHideTimer.Stop();
            HideTopToastAnimated();
        };

        _bandwidthNoticeTimer = DispatcherQueue.CreateTimer();
        _bandwidthNoticeTimer.Interval = TimeSpan.FromSeconds(2);
        _bandwidthNoticeTimer.IsRepeating = false;
        _bandwidthNoticeTimer.Tick += (_, _) => HideBandwidthNotice();

        _fullscreenBarHideTimer = DispatcherQueue.CreateTimer();
        _fullscreenBarHideTimer.Interval = TimeSpan.FromMilliseconds(650);
        _fullscreenBarHideTimer.Tick += (_, _) =>
        {
            _fullscreenBarHideTimer.Stop();
            if (_isFullscreen && !_isImmersiveFullscreen && !_pointerInTopBar && _openFlyoutCount == 0)
            {
                CollapseFullscreenBar();
            }
        };

        AppWindow.Closing += RemoteSessionWindow_Closing;
        Closed += RemoteSessionWindow_Closed;
    }

    public RemoteSessionWindow(RemoteSessionLaunchArgs launchArgs) : this()
    {
        AttachSession(launchArgs);
    }

    internal void AttachSession(RemoteSessionLaunchArgs launchArgs)
    {
        if (_isClosed || HasAttachedSession) throw new InvalidOperationException(nameof(AttachSession));

        _launchArgs = launchArgs;
        InvalidateRouteAdapterCache();
        InitializeLockPin();
        _videoParamsRoute = launchArgs.TransportRoute;
        bool reusingConnectionWindow = !ReferenceEquals(Content, RootSessionGrid);
        if (reusingConnectionWindow)
            Content = RootSessionGrid;
        ClearConnectionProgress();
        InitializeNetworkOsd();
        WeakNetworkText.Text = LocalizationService.GetString("Session_WeakNetworkNotice");
        string dismissLabel = LocalizationService.GetString("Session_DismissNetworkWarning");
        DismissWeakNetworkButton.Content = dismissLabel;
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(DismissWeakNetworkButton, dismissLabel);

        var s = App.Engine.SettingsService.Settings;
        _displayMode = InitialDisplayMode();
        InitializeOutputVolume();
        _savedProfile = App.Engine.SettingsService.GetSessionProfile(launchArgs.TargetDeviceId);
        _profileOverrides = _savedProfile?.Clone() ?? new RemoteSessionProfile { IsSparse = true };
        if (_savedProfile is { } keyboardProfile)
        {
            if (keyboardProfile.KeyboardMapping is { } km && Enum.IsDefined(km))
                _keyboardMapping = km;
            if (keyboardProfile.PreferVirtualKeyboard is { } pvk)
                _preferVirtualKeyboard = pvk;
        }
        _hasSessionFpsOverride = _savedProfile?.Fps is int savedFps && savedFps != 0;
        _fpsPreference = _hasSessionFpsOverride ? _savedProfile!.Fps!.Value : s.Fps;
        _currentFps = Math.Clamp(launchArgs.InitialConfig.Fps > 0 ? launchArgs.InitialConfig.Fps : 60,
            OsmiumSettings.MinStreamFps, OsmiumSettings.MaxStreamFps);
        RefreshTargetMouseSamplingHz();
        _maxBitrateKbps = s.UnlockBitrate ? 500000 : 150000;
        _requestedBitrateKbps = Math.Clamp(
            launchArgs.InitialConfig.BitrateKbps > 0 ? launchArgs.InitialConfig.BitrateKbps : 20000,
            500, GetSessionBitrateLimitKbps());
        _preferredBitrateKbps = _savedProfile?.BitrateKbps is > 0 ? _savedProfile.BitrateKbps.Value : s.BitrateKbps;
        _autoAdjustBitrate = _savedProfile?.AutoAdjustBitrate ?? s.AutoAdjustBitrate;
        _displayIndex = _savedProfile?.DisplayIndex ?? -1;
        _displayKey = _savedProfile?.DisplayKey;
        _privacyScreenWanted = !IsViewOnly && _savedProfile?.PrivacyScreen == true;
        _signOutAfterSession = !IsViewOnly && _savedProfile?.SignOutAfterSession == true;
        _enableHdr = launchArgs.InitialConfig.EnableHdr != 0;
        _enableYuv444 = launchArgs.InitialConfig.EnableYuv444 != 0;
        _enableVsync = launchArgs.InitialConfig.EnableVsync != 0;
        _mouseMode = launchArgs.InitialConfig.MouseMode;
        _virtualSpeakerEnabled = launchArgs.InitialConfig.EnableVirtualSpeaker != 0;
        _micState = launchArgs.InitialConfig.EnableVirtualMic != 0 ? OsmiumMicState.Pending : OsmiumMicState.Off;
        _selectedLocalMicId = launchArgs.InitialConfig.LocalMicDeviceId ?? string.Empty;
        _targetCustomWidth = launchArgs.InitialConfig.TargetWidth;
        _targetCustomHeight = launchArgs.InitialConfig.TargetHeight;
        _targetScalePercent = FollowsHostResolution ? 100 :
            Math.Clamp(_savedProfile?.ScalePercent ?? s.ClientScalePercent, 25, 100);

        InitializeOsdShadowLayer();
        InitializeChromeAndTheme();
        if (!reusingConnectionWindow) ApplyInitialSessionPlacement();
        InitializeUiDefaults();

        Activated += RemoteSessionWindow_Activated;
        SizeChanged += RemoteSessionWindow_SizeChanged;
        VideoStageGrid.SizeChanged += (_, e) =>
        {
            if (e.NewSize.Width > 0 && e.NewSize.Height > 0)
            {
                VideoStageGrid.Clip = new RectangleGeometry
                {
                    Rect = new Rect(0, 0, e.NewSize.Width, e.NewSize.Height)
                };
            }
        };
        VideoSwapChainPanel.SizeChanged += VideoSwapChainPanel_SizeChanged;
        VideoSwapChainPanel.CompositionScaleChanged += VideoSwapChainPanel_CompositionScaleChanged;
        VideoInputSurface.SizeChanged += (_, _) => UpdateCachedVideoSurfaceBounds();
        DisplayTabsPanel.SizeChanged += (_, _) => UpdateTitleBarPassthroughRegions();
        BrowserTabsArea.SizeChanged += (_, _) => UpdateTitleBarPassthroughRegions();
        ClipboardStatus.SizeChanged += (_, _) => UpdateTitleBarPassthroughRegions();
        TitleBarCenter.SizeChanged += (_, args) => BrowserTabsArea.MaxWidth = args.NewSize.Width * 0.62;
        TitleNetworkPanel.SizeChanged += (_, args) =>
            TitleNetworkClip.Rect = new Rect(0, 0, args.NewSize.Width, args.NewSize.Height);
        RootSessionGrid.Loaded += RootSessionGrid_Loaded;
        RootSessionGrid.GotFocus += (_, _) => SyncSessionKeyboardCapture();
        RootSessionGrid.LostFocus += (_, _) => DispatcherQueue.TryEnqueue(SyncSessionKeyboardCapture);
        RootSessionGrid.PreviewKeyDown += RootSessionGrid_PreviewKeyDown;
        RootSessionGrid.PreviewKeyUp += RootSessionGrid_PreviewKeyUp;
        RootSessionGrid.ActualThemeChanged += (_, _) =>
        {
            ImmersiveWindowHelper.ApplyImmersiveFrame(this, RootSessionGrid.ActualTheme == ElementTheme.Dark);
            ApplyTitleBarChromeTheme();
        };
        App.Engine.Coordinator.ClientSessionEstablished += OnCoordinatorClientSessionEstablished;
        App.Engine.Coordinator.ClientSessionEnded += OnCoordinatorClientSessionEnded;
        if (!_launchArgs.IsLan) App.Engine.Signaling.RelayBitrateChanged += OnRelayBitrateChanged;
        LocalizationService.LanguageChanged += OnLanguageChanged;
        if (RootSessionGrid.IsLoaded) DispatcherQueue.TryEnqueue(StartSessionUi);
    }

    private void OnLanguageChanged()
    {
        if (_isClosed) return;
        DispatcherQueue.TryEnqueue(ApplyLocalization);
    }

    private void InitializeChromeAndTheme()
    {
        try
        {
            SystemBackdrop ??= new MicaBackdrop();
        }
        catch
        {
            RootSessionGrid.Background = (Brush)Application.Current.Resources["ApplicationPageBackgroundThemeBrush"];
        }

        ImmersiveWindowHelper.SetCustomTitleBar(this, AppTitleBar);
        ImmersiveWindowHelper.EnsureTopInsetFixAttached(this);

        _hwnd = WindowNative.GetWindowHandle(this);
        var winId = Win32Interop.GetWindowIdFromWindow(_hwnd);
        _appWindow = AppWindow.GetFromWindowId(winId);
        _appWindow.Changed += (_, a) =>
        {
            if (_isClosed) return;

            bool minimized = IsWindowMinimizedOrHidden() ||
                             (_appWindow.Presenter is OverlappedPresenter op &&
                              op.State == OverlappedPresenterState.Minimized);
            WaitingProgressRing.IsActive = !minimized && !_firstVideoFrameSeen && !_remoteSessionEnded &&
                WaitingProgressRing.Visibility == Visibility.Visible;
            if (minimized)
            {
                _isWindowFocused = false;
                ReleaseCursorCapture(manualPause: false);
                StopSessionKeyboardCapture();
            }

            bool placementChanged = a.DidSizeChange || a.DidPresenterChange;
            if (placementChanged)
                CaptureWindowPlacement();

            if (placementChanged || a.DidVisibilityChange)
            {
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_isClosed) return;
                    UpdateTitleBarCaptionMetrics();
                    UpdateTitleBarPassthroughRegions();
                    UpdateCachedVideoSurfaceBounds();
                    SyncKeyboardHookAndCursorCapture();
                });
            }
        };

        WindowManagerHelper.TrySetAppIcon(this);

        var pref = App.Engine.SettingsService.Settings.UiTheme;
        RootSessionGrid.RequestedTheme = pref switch
        {
            AppThemePreference.Light => ElementTheme.Light,
            AppThemePreference.Dark => ElementTheme.Dark,
            _ => ElementTheme.Default
        };
        bool isDark = pref == AppThemePreference.Dark ||
                      (pref == AppThemePreference.System &&
                       Application.Current.RequestedTheme == ApplicationTheme.Dark);
        ImmersiveWindowHelper.ApplyImmersiveFrame(this, isDark);
        ApplyTitleBarChromeTheme();

        PopupCornerHelper.Install(this, RootSessionGrid);
        PopupCornerHelper.AttachMenuFlyout(SessionMenuFlyout, SessionMenuButton);
    }

    private void ApplyInitialSessionPlacement()
    {
        if (_sessionPlacementApplied || _isClosed || _hiddenByBossKey || _appWindow == null) return;
        _sessionPlacementApplied = true;

        if (_appWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.PreferredMinimumWidth = 360;
            presenter.PreferredMinimumHeight = 320;
        }

        var remembered = App.Engine.SettingsService.GetSessionWindowSize(_launchArgs.TargetDeviceId);
        _hasRememberedWindowSize = RestoreRememberedWindowSize(remembered);
        if (!_hasRememberedWindowSize)
        {
            int width = _cachedStreamWidth > 0 ? _cachedStreamWidth : _launchArgs.InitialConfig.TargetWidth;
            int height = _cachedStreamHeight > 0 ? _cachedStreamHeight : _launchArgs.InitialConfig.TargetHeight;
            TryAdaptWindowSizeToHostAspect(width > 0 ? width : 1280, height > 0 ? height : 720,
                recenter: true, markAdapted: _firstVideoFrameSeen);
        }
        CaptureWindowPlacement();

        if (remembered?.IsMaximized != false && _appWindow.Presenter is OverlappedPresenter windowPresenter)
        {
            windowPresenter.Maximize();
            CaptureWindowPlacement();
        }

        if (App.Engine.SettingsService.Settings.WindowMode == StreamWindowMode.Fullscreen)
        {
            SetFullscreenState(true);
        }
    }

    private void InitializeUiDefaults()
    {
        _isUpdatingUi = true;
        try
        {
            HdrMenuItem.IsEnabled = false;
            HdrMenuItem.IsChecked = false;
            Yuv444MenuItem.IsChecked = _enableYuv444;
            VsyncMenuItem.IsChecked = _enableVsync;

            VirtualSpeakerMenuItem.IsChecked = _virtualSpeakerEnabled;
            UpdateMicMenuItem();

            MouseModeControllerMenuItem.IsChecked = _mouseMode == 0;
            MouseModeVirtualMenuItem.IsChecked = _mouseMode == 1;
            MouseModeSmartMenuItem.IsChecked = _mouseMode == 2;

            PopulateFpsMenu();
            RebuildScaleOptions(1920, 1080);

            var s = App.Engine.SettingsService.Settings;
            OsdToggleMenuItem.IsChecked = s.ShowPerformanceOverlay;
            int osdIdx = Math.Clamp((int)s.OsdDetailLevel, 0, 2);
            OsdDetailCompactMenuItem.IsChecked = osdIdx == 0;
            OsdDetailStandardMenuItem.IsChecked = osdIdx == 1;
            OsdDetailDetailedMenuItem.IsChecked = osdIdx == 2;
            ApplyOsdVisibilityAndDetailLayout();
            if (IsViewOnly)
            {
                MenuSubMouse.Visibility = MenuSubKeyboard.Visibility = MenuSubTools.Visibility =
                    MenuSubClipboardTransfer.Visibility = Visibility.Collapsed;
                ClipboardStatus.SetIndicatorEnabled(false);
                foreach (var separator in MenuSubAudio.Items.OfType<MenuFlyoutSeparator>())
                    separator.Visibility = Visibility.Collapsed;
                VirtualSpeakerMenuItem.Visibility = VirtualMicMenuItem.Visibility =
                    MenuSubLocalMic.Visibility = Visibility.Collapsed;
            }
            else InitializeClipboardAndTransferDefaults();

            ApplyLocalization();
        }
        finally
        {
            _isUpdatingUi = false;
        }
    }

    private void ApplyLocalization()
    {
        if (_isClosed) return;

        bool prev = _isUpdatingUi;
        _isUpdatingUi = true;
        try
        {
            var peer = _launchArgs.TargetDeviceName;
            if (string.IsNullOrWhiteSpace(peer) && !_launchArgs.IsLan)
                peer = DeviceIdentity.FormatDeviceId(_launchArgs.TargetDeviceId);
            if (string.IsNullOrWhiteSpace(peer))
                peer = LocalizationService.GetString("Session_DefaultHostTitle");

            if (IsViewOnly)
            {
                string mode = LocalizationService.GetString("Peer_ViewOnlyAction");
                Title = $"{peer} · {mode}";
                RemoteHostTitleText.Text = $"{mode} · {peer}";
            }
            else
            {
                Title = peer;
                RemoteHostTitleText.Text = peer;
            }

            if (_pipelineInitFailed)
            {
                WaitingVideoText.Text = LocalizationService.GetString(IsViewOnly ? "Session_ViewOnlyUnavailable" : "Session_PipelineInitFailed");
            }
            else if (!_firstVideoFrameSeen)
            {
                WaitingVideoText.Text = LocalizationService.GetString("Session_WaitingVideo");
            }

            SessionMenuBtnText.Text = LocalizationService.GetString("Session_ControlCenter");
            ToolTipService.SetToolTip(SessionMenuButton, LocalizationService.GetString("Session_MenuTooltip"));

            MenuSubDisplay.Text = LocalizationService.GetString("Session_MenuDisplay");
            ApplyDisplayModeLocalization();
            ApplyHostDisplaySettingsLocalization();
            SyncSessionVirtualDisplayMenu();
            FullscreenBarCornerMenu.Text = LocalizationService.GetString("Session_FullscreenBarCorner");
            FullscreenBarLeftItem.Text = LocalizationService.GetString("Session_FullscreenBarLeft");
            FullscreenBarRightItem.Text = LocalizationService.GetString("Session_FullscreenBarRight");
            string showBar = LocalizationService.GetString("Session_FullscreenBarShow");
            string hideBar = LocalizationService.GetString("Session_FullscreenBarHide");
            ToolTipService.SetToolTip(FullscreenBarRevealButton, showBar);
            ToolTipService.SetToolTip(FullscreenBarCollapseButton, hideBar);
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(FullscreenBarRevealButton, showBar);
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(FullscreenBarCollapseButton, hideBar);
            ApplyOutputVolumeLocalization();
            MenuSubQuality.Text = LocalizationService.GetString("Session_MenuQuality");
            MenuSubResolution.Text = LocalizationService.GetString("Session_MenuResolution");
            MenuSubFps.Text = LocalizationService.GetString("Session_MenuFps");
            SessionBitrateMenuItem.Text = LocalizationService.GetString("Set_BitrateTitle") + "…";
            HostNativeResMenuItem.Text = _hostStatus.NativeWidth > 0 && _hostStatus.NativeHeight > 0
                ? LocalizationService.Format("Session_NativeResFmt", _hostStatus.NativeWidth, _hostStatus.NativeHeight)
                : LocalizationService.GetString("Session_NativeResUnknown");

            HdrMenuItem.Text = _hostStatus.HostHdrEnabled
                ? LocalizationService.GetString("Session_HdrHeader")
                : $"{LocalizationService.GetString("Session_HdrHeader")} ({LocalizationService.GetString("Session_HdrUnavailableShort")})";
            Yuv444MenuItem.Text = LocalizationService.GetString("Session_Yuv444Header");
            VsyncMenuItem.Text = LocalizationService.GetString("Session_VsyncHeader");

            MenuSubMouse.Text = LocalizationService.GetString("Session_MenuMouse");
            MouseModeControllerMenuItem.Text = LocalizationService.GetString("Session_UseControllerMouse");
        ApplyKeyboardMenuText();
            MouseModeVirtualMenuItem.Text = LocalizationService.GetString("Session_UseVirtualMouse");
            MouseModeSmartMenuItem.Text = LocalizationService.GetString("Session_SmartMode");
            ReleaseCursorLockMenuItem.Text = LocalizationService.GetString("Session_ReleaseCursorLock");

            MenuSubAudio.Text = LocalizationService.GetString("Session_MenuAudio");
            VirtualSpeakerMenuItem.Text = LocalizationService.GetString("Session_VirtualSpeaker");
            UpdateMicMenuItem();
            MenuSubLocalMic.Text = LocalizationService.GetString("Session_LocalMicHeader");

            MenuSubClipboardTransfer.Text = LocalizationService.GetString("Session_ClipboardTransferTitle");
            SharedClipboardMenuItem.Text = LocalizationService.GetString("Session_SharedClipboardHeader");
            ShowClipboardStatusMenuItem.Text = LocalizationService.GetString("Session_ShowClipboardStatus");
            ClipboardStatus.Render();
            FileTransferMenuItem.Text = LocalizationService.GetString("Session_FileTransferHeader");
            UpdateTransferStatusHintUi();

            InkMenuItem.Text = InkText("Mode");
            MenuSubTools.Text = LocalizationService.GetString("Session_MenuTools");
            SyncPrivacyScreenMenu();
            HostLockedPill.Text = LocalizationService.GetString("Session_ScreenLocked");
            TaskManagerMenuItem.Text = LocalizationService.GetString("Session_TaskManagerBtn");
            LockPinMenuItem.Text = LocalizationService.GetString("Session_LockPin");
            MenuSubDrivers.Text = LocalizationService.GetString("Session_DriversTitle");
            UpdateHostDriverStatusUi();

            MenuSubMore.Text = LocalizationService.GetString("Session_MenuMore");
            UseRelayMenuItem.Text = LocalizationService.GetString("Session_UseRelay");
            AutomaticRelayFallbackMenuItem.Text = LocalizationService.GetString("Session_AutomaticRelayFallback");
            MenuSubNetworkAdapter.Text = LocalizationService.GetString("Session_NetworkAdapterMenu");
            OsdToggleMenuItem.Text = LocalizationService.GetString("Session_OsdToggleHeader");
            OsdPositionLockMenuItem.Text = LocalizationService.GetString("Session_OsdPositionLock");
            ResetOsdPositionMenuItem.Text = LocalizationService.GetString("Session_OsdPositionReset");
            MenuSubOsdDetail.Text = LocalizationService.GetString("Session_OsdDetailHeader");
            OsdDetailCompactMenuItem.Text = LocalizationService.GetString("Session_OsdCompact");
            OsdDetailStandardMenuItem.Text = LocalizationService.GetString("Session_OsdStandard");
            OsdDetailDetailedMenuItem.Text = LocalizationService.GetString("Session_OsdDetailed");
            ResetProfileMenuItem.Text = LocalizationService.GetString("Session_ResetProfileToGlobal");
            ResetProfileMenuItem.Visibility = IsViewOnly ? Visibility.Collapsed : Visibility.Visible;
            ViewDebugInfoMenuItem.Text = LocalizationService.GetString("Session_ViewDebugInfo");
            CopyDebugInfoMenuItem.Text = LocalizationService.GetString("Session_CopyDebugInfo");

            FullscreenMenuItem.Text =
                LocalizationService.GetString(_isFullscreen ? "Session_FullscreenExit" : "Session_FullscreenEnter");
            DisconnectMenuItem.Text = LocalizationService.GetString("Session_DisconnectBtn");

            PopulateFpsMenu();
            RebuildScaleOptions(_lastScaleNativeW, _lastScaleNativeH);
            RefreshLocalMicList();
            _renderedTabs.Clear();
            RebuildDisplayTabsIfChanged();
            UpdateOsdDisplay();
        }
        finally
        {
            _isUpdatingUi = prev;
        }
    }

    private void UpdateMouseModeStatusLabel()
    {
        if (MouseModeControllerMenuItem == null) return;
        MouseModeControllerMenuItem.IsChecked = _mouseMode == 0;
        MouseModeVirtualMenuItem.IsChecked = _mouseMode == 1;
        MouseModeSmartMenuItem.IsChecked = _mouseMode == 2;
    }

    private void RootSessionGrid_Loaded(object sender, RoutedEventArgs e) => StartSessionUi();

    private void StartSessionUi()
    {
        if (_isClosed || _remoteSessionEnded || _sessionUiStarted) return;
        _sessionUiStarted = true;
        _mediaStartedAt = Environment.TickCount64;
        _isWindowFocused = IsSessionWindowForeground(out _);
        AttachInputWndProc();
        UpdateCachedVideoSurfaceBounds();
        StartEmbeddedNativeSession();
        if (!IsViewOnly) StartMousePacer();
        ApplyTitleBarChromeTheme();
        UpdateTitleBarPassthroughRegions();
        if (_lastAutoSizedHostW > 0 && _lastAutoSizedHostH > 0)
        {
            DispatcherQueue.TryEnqueue(() =>
                VerifyAndTrimVideoViewportAspect(_lastAutoSizedHostW, _lastAutoSizedHostH,
                    recenter: !_hasAdaptedToStreamAspect));
        }

        _uiTimer.Start();
        if (!IsViewOnly) _gamepadTimer.Start();
        SyncKeyboardHookAndCursorCapture();
    }

    private void PollGamepads()
    {
        if (IsViewOnly || _isClosed || _remoteSessionEnded || _clientHandle == IntPtr.Zero) return;
        // A modal confirmation suppresses even background gamepad input.
        const int neutral = -1;
        int focus = _isWindowFocused && !IsTextInputFocused() ? 1 : 0;
        NativeMethods.Osmium_ClientPollInput(_clientHandle, _showingCloseConfirmation ? neutral : focus);
    }

    private void CompleteFirstVideoFrame(int width, int height)
    {
        if (_isClosed || _remoteSessionEnded || _firstVideoFrameSeen) return;
        _firstVideoFrameSeen = true;
        if (_sessionMutuallyEstablished && !_launchArgs.IsLan) App.MainWindowInstance?.RefreshControlStatus();
        if (Continuation is { } continuation) continuation.StartFailures = 0;
        NotifyClientReadyForMutualConfirm();

        if (width > 0 && height > 0)
        {
            _cachedStreamWidth = width;
            _cachedStreamHeight = height;
        }
        if (!_sessionPlacementApplied)
            ApplyInitialSessionPlacement();
        else if (width > 0 && height > 0)
            TryAdaptWindowSizeToHostAspect(width, height, recenter: !_hasAdaptedToStreamAspect, markAdapted: true);

        RestoreContinuation();
        WaitingProgressRing.IsActive = false;
        WaitingProgressRing.Visibility = Visibility.Collapsed;
        WaitingVideoOverlay.Visibility = Visibility.Collapsed;
        if (_hostStatus.LockPinSupported) UpdateLockPin();
        ShowWindowsFpsLimitNotice();
    }

    private void StartEmbeddedNativeSession()
    {
        if (_clientHandle != IntPtr.Zero || _isClosed || _remoteSessionEnded) return;

        float scaleX = VideoSwapChainPanel.CompositionScaleX > 0.1f
            ? VideoSwapChainPanel.CompositionScaleX
            : (float)(RootSessionGrid.XamlRoot?.RasterizationScale ?? 1.0);
        double dipW = Math.Max(320.0, VideoSwapChainPanel.ActualWidth);
        double dipH = Math.Max(200.0, VideoSwapChainPanel.ActualHeight);
        int initW = Math.Max(64, (int)Math.Ceiling(dipW * scaleX));
        int initH = Math.Max(64, (int)Math.Ceiling(dipH * scaleX));
        float exactScale = (float)(initW / dipW);

        IntPtr panelUnk = ((IWinRTObject)VideoSwapChainPanel).NativeObject.ThisPtr;

        var feedbackLog = _launchArgs.FeedbackLog;
        _startedDel = (w, h, codec, dec) =>
        {
            if (_isClosed || _remoteSessionEnded) return;
            feedbackLog?.Connected();
            App.Engine.Logging.Info($"Embedded stream active: {w}x{h} {codec} via {dec}");
            DispatcherQueue.TryEnqueue(() => CompleteFirstVideoFrame(w, h));
        };

        _statsDel = (in OsmiumClientStats stats) =>
        {
            if (_isClosed || _remoteSessionEnded) return;
            feedbackLog?.Sample(in stats);
            OsmiumClientStats copy = stats;
            long sampleTime = Stopwatch.GetTimestamp();
            long sampleTick = Environment.TickCount64;
            DispatcherQueue.TryEnqueue(() =>
            {
                if (_isClosed || _remoteSessionEnded) return;
                if (_lastStatsSampleTime != 0 && sampleTime > _lastStatsSampleTime)
                {
                    uint received = unchecked(copy.ReceivedFrames - _latestStats.ReceivedFrames);
                    _receivedVideoFps =
                        received / Stopwatch.GetElapsedTime(_lastStatsSampleTime, sampleTime).TotalSeconds;
                }

                SyncLocalMicState();
                _lastStatsSampleTime = sampleTime;
                int previousRoute = _latestStats.TransportRoute;
                if (copy.ReceivedFrames != _latestStats.ReceivedFrames)
                    Continuation?.Recovery.ObserveVideoRoute(copy.TransportRoute);
                bool cursorGeometryChanged = _latestStats.VideoWidth != copy.VideoWidth ||
                    _latestStats.VideoHeight != copy.VideoHeight || _latestStats.NativeWidth != copy.NativeWidth ||
                    _latestStats.NativeHeight != copy.NativeHeight;
                _latestStats = copy;
                if (cursorGeometryChanged) RefreshRemoteCursorImage();
                if (_pendingDisplaySwitchIndex >= 0)
                {
                    ConfirmDisplaySwitch(_hostStatus);
                    if (_pendingDisplaySwitchIndex < 0) SyncHostDisplaySettingsMenu();
                }
                UpdateRelayMenuItems();
                if (copy.TransportRoute > 0) Volatile.Write(ref _uploadRoute, copy.TransportRoute);
                int route = copy.TransportRoute > 0 ? copy.TransportRoute : _launchArgs.TransportRoute;
                UpdateLinkInterruptionNotice(copy.LinkSilentMs, route);
                if (_remoteSessionEnded) return;
                ObserveNetworkQuality(in copy, sampleTick, previousRoute > 0 && previousRoute != route);
                RefreshVideoParamsForRoute(previousRoute == route && copy.RttMs > 0 && copy.LinkSilentMs < 1000);
                if (copy.VideoWidth > 0 && copy.VideoHeight > 0)
                {
                    _cachedStreamWidth = copy.VideoWidth;
                    _cachedStreamHeight = copy.VideoHeight;
                    TryAdaptWindowSizeToHostAspect(copy.VideoWidth, copy.VideoHeight,
                        recenter: !_hasAdaptedToStreamAspect, markAdapted: true);
                }

                RefreshTargetMouseSamplingHz();
                if (!_firstVideoFrameSeen && copy.RenderedFrames > 0)
                    CompleteFirstVideoFrame(copy.VideoWidth, copy.VideoHeight);

                AccumulateOsdReadouts(in copy, sampleTick);
                SampleNetworkOsd(in copy, sampleTick);
                UpdateOsdDisplay();
            });
        };

        _endedDel = (code, msg) =>
        {
            if (_isClosed) return;
            App.Engine.Logging.Info($"Embedded stream ended ({code}): {msg}");
            DispatcherQueue.TryEnqueue(() =>
            {
                if ((P2PCoordinator.CanResumeClientSession(msg) || (code < 0 && msg == "Connection timed out")) &&
                    RecoverInterruptedStream()) return;
                HandleRemoteSessionEnded(msg);
            });
        };

        _statusJsonDel = json =>
        {
            if (_isClosed || _remoteSessionEnded || string.IsNullOrWhiteSpace(json)) return;
            DispatcherQueue.TryEnqueue(() =>
            {
                if (_isClosed || _remoteSessionEnded) return;
                ApplyHostStatusJson(json);
            });
        };

        _logDel = msg => App.Engine.Logging.RawNative(msg);
        if (_launchArgs.IsLan)
        {
            if (!_launchArgs.Encrypted) MenuSubClipboardTransfer.Visibility = Visibility.Collapsed;
            MenuSubDrivers.Visibility = Visibility.Collapsed;
        }
        if (!IsViewOnly && (!_launchArgs.IsLan || _launchArgs.Encrypted))
            SetupAuxTransferChannel();

        var cfg = _launchArgs.InitialConfig;
        cfg.ShowPerformanceOverlay = 0;

        var callbacks = new OsmiumClientCallbacks
        {
            OnStarted = Marshal.GetFunctionPointerForDelegate(_startedDel),
            OnStatsUpdated = Marshal.GetFunctionPointerForDelegate(_statsDel),
            OnEnded = Marshal.GetFunctionPointerForDelegate(_endedDel),
            OnLog = Marshal.GetFunctionPointerForDelegate(_logDel),
            OnStatusJson = Marshal.GetFunctionPointerForDelegate(_statusJsonDel),
            OnAuxData = _auxDataDel != null ? Marshal.GetFunctionPointerForDelegate(_auxDataDel) : IntPtr.Zero
        };

        if (NativeMethods.Osmium_StartClientEmbedded(
                _launchArgs.Transport,
                panelUnk,
                initW,
                initH,
                exactScale,
                in cfg,
                in callbacks,
                out IntPtr handle, IsViewOnly) == 0 || handle == IntPtr.Zero)
        {
            DisposeAuxTransferChannel();
            _pipelineInitFailed = true;
            WaitingProgressRing.IsActive = false;
            WaitingProgressRing.Visibility = Visibility.Collapsed;
            WaitingVideoText.Text = LocalizationService.GetString(IsViewOnly ? "Session_ViewOnlyUnavailable" : "Session_PipelineInitFailed");
            DispatcherQueue.TryEnqueue(() => HandleRemoteSessionEnded(WaitingVideoText.Text));
            return;
        }

        _clientHandle = handle;
        PushDisplayModeToNative(syncRotation: true);
        ApplyOutputVolume();
        if (!IsViewOnly)
        {
            _cursorShapeDel = shapeId => QueueRemoteCursorImage(shapeId, 0, 0, 0, 0, 0, IntPtr.Zero, 0);
            NativeMethods.Osmium_ClientSetCursorShapeCallback(handle, _cursorShapeDel);
            _cursorImageDel = QueueRemoteCursorImage;
            NativeMethods.Osmium_ClientSetCursorImageCallback(handle, _cursorImageDel);
        }
        _launchArgs.OnClientHandleReady?.Invoke(handle);
        if (!IsViewOnly && !_launchArgs.IsLan) StartAuxTransferAfterSessionReady();
        DispatcherQueue.TryEnqueue(UpdateVideoSwapChainSize);
        SyncKeyboardHookAndCursorCapture();

        if (_virtualSpeakerEnabled || _micState != OsmiumMicState.Off) RequestVirtualAudio();
    }

    private void ApplyHostStatusJson(string json)
    {
        try
        {
            var dto = JsonSerializer.Deserialize<HostSessionStatusDto>(json);
            if (dto == null) return;
            if (dto.SystemDisplay is { } systemDisplay)
            {
                UpdateHostDisplaySettings(systemDisplay);
                return;
            }

            bool nativeSizeChanged = dto.NativeWidth != _hostStatus.NativeWidth ||
                                     dto.NativeHeight != _hostStatus.NativeHeight;
            bool lastActionChanged = !string.IsNullOrEmpty(dto.LastAction) &&
                                     ((dto.LastActionSeq > 0 && dto.LastActionSeq != _hostStatus.LastActionSeq) ||
                                      dto.LastAction != _hostStatus.LastAction);

            dto.RestoreDesktopPairDisplays();
            ObserveSessionVirtualDisplayStatus(dto);
            ConfirmDisplaySwitch(dto);

            var previousVirtual = GetViewedSessionVirtualDisplay(_hostStatus);
            var currentVirtual = GetViewedSessionVirtualDisplay(dto);
            bool virtualModeChanged = previousVirtual?.Width != currentVirtual?.Width ||
                                      previousVirtual?.Height != currentVirtual?.Height ||
                                      previousVirtual?.RefreshRate != currentVirtual?.RefreshRate;
            bool newBandwidthDrop = dto.BandwidthDrop && !_hostStatus.BandwidthDrop;
            if (dto.EncoderBitrateKbps > 0 && (dto.EncoderBitrateKbps != _hostStatus.EncoderBitrateKbps ||
                dto.BitrateKbps != _hostStatus.BitrateKbps || dto.TransportRoute != _hostStatus.TransportRoute))
            {
                App.Engine.Logging.Info($"Host video rate (route={dto.TransportRoute}): requested={_requestedBitrateKbps}kbps, configured={dto.BitrateKbps}kbps, encoder={dto.EncoderBitrateKbps}kbps");
            }
            bool wasViewingOnly = ViewingOnly;
            _hostStatus = dto;
            if (wasViewingOnly != ViewingOnly && _firstVideoFrameSeen && _sessionMutuallyEstablished && !_launchArgs.IsLan)
                App.MainWindowInstance?.RefreshControlStatus();
            if (newBandwidthDrop) ShowBandwidthNotice();
            ApplyLanClipboardPermissions(dto);
            if (nativeSizeChanged) RefreshRemoteCursorImage();
            UpdateLockPin();
            UpdateDesktopPair(displaysChanged: true);
            SyncSessionVirtualDisplayMenu();
            UpdateKeyboardStatus();
            UpdateSmartMouseStatus(dto);
            SyncHostDisplaySettingsMenu();
            bool fpsChanged = _fpsPreference == OsmiumSettings.FollowHostFps && UpdateEffectiveFps();
            RefreshVideoParamsForRoute();
            if (dto.StreamWidth > 0 && dto.StreamHeight > 0 && _cachedStreamWidth <= 0)
            {
                _cachedStreamWidth = dto.StreamWidth;
                _cachedStreamHeight = dto.StreamHeight;
            }

            RefreshTargetMouseSamplingHz();
            RebuildDisplayTabsIfChanged();

            if (nativeSizeChanged && dto.NativeWidth > 0 && dto.NativeHeight > 0)
            {
                if (_targetScalePercent > 0 && _targetScalePercent < 100)
                {
                    (_targetCustomWidth, _targetCustomHeight) =
                        ScaledVideoSize(dto.NativeWidth, dto.NativeHeight, _targetScalePercent / 100.0);
                }
                SendUpdatedVideoParams();

                RebuildScaleOptions(dto.NativeWidth, dto.NativeHeight);
                if (!_firstVideoFrameSeen && dto.StreamWidth > 0 && dto.StreamHeight > 0)
                {
                    TryAdaptWindowSizeToHostAspect(dto.StreamWidth, dto.StreamHeight,
                        recenter: !_hasAdaptedToStreamAspect, markAdapted: true);
                }
            }
            else if (virtualModeChanged || fpsChanged)
            {
                SendUpdatedVideoParams();
            }

            HostLockedPillBorder.Visibility = dto.RequiresSecureDesktopInput
                ? Visibility.Visible
                : Visibility.Collapsed;
            HostLockedPill.Text = LocalizationService.GetString(
                dto.ScreenLocked ? "Session_ScreenLocked" : "Session_SecureDesktop");
            RestoreSavedSessionState();
            SyncPrivacyScreenMenu();
            if (dto.DesktopPair?.Active != true) SyncHdrAvailabilityFromHostStatus(dto.HostHdrEnabled);
            UpdateHostDriverStatusUi();

            SyncKeyboardHookAndCursorCapture();

            if (lastActionChanged)
            {
                if (dto.LastAction is "AUDIO_UPDATED" or "AUDIO_DRIVER_UNAVAILABLE" or
                    "VIRTUAL_SPEAKER_ROUTE_FAILED" or "VIRTUAL_AUDIO_ATTACH_FAILED")
                {
                    _virtualSpeakerEnabled = dto.VirtualSpeakerActive;
                    _isUpdatingUi = true;
                    try
                    {
                        VirtualSpeakerMenuItem.IsChecked = _virtualSpeakerEnabled;
                    }
                    finally
                    {
                        _isUpdatingUi = false;
                    }
                }

                string? noticeKey = dto.LastAction switch
                {
                    "SAS_SENT" => "Session_NoticeSasSent",
                    "SAS_NEEDS_ADMIN" => "Session_NoticeSasNeedsAdmin",
                    "TASKMGR_OPENED" => "Session_NoticeTaskMgrOpened",
                    "PRIVACY_SCREEN_UNAVAILABLE" => "Session_PrivacyScreenUnavailable",
                    "AUDIO_DRIVER_UNAVAILABLE" => "Session_NoticeAudioDriverUnavailable",
                    "VIRTUAL_AUDIO_ATTACH_FAILED" => "Session_NoticeVirtualAudioAttachFailed",
                    "VIRTUAL_SPEAKER_ROUTE_FAILED" => "Session_NoticeVirtualSpeakerFailed",
                    "DRIVER_INSTALLED" => "Session_NoticeDriverInstalled",
                    "DRIVER_INSTALL_FAILED" => "Session_NoticeDriverInstallFailed",
                    "DRIVER_UNINSTALLED" => "Session_NoticeDriverUninstalled",
                    "DRIVER_UNINSTALL_FAILED" => "Session_NoticeDriverUninstallFailed",
                    "DRIVER_MGMT_DISABLED" => "Session_NoticeDriverMgmtDisabled",
                    "DRIVER_MGMT_DENIED" => "Session_NoticeDriverMgmtDenied",
                    "DISPLAY_SETTING_UPDATED" => "Session_HostDisplayUpdated",
                    "DISPLAY_SETTING_FAILED" => "Session_HostDisplayFailed",
                    "VIDEO_ENCODER_RECOVERED" => "Session_NoticeHostVideoEncoderRecovered",
                    _ => null
                };
                if (!string.IsNullOrEmpty(noticeKey)) ShowTopToast(LocalizationService.GetString(noticeKey));
            }
            SyncLocalMicState(showNotice: !lastActionChanged ||
                dto.LastAction is not ("AUDIO_DRIVER_UNAVAILABLE" or "VIRTUAL_AUDIO_ATTACH_FAILED"));
            ShowWindowsFpsLimitNotice();
        }
        catch (Exception ex)
        {
            App.Engine.Logging.Warn($"Parse HostStatusJson failed: {ex.Message}");
        }
    }

    private void RestoreSavedSessionState()
    {
        if (_sessionRestoreDone || !_firstVideoFrameSeen || _clientHandle == IntPtr.Zero) return;
        _sessionRestoreDone = true;

        if (_pendingDisplaySwitchIndex < 0 && _displayIndex >= 0 && !IsViewingSessionVirtualDisplay &&
            FindAvailableDisplay(_displayIndex, _displayKey) is { } display)
        {
            SwitchToHostDisplay(display.Index, remember: false);
        }

        if (_privacyScreenWanted && _hostStatus.AllowPrivacyScreen && !_hostStatus.PrivacyScreenActive &&
            !_hostStatus.RequiresSecureDesktopInput)
        {
            NativeMethods.Osmium_ClientSendSystemAction(_clientHandle, 6);
        }
    }

    private void UpdateSessionProfileOverride(Action<RemoteSessionProfile> mutate)
    {
        if (IsViewOnly || string.IsNullOrWhiteSpace(_launchArgs.TargetDeviceId)) return;
        mutate(_profileOverrides);
        PruneMatchingGlobalDefaults(_profileOverrides, App.Engine.SettingsService.Settings);
        SaveSessionProfile();
    }

    private static void PruneMatchingGlobalDefaults(RemoteSessionProfile profile, OsmiumSettings s)
    {
        if (profile.TargetWidth.HasValue && profile.TargetHeight.HasValue &&
            profile.TargetWidth.Value == s.TargetWidth && profile.TargetHeight.Value == s.TargetHeight)
        {
            profile.TargetWidth = null;
            profile.TargetHeight = null;
        }
        if (profile.ScalePercent == s.ClientScalePercent) profile.ScalePercent = null;
        if (profile.Fps == s.Fps) profile.Fps = null;
        if (profile.AutoAdjustBitrate == s.AutoAdjustBitrate) profile.AutoAdjustBitrate = null;
        bool effectiveAutoBitrate = profile.AutoAdjustBitrate ?? s.AutoAdjustBitrate;
        if (effectiveAutoBitrate || profile.BitrateKbps == s.BitrateKbps) profile.BitrateKbps = null;
        if (profile.EnableHdr == s.EnableHdr) profile.EnableHdr = null;
        if (profile.EnableYuv444 == s.EnableYuv444) profile.EnableYuv444 = null;
        if (profile.EnableVsync == s.EnableVsync) profile.EnableVsync = null;
        if (profile.MouseMode == s.PreferredMouseMode) profile.MouseMode = null;
        if (profile.KeyboardMapping == RemoteKeyboardMapping.Physical) profile.KeyboardMapping = null;
        if (profile.PreferVirtualKeyboard == false) profile.PreferVirtualKeyboard = null;
        if (profile.VirtualSpeaker == s.MuteHostSpeakers) profile.VirtualSpeaker = null;
        if (profile.VirtualMic == false) profile.VirtualMic = null;
        if (profile.LocalMicDeviceId != null &&
            string.Equals(profile.LocalMicDeviceId, s.PreferredLocalMicDeviceId ?? string.Empty, StringComparison.Ordinal))
        {
            profile.LocalMicDeviceId = null;
        }
        if (profile.SharedClipboard == s.EnableSharedClipboard) profile.SharedClipboard = null;
        if (profile.FileTransfer == s.EnableFileTransfer) profile.FileTransfer = null;
        if (profile.PrivacyScreen == false) profile.PrivacyScreen = null;
        if (profile.SignOutAfterSession == false) profile.SignOutAfterSession = null;
    }

    private void SaveSessionProfile()
    {
        if (IsViewOnly || string.IsNullOrWhiteSpace(_launchArgs.TargetDeviceId)) return;
        _savedProfile = _profileOverrides.HasAnyOverride() ? _profileOverrides.Clone() : null;
        App.Engine.SettingsService.SaveSessionProfile(_launchArgs.TargetDeviceId, _profileOverrides.Clone());
    }

    private void ResetProfileMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (IsViewOnly || _isClosed || _remoteSessionEnded) return;
        var s = App.Engine.SettingsService.Settings;
        App.Engine.SettingsService.ClearSessionProfile(_launchArgs.TargetDeviceId);
        _savedProfile = null;
        _profileOverrides = new RemoteSessionProfile { IsSparse = true };

        bool keyboardMappingChanged = _keyboardMapping != RemoteKeyboardMapping.Physical;
        if (keyboardMappingChanged) ReleaseSessionKeyboard();

        _isUpdatingUi = true;
        try
        {
            _targetCustomWidth = s.TargetWidth;
            _targetCustomHeight = s.TargetHeight;
            _targetScalePercent = FollowsHostResolution ? 100 : Math.Clamp(s.ClientScalePercent, 25, 100);
            _hasSessionFpsOverride = false;
            _fpsPreference = s.Fps;
            UpdateEffectiveFps();
            _autoAdjustBitrate = s.AutoAdjustBitrate;
            _preferredBitrateKbps = s.BitrateKbps;
            _enableHdr = s.EnableHdr && _hostStatus.HostHdrEnabled;
            _enableYuv444 = s.EnableYuv444;
            _enableVsync = s.EnableVsync;
            _mouseMode = (int)s.PreferredMouseMode;
            if (!UsesLocalCursor) ClearRemoteCursorImage();
            _smartMouseStatus = null;
            _userPausedVirtualCapture = false;
            _keyboardMapping = RemoteKeyboardMapping.Physical;
            _preferVirtualKeyboard = false;
            _virtualSpeakerEnabled = s.MuteHostSpeakers;
            _micState = OsmiumMicState.Off;
            _selectedLocalMicId = s.PreferredLocalMicDeviceId ?? string.Empty;
            _sharedClipboardEnabled = s.EnableSharedClipboard;
            _fileTransferEnabled = s.EnableFileTransfer;
            _displayIndex = -1;
            _displayKey = null;
            _privacyScreenWanted = false;
            _signOutAfterSession = false;

            HdrMenuItem.IsChecked = _enableHdr;
            Yuv444MenuItem.IsChecked = _enableYuv444;
            VsyncMenuItem.IsChecked = _enableVsync;
            VirtualSpeakerMenuItem.IsChecked = _virtualSpeakerEnabled;
            UpdateMicMenuItem();
            RefreshLocalMicList();
            RefreshSessionClipboardControls();
            SyncSignOutMenu();
            if (!ShareClipboardFiles)
            {
                Volatile.Read(ref _auxChannel)?.CancelAllFileTransfers();
                _latestTransferStatusText = string.Empty;
            }
            UpdateMouseModeStatusLabel();
            UpdateKeyboardStatus();
            PopulateFpsMenu();
            RebuildScaleOptions(_lastScaleNativeW, _lastScaleNativeH);
            UpdateTransferStatusHintUi();
        }
        finally
        {
            _isUpdatingUi = false;
        }

        if (_clientHandle != IntPtr.Zero)
        {
            SendUpdatedVideoParams();
            NativeMethods.Osmium_ClientSetVsync(_clientHandle, _enableVsync ? 1 : 0);
            NativeMethods.Osmium_ClientSetMouseMode(_clientHandle, _mouseMode, _mouseMode != 1 ? 1 : 0);
            RequestVirtualAudio();
            if (_hostStatus.PrivacyScreenActive)
            {
                NativeMethods.Osmium_ClientSendSystemAction(_clientHandle, 7);
            }
        }
        DispatcherQueue.TryEnqueue(() =>
        {
            if (!_isClosed)
            {
                VideoInputSurface.Focus(FocusState.Programmatic);
                SyncKeyboardHookAndCursorCapture();
            }
        });
        SendAuxFeatureConfig();
        Volatile.Read(ref _clipboardSync)?.Check(refresh: true, refreshFiles: true);
        ShowTopToast(LocalizationService.GetString("Session_ToastProfileResetToGlobal"));
    }

    private void SyncHdrAvailabilityFromHostStatus(bool hostHdrEnabled)
    {
        bool firstSync = !_hasReceivedHostHdrStatus;
        bool wasAvailable = _hostHdrAvailable;
        _hasReceivedHostHdrStatus = true;
        _hostHdrAvailable = hostHdrEnabled;

        if (!hostHdrEnabled)
        {
            HdrMenuItem.IsEnabled = false;
            HdrMenuItem.Text =
                $"{LocalizationService.GetString("Session_HdrHeader")} ({LocalizationService.GetString("Session_HdrUnavailableShort")})";

            bool needNotifyReset = _enableHdr || HdrMenuItem.IsChecked;
            _enableHdr = false;
            _isUpdatingUi = true;
            try
            {
                HdrMenuItem.IsChecked = false;
            }
            finally
            {
                _isUpdatingUi = false;
            }

            if (needNotifyReset)
            {
                SendUpdatedVideoParams();
                if (!firstSync && wasAvailable)
                {
                    ShowTopToast(LocalizationService.GetString("Session_HdrRequiresHostHint"));
                }
            }

            return;
        }

        HdrMenuItem.IsEnabled = true;
        HdrMenuItem.Text = LocalizationService.GetString("Session_HdrHeader");

        if (firstSync)
        {
            _isUpdatingUi = true;
            try
            {
                HdrMenuItem.IsChecked = _enableHdr;
            }
            finally
            {
                _isUpdatingUi = false;
            }
        }
    }

    private void UpdateHostDriverStatusUi()
    {
        var dto = _hostStatus;
        if (dto.Displays.Count == 0 && !dto.HasUsbIpDriver && string.IsNullOrEmpty(dto.LastAction))
        {
            HostDriverStatusMenuItem.Text = LocalizationService.GetString("Session_DriverChecking");
        }
        else
        {
            string usbText =
                LocalizationService.GetString(
                    dto.HasUsbIpDriver ? "Session_DriverUsbReady" : "Session_DriverUsbMissing");
            string policyNote = LocalizationService.GetString(dto.AllowRemoteDriverMgmt
                ? "Session_DriverPolicyEnabled"
                : "Session_DriverPolicyDisabled");
            HostDriverStatusMenuItem.Text = $"{usbText} - {policyNote}";
        }

        RemoteInstallDriversMenuItem.IsEnabled = dto.AllowRemoteDriverMgmt;
        RemoteInstallDriversMenuItem.Text = LocalizationService.GetString(dto.HasUsbIpDriver
            ? "Session_RemoteReinstallDriver"
            : "Session_RemoteInstallDriver");
        RemoteUninstallDriversMenuItem.IsEnabled = dto.AllowRemoteDriverMgmt && dto.HasUsbIpDriver;
        RemoteUninstallDriversMenuItem.Text = LocalizationService.GetString("Session_RemoteUninstallDriver");
    }
}
