using System.Runtime.InteropServices;
using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Osmium.App.Controls;
using Osmium.App.Helpers;
using Osmium.App.Services;
using Osmium.App.Views;
using Osmium.Core.Models;
using Osmium.Core.Network;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.UI.WindowsAndMessaging;

namespace Osmium.App;

public sealed partial class MainWindow : Window
{
    private void MainWindow_AppWindowClosing(AppWindow sender, AppWindowClosingEventArgs args)
    {
        if (_forceExit) return;
        if (_isRemoteWindowLocked || _closingFileWindows)
        {
            args.Cancel = true;
            return;
        }

        if (!App.Engine.SettingsService.Settings.CloseToTray)
        {
            if (_fileTransferWindows.Count > 0 || !_fileWindowsStopped.IsCompleted)
            {
                args.Cancel = true;
                DispatcherQueue.TryEnqueue(ForceExit);
            }
            return;
        }
        if (App.Engine.SettingsService.Settings.LightweightBackgroundMode &&
            App.CurrentApp is { IsRemoteControlInProgress: false } &&
            _fileTransferWindows.Count == 0 && _fileWindowsStopped.IsCompleted)
        {
            App.HandingOffToLightweightTray = true;
            App.Engine.EasyTier.DetachForHandoff();
            return;
        }
        args.Cancel = true;
        HideToTray();
    }

    private void MainWindow_AppWindowChanged(AppWindow sender, AppWindowChangedEventArgs args)
    {
        if (_forceExit) return;
        SetPresentationPaused(!sender.IsVisible ||
            sender.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Minimized });
        if (_isRemoteWindowLocked)
        {
            if (sender.Presenter is OverlappedPresenter lockOp && lockOp.State == OverlappedPresenterState.Minimized)
            {
                lockOp.Restore();
                if (_hwnd != IntPtr.Zero)
                {
                    ShowWindow(_hwnd, SwRestore);
                }

                BringWindowToForeground();
            }

            return;
        }

        if (_isHiddenInTray || !App.Engine.SettingsService.Settings.HideToTrayOnMinimize) return;
        if (sender.Presenter is OverlappedPresenter op && op.State == OverlappedPresenterState.Minimized)
        {
            HideToTray();
        }
    }

    private Task<bool> ConfirmIncomingConnectionOnUiAsync(IncomingConnectEventArgs args, bool viewOnly,
        CancellationToken cancellation)
    {
        var tcs = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        if (!DispatcherQueue.TryEnqueue(async () =>
        {
            try
            {
                cancellation.ThrowIfCancellationRequested();
                string title = LocalizationService.GetString(viewOnly ? "Dialog_IncomingViewTitle" : "Dialog_IncomingTitle");
                string body = LocalizationService.Format(
                    viewOnly ? "Dialog_IncomingViewBody" : "Dialog_IncomingBody",
                    args.ClientName,
                    DeviceIdentity.FormatDeviceId(args.ClientDeviceId),
                    args.ObservedClientIp);

                if (App.Engine.Coordinator.IsClientSessionActive)
                {
                    tcs.TrySetResult(await ConfirmIncomingInSeparateWindowAsync(title, body, cancellation));
                    return;
                }

                if (_isHiddenInTray) RestoreFromTray();
                for (int i = 0; i < 15 && Content.XamlRoot == null; i++) await Task.Delay(30, cancellation);

                var dlg = new ContentDialog
                {
                    XamlRoot = Content.XamlRoot,
                    RequestedTheme = RootShellGrid.RequestedTheme,
                    Title = title,
                    Content = body,
                    PrimaryButtonText = LocalizationService.GetString("Dialog_Allow"),
                    CloseButtonText = LocalizationService.GetString("Dialog_Deny"),
                    DefaultButton = ContentDialogButton.Primary
                };
                using var registration = cancellation.Register(() => DispatcherQueue.TryEnqueue(() => dlg.Hide()));
                cancellation.ThrowIfCancellationRequested();
                var res = await dlg.ShowAsync();
                tcs.TrySetResult(!cancellation.IsCancellationRequested && res == ContentDialogResult.Primary);
            }
            catch
            {
                tcs.TrySetResult(false);
            }
        }))
        {
            tcs.TrySetResult(false);
        }

        return tcs.Task;
    }

    private async Task<bool> ConfirmIncomingInSeparateWindowAsync(string title, string message,
        CancellationToken cancellation, string? affirmative = null)
    {
        var answer = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var allow = new Button { Content = affirmative ?? LocalizationService.GetString("Dialog_Allow") };
        var deny = new Button { Content = LocalizationService.GetString("Dialog_Deny") };
        allow.Click += (_, _) => answer.TrySetResult(!cancellation.IsCancellationRequested);
        deny.Click += (_, _) => answer.TrySetResult(false);

        var actions = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            HorizontalAlignment = HorizontalAlignment.Right,
            Spacing = 8,
            Children = { allow, deny }
        };
        var body = new StackPanel
        {
            Padding = new Thickness(24),
            Spacing = 20,
            Children = { new TextBlock { Text = message, TextWrapping = TextWrapping.Wrap }, actions }
        };
        var titleBar = new Grid
        {
            Height = 38,
            Padding = new Thickness(14, 0, 140, 0),
            Background = new SolidColorBrush(Colors.Transparent),
            ColumnSpacing = 8,
            ColumnDefinitions =
            {
                new ColumnDefinition { Width = GridLength.Auto },
                new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) }
            }
        };
        var heading = new TextBlock
        {
            Text = title,
            FontSize = 12,
            FontWeight = FontWeights.SemiBold,
            VerticalAlignment = VerticalAlignment.Center,
            TextTrimming = TextTrimming.CharacterEllipsis
        };
        Grid.SetColumn(heading, 1);
        titleBar.Children.Add(new OsmiumLogoControl
        {
            Width = 16,
            Height = 16,
            VerticalAlignment = VerticalAlignment.Center
        });
        titleBar.Children.Add(heading);
        var root = new Grid
        {
            RequestedTheme = RootShellGrid.RequestedTheme,
            RowDefinitions =
            {
                new RowDefinition { Height = GridLength.Auto },
                new RowDefinition { Height = new GridLength(1, GridUnitType.Star) }
            },
            Children = { titleBar, body }
        };
        Grid.SetRow(body, 1);
        var prompt = new Window { Title = title, Content = root };
        bool closed = false;
        prompt.Closed += (_, _) =>
        {
            closed = true;
            answer.TrySetResult(false);
        };
        deny.Loaded += (_, _) => deny.Focus(FocusState.Programmatic);
        using var registration = cancellation.Register(() => answer.TrySetResult(false));
        try
        {
            if (prompt.AppWindow.Presenter is OverlappedPresenter presenter)
            {
                presenter.IsAlwaysOnTop = true;
                presenter.IsMaximizable = false;
                presenter.IsMinimizable = false;
            }

            try
            {
                prompt.SystemBackdrop = new MicaBackdrop();
            }
            catch
            {
                root.Background = (Brush)Application.Current.Resources["ApplicationPageBackgroundThemeBrush"];
            }
            ImmersiveWindowHelper.SetCustomTitleBar(prompt, titleBar);
            if (!prompt.ExtendsContentIntoTitleBar)
            {
                titleBar.Visibility = Visibility.Collapsed;
            }
            ImmersiveWindowHelper.ApplyImmersiveFrame(prompt, root.ActualTheme == ElementTheme.Dark);
            root.ActualThemeChanged += (_, _) =>
                ImmersiveWindowHelper.ApplyImmersiveFrame(prompt, root.ActualTheme == ElementTheme.Dark);
            WindowManagerHelper.ResizeWithDpi(prompt.AppWindow, prompt, 460, affirmative == null ? 250 : 330);
            WindowManagerHelper.CenterWindowOnScreen(prompt.AppWindow);
            if (!cancellation.IsCancellationRequested) prompt.Activate();
            return await answer.Task;
        }
        finally
        {
            if (!closed) prompt.Close();
        }
    }

    private async Task<bool> ConfirmShellOnUiAsync(string peer, bool direct, CancellationToken cancellation)
    {
        Osmium.Core.Interop.NativeMethods.Osmium_LocalConsent(1);
        try
        {
            return await ConfirmPortMappingOnUiAsync(peer, "127.0.0.1", 22, cancellation, shell: true, directShell: direct);
        }
        finally { Osmium.Core.Interop.NativeMethods.Osmium_LocalConsent(0); }
    }

    private Task<bool> RequestAdminTerminalOnUiAsync(CancellationToken cancellation)
    {
        var response = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        if (!DispatcherQueue.TryEnqueue(async () =>
        {
            bool entered = false;
            try
            {
                if (cancellation.IsCancellationRequested || !App.Engine.Coordinator.IsHostStreaming) return;
                Osmium.Core.Interop.NativeMethods.Osmium_LocalConsent(1);
                entered = true;
                if (_isHiddenInTray) RestoreFromTray();
                var dialog = new ContentDialog
                {
                    XamlRoot = Content.XamlRoot,
                    RequestedTheme = RootShellGrid.RequestedTheme,
                    Title = LocalizationService.GetString("Term_AdminHost"),
                    Content = LocalizationService.GetString("Term_AdminPrompt"),
                    PrimaryButtonText = LocalizationService.GetString("Term_AdminHost"),
                    CloseButtonText = LocalizationService.GetString("Dialog_Deny"),
                    DefaultButton = ContentDialogButton.Close
                };
                using var registration = cancellation.Register(() => DispatcherQueue.TryEnqueue(() => dialog.Hide()));
                if (await dialog.ShowAsync() != ContentDialogResult.Primary ||
                    cancellation.IsCancellationRequested || !App.Engine.Coordinator.IsHostStreaming) return;
                response.TrySetResult(ShellAssistanceWindow.OpenSystemTerminal());
            }
            catch { }
            finally
            {
                if (entered) Osmium.Core.Interop.NativeMethods.Osmium_LocalConsent(0);
                response.TrySetResult(false);
            }
        })) response.TrySetResult(false);
        return response.Task;
    }

    private Task<bool> ConfirmPortMappingOnUiAsync(string peer, string address, int port, CancellationToken cancellation) =>
        ConfirmPortMappingOnUiAsync(peer, address, port, cancellation, shell: false);

    private Task<bool> ConfirmPortMappingOnUiAsync(string peer, string address, int port, CancellationToken cancellation,
        bool shell, bool directShell = false)
    {
        var answer = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        if (!DispatcherQueue.TryEnqueue(async () =>
            {
                try
                {
                    if (cancellation.IsCancellationRequested)
                    {
                        answer.TrySetResult(false);
                        return;
                    }
                    if (_isHiddenInTray) RestoreFromTray();
                    string target = address.Contains(':') ? $"[{address}]:{port}" : $"{address}:{port}";
                    string title = LocalizationService.GetString(shell ? "Shell_ApprovalTitle" : "PortMapping_ApprovalTitle");
                    string message = shell
                        ? LocalizationService.Format(directShell ? "Shell_DirectApprovalMessageFmt" : "Shell_ApprovalMessageFmt", peer)
                        : LocalizationService.Format("PortMapping_ApprovalMessageFmt", peer, target);
                    var dialog = new ContentDialog
                    {
                        XamlRoot = Content.XamlRoot,
                        RequestedTheme = RootShellGrid.RequestedTheme,
                        Title = title,
                        Content = message,
                        PrimaryButtonText = LocalizationService.GetString("Dialog_Allow"),
                        CloseButtonText = LocalizationService.GetString("Dialog_Deny"),
                        DefaultButton = ContentDialogButton.Close
                    };
                    using var registration = cancellation.Register(() =>
                    {
                        answer.TrySetResult(false);
                        DispatcherQueue.TryEnqueue(() => dialog.Hide());
                    });
                    if (cancellation.IsCancellationRequested) return;
                    if (shell) _trayIcon?.ShowNotification(title, message);
                    var result = await dialog.ShowAsync();
                    answer.TrySetResult(result == ContentDialogResult.Primary);
                }
                catch
                {
                    answer.TrySetResult(false);
                }
            }))
        {
            answer.TrySetResult(false);
        }
        return answer.Task;
    }

    private Task<bool> ConfirmDriverActionOnUiAsync(bool isInstall, string peerName)
    {
        var tcs = new TaskCompletionSource<bool>();
        DispatcherQueue.TryEnqueue(async () =>
        {
            try
            {
                if (_isHiddenInTray) RestoreFromTray();
                for (int i = 0; i < 15 && Content.XamlRoot == null; i++) await Task.Delay(30);

                string actionWord =
                    LocalizationService.GetString(isInstall
                        ? "Dialog_DriverActionInstall"
                        : "Dialog_DriverActionUninstall");
                string body = LocalizationService.Format(
                    "Dialog_DriverConfirmBodyFmt",
                    string.IsNullOrWhiteSpace(peerName)
                        ? LocalizationService.GetString("Dialog_DefaultPeerName")
                        : peerName,
                    actionWord);

                var dlg = new ContentDialog
                {
                    XamlRoot = Content.XamlRoot,
                    RequestedTheme = RootShellGrid.RequestedTheme,
                    Title = LocalizationService.GetString("Dialog_DriverConfirmTitle"),
                    Content = body,
                    PrimaryButtonText = LocalizationService.GetString("Dialog_Allow"),
                    CloseButtonText = LocalizationService.GetString("Dialog_Deny"),
                    DefaultButton = ContentDialogButton.Close
                };
                var res = await dlg.ShowAsync();
                tcs.TrySetResult(res == ContentDialogResult.Primary);
            }
            catch
            {
                tcs.TrySetResult(false);
            }
        });
        return tcs.Task;
    }

    private void ContentViewport_SizeChanged(object sender, SizeChangedEventArgs e)
    {
        if (e.NewSize.Width > 0 && e.NewSize.Height > 0)
        {
            ContentViewport.Clip = new RectangleGeometry
            {
                Rect = new Windows.Foundation.Rect(0, 0, e.NewSize.Width, e.NewSize.Height)
            };
        }
    }

    private void NavView_SelectionChanged(NavigationView sender, NavigationViewSelectionChangedEventArgs args)
    {
        var selectedContainer = args.SelectedItemContainer ?? args.SelectedItem as NavigationViewItemBase;
        if (selectedContainer is not { Tag: string tag }) return;

        Type? pageType = tag switch
        {
            "DeviceOverview" => typeof(RemoteHomePage),
            var t when t.StartsWith("PeerDevice:", StringComparison.Ordinal) => typeof(PeerDevicePage),
            "RemoteConnect" => typeof(RemoteConnectPage),
            "QuickLaunch" => typeof(QuickLaunchPage),
            "GamepadMapper" => typeof(GamepadMapperPage),
            "PortMapping" => typeof(PortMappingPage),
            "LanDevices" or "LanLibrary" => typeof(LanDevicesPage),
            var t when t.StartsWith("LanDevice:", StringComparison.Ordinal) => typeof(LanDevicesPage),
            "MessageCenter" => typeof(MessageCenterPage),
            "Account" => typeof(AccountPage),
            "Settings" => typeof(SettingsPage),
            _ => null
        };
        if (pageType == null) return;

        object? parameter = null;
        if (tag == "Settings")
        {
            parameter = _pendingSettingsTab;
            _pendingSettingsTab = null;
        }
        else if (tag == "Account")
        {
            parameter = _pendingAccountTab;
            _pendingAccountTab = null;
        }
        else if (tag.StartsWith("PeerDevice:", StringComparison.Ordinal))
        {
            parameter = tag["PeerDevice:".Length..];
        }
        else if (tag == "LanLibrary")
        {
            parameter = true;
        }
        else if (tag.StartsWith("LanDevice:", StringComparison.Ordinal))
        {
            parameter = tag["LanDevice:".Length..];
        }

        NavigateSidebarPage(selectedContainer, pageType, parameter);
    }

    public void NavigateToLocalHome()
    {
        if (NavView.MenuItems.Contains(NavOverviewItem))
        {
            if (!Equals(NavView.SelectedItem, NavOverviewItem))
            {
                NavView.SelectedItem = NavOverviewItem;
            }
            else if (ContentFrame.Content is not RemoteHomePage)
            {
                NavigateSidebarPage(NavOverviewItem, typeof(RemoteHomePage), null);
            }
            return;
        }

        NavView.SelectedItem = null;
        if (ContentFrame.Content is not RemoteHomePage)
        {
            NavigateSidebarPage(NavOverviewItem, typeof(RemoteHomePage), null);
        }
    }

    public void NavigateToHostControl()
    {
        if (!SettingsPage.CanEditHostVideo) return;
        NavigateToSettings("CaptureSecurity");
    }

    private readonly Dictionary<string, (Window Window, FileTransferPage Page)> _fileTransferWindows =
        new(StringComparer.Ordinal);
    private bool _closingFileWindows;
    private Task _fileWindowsStopped = Task.CompletedTask;

    internal Task CloseFileTransferWindowsAsync()
    {
        _closingFileWindows = true;
        foreach (var (deviceId, entry) in _fileTransferWindows.ToArray())
        {
            StopFileTransfer(deviceId);
            entry.Window.Close();
        }
        return _fileWindowsStopped;
    }

    private void StopFileTransfer(string deviceId)
    {
        // A manually closed window may still be disconnecting when the tray exits.
        if (_fileTransferWindows.Remove(deviceId, out var entry))
            _fileWindowsStopped = Task.WhenAll(_fileWindowsStopped, entry.Page.StopAsync());
    }

    internal void NavigateToFileTransfer(string deviceId)
    {
        var account = App.Engine.AccountService;
        string owner = account.CurrentUserId;
        if (_closingFileWindows || _forceExit || string.IsNullOrEmpty(owner)) return;
        if (_fileTransferWindows.TryGetValue(deviceId, out var opened))
        {
            opened.Window.Activate();
            return;
        }

        var window = new Window { Title = LocalizationService.GetString("FileTransfer_Title") };
        var frame = new Frame();
        window.Content = frame;
        WindowManagerHelper.ResizeWithDpi(window.AppWindow, window, 1100, 720);
        frame.Navigate(typeof(FileTransferPage), new FileTransferLaunch(window, deviceId),
            new SuppressNavigationTransitionInfo());
        _fileTransferWindows.Add(deviceId, (window, (FileTransferPage)frame.Content));
        void CheckOwner()
        {
            if (account.CurrentUserId != owner)
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (_fileTransferWindows.TryGetValue(deviceId, out var active) && active.Window == window)
                        window.Close();
                });
        }
        window.Closed += (_, _) =>
        {
            account.SessionChanged -= CheckOwner;
            StopFileTransfer(deviceId);
        };
        account.SessionChanged += CheckOwner;
        CheckOwner();
        window.Activate();
    }

    public void NavigateToRemoteConnect()
    {
        NavView.SelectedItem = NavRemoteConnectItem;
    }

    public void NavigateToGamepadMapper()
    {
        NavView.SelectedItem = NavGamepadItem;
    }

    public void NavigateToAccount(string? initialTab = null)
    {
        _pendingAccountTab = initialTab;
        if (!Equals(NavView.SelectedItem, NavAccountItem))
        {
            NavView.SelectedItem = NavAccountItem;
        }
        else if (!string.IsNullOrEmpty(initialTab) && ContentFrame.Content is AccountPage ap)
        {
            _pendingAccountTab = null;
            ap.SelectTab(initialTab);
        }
    }

    public void NavigateToSettings(string? initialTab = null)
    {
        if (!SettingsPage.CanEditHostVideo &&
            string.Equals(initialTab, "CaptureSecurity", StringComparison.OrdinalIgnoreCase))
        {
            initialTab = "General";
        }

        _pendingSettingsTab = initialTab;
        if (!Equals(NavView.SelectedItem, NavSettingsItem))
        {
            NavView.SelectedItem = NavSettingsItem;
        }
        else if (!string.IsNullOrEmpty(initialTab) && ContentFrame.Content is SettingsPage sp)
        {
            _pendingSettingsTab = null;
            sp.SelectTab(initialTab);
        }
    }

    private const int SwShow = 5;
    private const int SwRestore = 9;
    private const uint SwpNoSize = 0x0001;
    private const uint SwpNoMove = 0x0002;
    private const uint SwpShowWindow = 0x0040;
    private static readonly IntPtr HwndTopmost = new(-1);
    private static readonly IntPtr HwndNoTopmost = new(-2);

    private static bool SetForegroundWindow(IntPtr hWnd) => PInvoke.SetForegroundWindow((HWND)hWnd);

    private static bool BringWindowToTop(IntPtr hWnd) => PInvoke.BringWindowToTop((HWND)hWnd);

    private static bool ShowWindow(IntPtr hWnd, int nCmdShow) => PInvoke.ShowWindow((HWND)hWnd, (SHOW_WINDOW_CMD)nCmdShow);

    private static bool IsIconic(IntPtr hWnd) => PInvoke.IsIconic((HWND)hWnd);

    private static IntPtr GetForegroundWindow() => (IntPtr)PInvoke.GetForegroundWindow();

    private static unsafe uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId)
    {
        lpdwProcessId = default;
        fixed (uint* pLpdwProcessId = &lpdwProcessId)
        {
            return PInvoke.GetWindowThreadProcessId((HWND)hWnd, pLpdwProcessId);
        }
    }

    private static bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach) =>
        PInvoke.AttachThreadInput(idAttach, idAttachTo, fAttach);

    private static bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int x, int y, int cx, int cy,
        uint uFlags) =>
        PInvoke.SetWindowPos((HWND)hWnd, (HWND)hWndInsertAfter, x, y, cx, cy, (SET_WINDOW_POS_FLAGS)uFlags);

    private static uint GetCurrentThreadId() => PInvoke.GetCurrentThreadId();
}
