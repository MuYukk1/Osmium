using System.Diagnostics.CodeAnalysis;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Osmium.App.Services;
using Osmium.Core.Models;
using Osmium.Core.Network;

namespace Osmium.App.Views;

public sealed partial class PeerDevicePage
{
    private string? _remoteUpdateTarget;
    private string? _remoteUpdateProgressKey;

    private static bool CanUpdatePeer([NotNullWhen(true)] AccountDeviceDto? device) =>
        device is { IsOnline: true, SupportsRemoteUpdate: true } &&
        App.Engine.AccountService.IsLoggedIn && !App.Engine.AccountService.IsLocked &&
        device.DeviceId != App.Engine.SettingsService.Identity.DeviceId;

    private void UpdateRemoteUpdateMenu(AccountDeviceDto? device)
    {
        var visible = CanUpdatePeer(device) ? Visibility.Visible : Visibility.Collapsed;
        MenuRemoteUpdateCheckItem.Visibility = FlyoutRemoteUpdateCheck.Visibility = visible;
        MenuRemoteUpdateItem.Visibility = FlyoutRemoteUpdate.Visibility = visible;
        MenuRemoteUpdateCheckItem.IsEnabled = FlyoutRemoteUpdateCheck.IsEnabled =
            MenuRemoteUpdateItem.IsEnabled = FlyoutRemoteUpdate.IsEnabled = _remoteUpdateTarget == null;
        bool pending = _remoteUpdateTarget == _targetDeviceId && _remoteUpdateProgressKey != null;
        RemoteUpdateSpinner.IsActive = pending;
        RemoteUpdateProgress.Visibility = pending ? Visibility.Visible : Visibility.Collapsed;
        if (pending) RemoteUpdateProgressText.Text = LocalizationService.GetString(_remoteUpdateProgressKey!);
    }

    private async void RemoteUpdateCheck_Click(object sender, RoutedEventArgs e) => await RequestRemoteUpdateAsync(true);

    private async void RemoteUpdate_Click(object sender, RoutedEventArgs e) => await RequestRemoteUpdateAsync(false);

    private async Task RequestRemoteUpdateAsync(bool checkFirst)
    {
        var account = App.Engine.AccountService;
        var device = account.FindPeerDevice(_targetDeviceId);
        var root = XamlRoot;
        if (_remoteUpdateTarget != null || root == null || !CanUpdatePeer(device)) return;

        string id = device.DeviceId;
        long generation = account.LoginGeneration;
        bool IsCurrent() => IsLoaded && _presenting && XamlRoot == root && _targetDeviceId == id &&
            account.LoginGeneration == generation && account.IsLoggedIn && !account.IsLocked;
        void Progress(string? key)
        {
            _remoteUpdateProgressKey = key;
            UpdateRemoteUpdateMenu(account.FindPeerDevice(_targetDeviceId));
        }
        async Task NotifyAsync(string text)
        {
            Progress(null);
            if (IsCurrent()) await CreateRemoteUpdateDialog(root, text).ShowAsync();
        }

        _remoteUpdateTarget = id;
        try
        {
            string? expectedVersion = null;
            string message = LocalizationService.Format("Peer_RemoteUpdateConfirm", device.DeviceName);
            if (checkFirst || device.IsBeingControlled)
            {
                Progress("About_CheckingUpdate");
                var check = await account.CheckDeviceUpdateAsync(id);
                if (!IsCurrent()) return;
                message = DescribeUpdateResult(device, check, checking: true);
                if (!check.Ok || check.Data is not { Status: "available", LatestVersion: { Length: > 0 } latest })
                {
                    await NotifyAsync(message);
                    return;
                }
                if (!check.Data.ServerEstimate) expectedVersion = latest;
            }

            var current = account.FindPeerDevice(id);
            if (!IsCurrent()) return;
            if (!CanUpdatePeer(current))
            {
                await NotifyAsync(LocalizationService.GetString("Peer_RemoteUpdateUnavailable"));
                return;
            }
            var session = PeerSessionTarget.From(current);
            if (current.IsBeingControlled)
            {
                if (session == null || session.ControllerDeviceId != App.Engine.SettingsService.Identity.DeviceId ||
                    !IsSelfAccountController(current) || !App.Engine.Coordinator.IsControllingDevice(id) ||
                    !App.Engine.Signaling.SupportsPeerSessionActions)
                {
                    await NotifyAsync(message + "\n\n" + LocalizationService.GetString("Peer_RemoteUpdateBusy"));
                    return;
                }
                message += "\n\n" + LocalizationService.GetString("Peer_RemoteUpdateDisconnect");
            }

            Progress(null);
            var confirm = CreateRemoteUpdateDialog(root,
                message + "\n\n" + LocalizationService.GetString("Peer_RemoteUpdateNotice"));
            confirm.PrimaryButtonText = LocalizationService.GetString("Peer_RemoteUpdateInstall");
            confirm.CloseButtonText = LocalizationService.GetString("Dialog_Cancel");
            if (await confirm.ShowAsync() != ContentDialogResult.Primary || !IsCurrent()) return;

            current = account.FindPeerDevice(id);
            if (!CanUpdatePeer(current))
            {
                await NotifyAsync(LocalizationService.GetString("Peer_RemoteUpdateUnavailable"));
                return;
            }
            if (session != PeerSessionTarget.From(current) || current.IsBeingControlled != (session != null))
            {
                await NotifyAsync(LocalizationService.GetString("Peer_ControllerChanged"));
                return;
            }
            Progress("Peer_RemoteUpdateSending");
            if (session != null)
            {
                var outcome = await App.Engine.Signaling.SendPeerSessionActionAsync(session, blacklist: false);
                if (!IsCurrent()) return;
                if (outcome != PeerSessionResult.Applied)
                {
                    await NotifyAsync(LocalizationService.GetString(outcome switch
                    {
                        PeerSessionResult.Changed => "Peer_ControllerChanged",
                        PeerSessionResult.Unconfirmed => "Peer_ActionUnconfirmed",
                        _ => "Peer_ActionFailed"
                    }));
                    return;
                }
                var refresh = await account.RefreshDevicesAsync();
                if (!IsCurrent()) return;
                current = account.FindPeerDevice(id);
                if (!refresh.Ok || !CanUpdatePeer(current) || current.IsBeingControlled)
                {
                    await NotifyAsync(LocalizationService.GetString("Peer_RemoteUpdateBusy"));
                    return;
                }
            }

            var reply = await account.RequestDeviceUpdateAsync(id, expectedVersion);
            await NotifyAsync(DescribeUpdateResult(device, reply, checking: false));
        }
        catch (Exception ex)
        {
            App.Engine.Logging.Warn($"Remote update request failed ({ex.GetType().Name}).");
        }
        finally
        {
            _remoteUpdateTarget = null;
            Progress(null);
        }
    }

    private static string DescribeUpdateResult(AccountDeviceDto device, AccountApiResult<AccountDeviceUpdateResultData> reply,
        bool checking)
    {
        if (reply.HttpStatusCode == 429) return LocalizationService.GetString("Acc_ErrRateLimited");
        var result = reply.Ok ? reply.Data : null;
        string message;
        if (result is { Status: "available" or "manual", CurrentVersion: { Length: > 0 } current,
            LatestVersion: { Length: > 0 } latest })
        {
            message = LocalizationService.Format("Peer_RemoteUpdateAvailable", device.DeviceName, current, latest);
            if (result.Status == "manual") message += "\n" + LocalizationService.GetString("Peer_RemoteUpdateManual");
        }
        else
        {
            message = LocalizationService.GetString(result?.Status switch
            {
                "started" => "Peer_RemoteUpdateStarted",
                "current" => "Peer_RemoteUpdateCurrent",
                "manual" => "Peer_RemoteUpdateManual",
                "changed" => "Peer_RemoteUpdateChanged",
                "unknown_arch" => "Peer_RemoteUpdateUnknownArch",
                "busy" => "Peer_RemoteUpdateBusy",
                "unavailable" => "Peer_RemoteUpdateUnavailable",
                "unconfirmed" => "Peer_RemoteUpdateUnconfirmed",
                _ when reply.HttpStatusCode == 0 => "Peer_RemoteUpdateUnconfirmed",
                _ => checking ? "About_CheckUpdateFailed" : "Peer_RemoteUpdateFailed"
            });
            if (result?.CurrentVersion is { Length: > 0 } version)
                message = LocalizationService.Format("Peer_RemoteUpdateVersion", device.DeviceName, version) + "\n" + message;
        }
        if (result?.ServerEstimate == true && result.Status != "unknown_arch")
            message += "\n\n" + LocalizationService.GetString("Peer_RemoteUpdateEstimate");
        return message;
    }

    private ContentDialog CreateRemoteUpdateDialog(XamlRoot root, string message) => new()
    {
        XamlRoot = root,
        RequestedTheme = ActualTheme,
        Title = LocalizationService.GetString("Peer_RemoteUpdate"),
        Content = new TextBlock { Text = message, TextWrapping = TextWrapping.Wrap, MaxWidth = 400 },
        CloseButtonText = LocalizationService.GetString("Assist_OkBtn"),
        DefaultButton = ContentDialogButton.Close
    };
}
