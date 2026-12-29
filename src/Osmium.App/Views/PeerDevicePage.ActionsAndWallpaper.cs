using System.Numerics;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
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
    private async Task UpdateWallpaperAsync()
    {
        if (!_presenting || HeroWallpaperImage == null || HeroWallpaperBackImage == null) return;

        var dev = App.Engine.AccountService.FindPeerDevice(_targetDeviceId);
        bool isDark = ActualTheme == ElementTheme.Dark;
        bool isOffline = dev == null || !dev.IsOnline;
        bool isBlurred = dev is { IsBeingControlled: true };
        string? cachedPath = App.Engine.DeviceWallpapers.GetWallpaperPath(_targetDeviceId);
        string identity = WallpaperHelper.GetWallpaperIdentityKey(cachedPath);

        if (_appliedWallpaperDark == isDark &&
            _appliedWallpaperOffline == isOffline &&
            _appliedWallpaperBlurred == isBlurred &&
            string.Equals(_appliedWallpaperIdentity, identity, StringComparison.Ordinal) &&
            HeroWallpaperImage.Source != null)
        {
            return;
        }

        int version = ++_wallpaperVersion;

        var src = await WallpaperHelper.GetHeroWallpaperVariantAsync(
            isDark,
            grayscale: isOffline,
            blur: isBlurred,
            preferSecondary: true,
            decodeWidth: 1280,
            customImagePath: cachedPath);
        if (version != _wallpaperVersion || src == null) return;

        _appliedWallpaperDark = isDark;
        _appliedWallpaperOffline = isOffline;
        _appliedWallpaperBlurred = isBlurred;
        _appliedWallpaperIdentity = identity;

        ApplyHeroWallpaperWithTransition(src);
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

    private void ConnectInteractive_Click(object sender, RoutedEventArgs e)
        => _ = StartSameAccountConnectAsync(viewOnly: ReferenceEquals(sender, WallpaperConnectBtn) && _wallpaperViewOnly);

    private void ConnectViewOnly_Click(object sender, RoutedEventArgs e)
        => _ = StartSameAccountConnectAsync(viewOnly: true);

    private void ConnectTerminal_Click(object sender, RoutedEventArgs e)
        => _ = StartSameAccountConnectAsync(viewOnly: false, openTerminal: true);

    private async Task StartSameAccountConnectAsync(bool viewOnly, bool openTerminal = false)
    {
        var device = App.Engine.AccountService.FindPeerDevice(_targetDeviceId);
        if (_isConnecting || App.Engine.Coordinator.RemainingConnectCooldownMs > 0 ||
            device is not { IsComputerDevice: true, IsOnline: true, AllowRemote: true } ||
            (!viewOnly && !device.AllowInput))
        {
            UpdateDockCooldownState();
            return;
        }

        if (App.Engine.Coordinator.IsControllingDevice(_targetDeviceId))
        {
            await ShowErrorDialogAsync(LocalizationService.GetString("Conn_AlreadyControlling"));
            return;
        }

        _isConnecting = true;
        UpdateDockCooldownState();

        try
        {
            if (App.CurrentApp is not { } app) return;

            string targetId = _targetDeviceId;
            string targetName = string.IsNullOrWhiteSpace(PeerDeviceNameText.Text)
                ? DeviceIdentity.FormatDeviceId(targetId)
                : PeerDeviceNameText.Text;
            await app.RunRemoteConnectionAsync(targetName,
                (ui, token) => App.Engine.Coordinator.ConnectToSameAccountDeviceAsync(targetId, viewOnly, token, ui),
                openTerminal: openTerminal);
        }
        catch (Exception ex)
        {
            await ShowErrorDialogAsync(ex.Message);
        }
        finally
        {
            _isConnecting = false;
            UpdateDockCooldownState();
        }
    }

    private bool CanDisconnectPeer() =>
        _displayedSession != null && App.Engine.AccountService.IsLoggedIn && App.Engine.Signaling.SupportsPeerSessionActions;

    private bool CanBlacklistController(AccountDeviceDto? device) =>
        device is { IsComputerDevice: true } && CanDisconnectPeer() &&
        !App.Engine.AccountService.IsLocked && !IsSelfAccountController(device) &&
        !string.IsNullOrWhiteSpace(device.ControllerUserId);

    private async void DisconnectPeerSession_Click(object sender, RoutedEventArgs e)
    {
        if (_displayedSession is { } target) await ApplyPeerActionAsync(target, blacklist: false);
    }

    private async Task ApplyPeerActionAsync(PeerSessionTarget target, bool blacklist)
    {
        var account = App.Engine.AccountService;
        string userId = account.CurrentUserId;
        var device = account.FindPeerDevice(_targetDeviceId);
        if (!BannerDisconnectBtn.IsEnabled) return;
        BannerDisconnectBtn.IsEnabled = MenuBlacklistControllerItem.IsEnabled = false;
        try
        {
            PeerSessionResult outcome;
            if (PeerSessionTarget.From(device) != target) outcome = PeerSessionResult.Changed;
            else if (!CanDisconnectPeer() || blacklist && !CanBlacklistController(device))
                outcome = PeerSessionResult.Failed;
            else outcome = await App.Engine.Signaling.SendPeerSessionActionAsync(target, blacklist);

            if (account.CurrentUserId != userId) return;
            var refresh = account.RefreshDevicesAsync();
            if (outcome != PeerSessionResult.Applied && IsLoaded && _targetDeviceId == target.HostDeviceId)
            {
                await ShowErrorDialogAsync(LocalizationService.GetString(outcome switch
                {
                    PeerSessionResult.Changed => "Peer_ControllerChanged",
                    PeerSessionResult.Unconfirmed => "Peer_ActionUnconfirmed",
                    _ => "Peer_ActionFailed"
                }));
            }
            await refresh;
        }
        finally { BannerDisconnectBtn.IsEnabled = MenuBlacklistControllerItem.IsEnabled = true; }
    }

    private void ToggleExtendedDisplay_Click(object sender, RoutedEventArgs e)
        => _ = ToggleExtendedDisplayAsync();

    private async Task ToggleExtendedDisplayAsync()
    {
        if (_isConnecting || XamlRoot == null) return;

        if (App.Engine.Coordinator.IsDeviceExtendedDisplayActive(_targetDeviceId))
        {
            App.Engine.Coordinator.DisconnectExtendedDisplayByDevice(_targetDeviceId);
            RefreshPeerDeviceState();
            return;
        }

        var dev = App.Engine.AccountService.FindPeerDevice(_targetDeviceId);
        if (dev == null || !dev.IsOnline || !P2PCoordinator.CanInviteAsExtendedDisplay(dev)) return;

        _isConnecting = true;
        RefreshPeerDeviceState();

        using var cts = new CancellationTokenSource();
        try
        {
            var inviteTask = App.Engine.Coordinator.InviteDeviceAsExtendedDisplayAsync(_targetDeviceId, cts.Token);

            var progressRing = new ProgressRing
            {
                IsActive = true,
                Width = 22,
                Height = 22,
                VerticalAlignment = VerticalAlignment.Center
            };
            var statusText = new TextBlock
            {
                Text = LocalizationService.Format("ExtDisplay_InvitingMsgFmt", dev.DeviceName),
                FontSize = 13,
                TextWrapping = TextWrapping.Wrap,
                VerticalAlignment = VerticalAlignment.Center
            };
            var statusRow = new Grid { ColumnSpacing = 12, MinWidth = 300, MaxWidth = 420 };
            statusRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            statusRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            Grid.SetColumn(progressRing, 0);
            Grid.SetColumn(statusText, 1);
            statusRow.Children.Add(progressRing);
            statusRow.Children.Add(statusText);

            var dlg = new ContentDialog
            {
                XamlRoot = XamlRoot,
                RequestedTheme = ActualTheme,
                Title = LocalizationService.GetString("ExtDisplay_InvitingTitle"),
                Content = statusRow,
                CloseButtonText = LocalizationService.GetString("Assist_CancelBtn"),
                DefaultButton = ContentDialogButton.Close
            };

            bool userCancelled = false;
            bool closedProgrammatically = false;
            dlg.Closing += (_, _) =>
            {
                if (!closedProgrammatically)
                {
                    userCancelled = true;
                    cts.Cancel();
                }
            };

            var dialogTask = dlg.ShowAsync().AsTask();
            var finished = await Task.WhenAny(inviteTask, dialogTask);
            if (finished == inviteTask)
            {
                var (ok, code, fallbackMsg) = await inviteTask;
                closedProgrammatically = true;
                dlg.Hide();
                await dialogTask;
                if (!ok && !userCancelled)
                {
                    await ShowErrorDialogAsync(FormatExtendedDisplayError(code, fallbackMsg));
                }
            }
            else
            {
                await dialogTask;
                var (ok, code, fallbackMsg) = await inviteTask;
                if (!ok && !userCancelled)
                {
                    await ShowErrorDialogAsync(FormatExtendedDisplayError(code, fallbackMsg));
                }
            }
        }
        catch (Exception ex)
        {
            await ShowErrorDialogAsync(ex.Message);
        }
        finally
        {
            _isConnecting = false;
            RefreshPeerDeviceState();
        }
    }

    internal static string FormatExtendedDisplayError(string code, string fallback)
    {
        return code switch
        {
            "DECLINED" or "USER_DECLINED" => LocalizationService.GetString("ExtDisplay_ErrDeclined"),
            "TIMEOUT" => LocalizationService.GetString("ExtDisplay_ErrTimeout"),
            "DEVICE_OFFLINE" => LocalizationService.GetString("ExtDisplay_ErrOffline"),
            "DRIVER_UNAVAILABLE" or "VIRTUAL_DISPLAY_DRIVER_UNAVAILABLE" => LocalizationService.GetString("ExtDisplay_ErrDriver"),
            "LIMIT_REACHED" or "HOST_BUSY" => LocalizationService.GetString("ExtDisplay_ErrLimit"),
            "ACCOUNT_AUTH_REQUIRED" or "SAME_ACCOUNT_REQUIRED" or "FORBIDDEN" => LocalizationService.GetString("ExtDisplay_ErrAccount"),
            _ => string.IsNullOrWhiteSpace(fallback) ? code : fallback
        };
    }

    private async void BlacklistController_Click(object sender, RoutedEventArgs e)
    {
        var account = App.Engine.AccountService;
        string targetDeviceId = _targetDeviceId;
        string userId = account.CurrentUserId;
        var device = account.FindPeerDevice(targetDeviceId);
        if (XamlRoot is not { } root || _displayedSession is not { } target ||
            PeerSessionTarget.From(device) != target || !CanBlacklistController(device)) return;

        var confirm = new ContentDialog
        {
            XamlRoot = root,
            RequestedTheme = ActualTheme,
            Title = LocalizationService.GetString("Peer_BlockControllerTitle"),
            Content = new TextBlock
            {
                Text = LocalizationService.GetString("Peer_BlockControllerExplanation"),
                TextWrapping = TextWrapping.Wrap
            },
            PrimaryButtonText = LocalizationService.GetString("Peer_BlacklistControllerBtn"),
            CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
            DefaultButton = ContentDialogButton.Close
        };
        if (await confirm.ShowAsync() != ContentDialogResult.Primary ||
            XamlRoot != root || _targetDeviceId != targetDeviceId || account.CurrentUserId != userId) return;

        await ApplyPeerActionAsync(target, blacklist: true);
    }

    private async void RenamePeerDevice_Click(object sender, RoutedEventArgs e)
    {
        if (XamlRoot == null || App.Engine.Coordinator.IsHostStreaming) return;
        var dev = App.Engine.AccountService.FindPeerDevice(_targetDeviceId);
        if (dev == null) return;

        var (updated, _) = await DeviceRenameDialogHelper.ShowAsync(XamlRoot, ActualTheme, dev);
        if (updated)
        {
            RefreshPeerDeviceState();
            App.MainWindowInstance?.SyncSameAccountPeerNavItems();
        }
    }

    private async void EditDeviceAnnotations_Click(object sender, RoutedEventArgs e)
    {
        var account = App.Engine.AccountService;
        if (XamlRoot is { } root && account.IsLoggedIn && !account.IsLocked &&
            !App.Engine.Coordinator.IsHostStreaming && account.FindPeerDevice(_targetDeviceId) is { } device)
            await DeviceAnnotationDialogHelper.ShowAsync(root, ActualTheme, device);
    }

    private void CopyDeviceId_Click(object sender, RoutedEventArgs e)
    {
        var dp = new DataPackage();
        dp.SetText(DeviceIdentity.FormatDeviceId(_targetDeviceId));
        Clipboard.SetContent(dp);
    }

    private async void RefreshDevice_Click(object sender, RoutedEventArgs e)
    {
        await App.Engine.AccountService.RefreshDevicesAsync();
    }

    private void ManageDevices_Click(object sender, RoutedEventArgs e)
        => App.MainWindowInstance?.NavigateToSettings("Devices");

    private void PowerWake_Click(object sender, RoutedEventArgs e)
        => _ = ExecuteRemotePowerActionAsync("wake", requireConfirm: false);

    private void PowerRestart_Click(object sender, RoutedEventArgs e)
        => _ = ExecuteRemotePowerActionAsync("restart", requireConfirm: true);

    private void PowerShutdown_Click(object sender, RoutedEventArgs e)
        => _ = ExecuteRemotePowerActionAsync("shutdown", requireConfirm: true);

    private async Task ExecuteRemotePowerActionAsync(string action, bool requireConfirm)
    {
        if (_isPowerBusy || XamlRoot == null) return;
        var dev = App.Engine.AccountService.FindPeerDevice(_targetDeviceId);
        if (dev == null || !dev.IsComputerDevice || !dev.AllowRemotePower) return;

        _isPowerBusy = true;
        UpdateDockPowerState(dev);
        try
        {
            await RemotePowerDialogHelper.ExecuteAsync(XamlRoot, ActualTheme, dev, action, requireConfirm);
        }
        finally
        {
            _isPowerBusy = false;
            RefreshPeerDeviceState();
        }
    }

    private async Task ShowErrorDialogAsync(string message)
    {
        if (XamlRoot == null) return;
        var dlg = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = LocalizationService.GetString("Assist_ErrorTitle"),
            Content = new ScrollViewer
            {
                MaxHeight = 260,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                Content = new TextBlock
                {
                    Text = message,
                    FontSize = 13,
                    TextWrapping = TextWrapping.Wrap,
                    IsTextSelectionEnabled = true,
                    MinWidth = 300,
                    MaxWidth = 420
                }
            },
            CloseButtonText = LocalizationService.GetString("Assist_OkBtn"),
            DefaultButton = ContentDialogButton.Close
        };
        await dlg.ShowAsync();
    }
}
