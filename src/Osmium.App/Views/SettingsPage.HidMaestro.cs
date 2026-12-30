using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Osmium.App.Services;
using Osmium.Core.Interop;

namespace Osmium.App.Views;

public sealed partial class SettingsPage
{
    private bool? _hidMaestroInstalled;
    private bool _updatingHidMaestro;

    private static bool CanManageInputDrivers => !InputDriverSetup.IsBusy &&
        !App.Engine.Coordinator.IsHostSettingsLocked && !App.Engine.Coordinator.IsHostStreaming;

    private void RefreshInputDriverSettings()
    {
        if (!_tabLoaded[CaptureSecurityTabIndex])
        {
            _hidMaestroProbe.Invalidate();
            _driverStatusProbe.Invalidate();
            return;
        }
        RefreshHidMaestroSetting(forceRescan: true);
        RefreshHostDriverRowStatus(force: true);
    }

    private void ApplyHidMaestroUi()
    {
        if (HostHidMaestroSwitch == null) return;
        var settings = App.Engine.SettingsService.Settings;
        bool known = _hidMaestroInstalled.HasValue;
        bool installed = _hidMaestroInstalled ?? false;
        bool enabled = settings.HostAllowHidMaestro && installed;
        HostHidMaestroSwitch.IsEnabled = CanManageInputDrivers && (enabled ||
            (settings.HostAllowInputControl && settings.HostAllowVirtualKeyboard && HidMaestroInput.IsSupported));
        UninstallHidMaestroBtn.Visibility = installed ? Visibility.Visible : Visibility.Collapsed;
        UninstallHidMaestroBtn.IsEnabled = CanManageInputDrivers && installed;
        _updatingHidMaestro = true;
        try { HostHidMaestroSwitch.IsOn = enabled; }
        finally { _updatingHidMaestro = false; }
        RowHostHidMaestro.Description = !HidMaestroInput.IsSupported
            ? LocalizationService.GetString("Host_HidMaestroPlatform")
            : !known
                ? string.Empty
                : LocalizationService.GetString(
                    !installed ? "Host_HidMaestroMissing" :
                    !HidMaestroInput.CanRun ? "Host_HidMaestroAdmin" : "Host_HidMaestroDesc");
    }

    private void RefreshHidMaestroSetting(bool forceRescan = false)
    {
        if (HostHidMaestroSwitch == null) return;
        ApplyHidMaestroUi();
        _hidMaestroProbe.Request(forceRescan,
            () =>
            {
                bool installed = HidMaestroInput.HasMatchingDrivers();
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (!IsLoaded) return;
                    _hidMaestroInstalled = installed;
                    ApplyHidMaestroUi();
                });
                return true;
            },
            () => DispatcherQueue.TryEnqueue(() => RefreshHidMaestroSetting(forceRescan: true)));
    }

    private async void HostHidMaestroSwitch_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading || _updatingHidMaestro) return;
        var settings = App.Engine.SettingsService.Settings;
        bool enable = HostHidMaestroSwitch.IsOn;
        if (!CanManageInputDrivers || (enable && (!settings.HostAllowVirtualKeyboard || !settings.HostAllowInputControl)))
        {
            ApplyHidMaestroUi();
            return;
        }

        bool installed = _hidMaestroInstalled ?? await Task.Run(HidMaestroInput.HasMatchingDrivers);
        _hidMaestroInstalled = installed;
        if (enable && !installed)
        {
            await InputDriverSetup.ExecuteAsync(InputDrivers.HidMaestro, install: true);
            return;
        }

        settings.HostAllowHidMaestro = enable;
        settings.AutoInstallHidMaestro = enable;
        App.Engine.SettingsService.SaveSettings();
        ApplyHidMaestroUi();
    }

    private async void UninstallHidMaestroBtn_Click(object sender, RoutedEventArgs e) =>
        await ConfirmInputDriverRemovalAsync(InputDrivers.HidMaestro);
}
