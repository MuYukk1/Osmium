using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Osmium.App.Services;
using Osmium.Core.Interop;

namespace Osmium.App.Views;

public sealed partial class SettingsPage
{
    private bool? _hidMaestroInstalled;
    private bool _updatingHidMaestro;
    private long _lastHidMaestroProbeMs;
    private int _hidMaestroProbeInFlight;
    private int _hidMaestroRerunPending;

    private static bool CanManageInputDrivers => !InputDriverSetup.IsBusy &&
        !App.Engine.Coordinator.IsHostSettingsLocked && !App.Engine.Coordinator.IsHostStreaming;

    private void RefreshInputDriverSettings()
    {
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
        if (!forceRescan && _hidMaestroInstalled.HasValue &&
            IsProbeFresh(Volatile.Read(ref _lastHidMaestroProbeMs), HeavyProbeCacheTtlMs))
            return;

        Interlocked.Exchange(ref _hidMaestroRerunPending, 1);
        if (Interlocked.CompareExchange(ref _hidMaestroProbeInFlight, 1, 0) != 0)
            return;

        _ = Task.Run(() =>
        {
            try
            {
                while (Interlocked.Exchange(ref _hidMaestroRerunPending, 0) != 0)
                {
                    bool? installed = null;
                    try
                    {
                        installed = HidMaestroInput.HasMatchingDrivers();
                        Interlocked.Exchange(ref _lastHidMaestroProbeMs, Environment.TickCount64);
                    }
                    catch
                    {
                    }

                    if (!installed.HasValue) continue;
                    bool captured = installed.Value;
                    DispatcherQueue.TryEnqueue(() =>
                    {
                        if (!IsLoaded) return;
                        _hidMaestroInstalled = captured;
                        ApplyHidMaestroUi();
                    });
                }
            }
            finally
            {
                Interlocked.Exchange(ref _hidMaestroProbeInFlight, 0);
                if (Volatile.Read(ref _hidMaestroRerunPending) != 0)
                {
                    DispatcherQueue.TryEnqueue(() =>
                    {
                        if (IsLoaded && !_presentationPaused) RefreshHidMaestroSetting(forceRescan: true);
                    });
                }
            }
        });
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
