using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Osmium.App.Services;

namespace Osmium.App.Views;

public sealed partial class RemoteSessionWindow
{
    private bool _signOutAfterSession;

    private bool CanChangeSignOut => _sessionMutuallyEstablished && TransferSessionReady &&
        _launchArgs.Encrypted && !_lanClipboardDenied && !string.IsNullOrWhiteSpace(_launchArgs.TargetDeviceId) &&
        _auxChannel?.AcknowledgedSignOut != null;

    private void SyncSignOutMenu()
    {
        bool supported = CanChangeSignOut;
        SignOutAfterSessionMenuItem.Text = LocalizationService.GetString(supported
            ? "Session_SignOutAfter" : "Session_SignOutUnavailable");
        SignOutAfterSessionMenuItem.IsEnabled = supported;
        SignOutAfterSessionMenuItem.IsChecked = supported && _signOutAfterSession;
    }

    private async void SignOutAfterSessionMenuItem_Click(object sender, RoutedEventArgs e)
    {
        var channel = _auxChannel;
        bool enable = SignOutAfterSessionMenuItem.IsChecked;
        SyncSignOutMenu();
        if (!CanChangeSignOut || channel == null || RootSessionGrid.XamlRoot == null) return;
        if (enable)
        {
            var dialog = new ContentDialog
            {
                XamlRoot = RootSessionGrid.XamlRoot,
                RequestedTheme = RootSessionGrid.ActualTheme,
                Title = LocalizationService.GetString("Session_SignOutAfter"),
                Content = LocalizationService.GetString("Session_SignOutConfirm"),
                PrimaryButtonText = LocalizationService.GetString("Dialog_Ok"),
                CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
                DefaultButton = ContentDialogButton.Close
            };
            _openFlyoutCount++;
            ReleaseCursorCapture(manualPause: false);
            ReleaseHeldRemoteInput(includeKeys: true);
            SyncKeyboardHookAndCursorCapture();
            try
            {
                if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
            }
            catch (System.Runtime.InteropServices.COMException) { return; }
            finally
            {
                _openFlyoutCount--;
                if (!_isClosed && !_remoteSessionEnded && _openFlyoutCount == 0)
                {
                    VideoInputSurface.Focus(FocusState.Programmatic);
                    SyncKeyboardHookAndCursorCapture();
                }
            }
        }
        if (!CanChangeSignOut || !ReferenceEquals(channel, _auxChannel)) return;
        _signOutAfterSession = enable;
        UpdateSessionProfileOverride(p => p.SignOutAfterSession = enable);
        SendAuxFeatureConfig();
        SyncSignOutMenu();
        await Task.Delay(1200);
        if (TransferSessionReady && ReferenceEquals(channel, _auxChannel) &&
            enable == _signOutAfterSession && channel.AcknowledgedSignOut != enable)
            ShowTopToast(LocalizationService.GetString("Session_SignOutPending"));
    }
}
