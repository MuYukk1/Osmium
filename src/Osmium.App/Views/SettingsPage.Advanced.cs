using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Osmium.App.Services;

namespace Osmium.App.Views;

public sealed partial class SettingsPage : Page
{
    private bool _showingAdvancedUnlockDialog;

    private void ApplyAdvancedLocalization()
    {
        if (RowAllowCaptureSettings == null) return;
        RowAllowCaptureSettings.Title = LocalizationService.GetString("Adv_AllowCaptureSettings");
        RowAllowCaptureSettings.Description = LocalizationService.GetString("Adv_AllowCaptureSettingsDesc");
        RowAdvancedEnable.Title = LocalizationService.GetString("Adv_EnableTitle");
        RowAdvancedReset.Title = LocalizationService.GetString("Adv_ResetTitle");
        ResetAdvancedDefaultsBtn.Content = LocalizationService.GetString("Adv_ResetBtn");

        SecAdvP2pTitle.Text = LocalizationService.GetString("Adv_SecP2p");
        RowAdvStunProbeTimeout.Title = LocalizationService.GetString("Adv_StunProbeTimeout");
        RowAdvP2pPunchTimeout.Title = LocalizationService.GetString("Adv_P2pPunchTimeout");
        RowAdvP2pMaxAttempts.Title = LocalizationService.GetString("Adv_P2pMaxAttempts");
        RowAdvKcpMode.Title = LocalizationService.GetString("Adv_KcpMode");
        RowAdvKcpInterval.Title = LocalizationService.GetString("Adv_KcpInterval");
        RowAdvKcpMinRto.Title = LocalizationService.GetString("Adv_KcpMinRto");
        RowAdvKcpWndSize.Title = LocalizationService.GetString("Adv_KcpWndSize");

        SecAdvRelayTitle.Text = LocalizationService.GetString("Adv_SecRelay");
        RowAdvRelayAutoUpgrade.Title = LocalizationService.GetString("Adv_RelayAutoUpgrade");
        RowAdvRelayUpgradeDelay.Title = LocalizationService.GetString("Adv_RelayUpgradeDelay");
        RowAdvRelayUpgradeInterval.Title = LocalizationService.GetString("Adv_RelayUpgradeInterval");
        RowAdvRelayMaxVideoQueue.Title = LocalizationService.GetString("Adv_RelayMaxVideoQueue");
        RowAdvRelaySendWindow.Title = LocalizationService.GetString("Adv_RelaySendWindow");
        RowAdvRelayConnectTimeout.Title = LocalizationService.GetString("Adv_RelayConnectTimeout");
        RowAdvRelaySilenceTimeout.Title = LocalizationService.GetString("Adv_RelaySilenceTimeout");
        RowAdvRelayMaxBitrate.Title = LocalizationService.GetString("Adv_RelayMaxBitrate");

        SecAdvRenderTitle.Text = LocalizationService.GetString("Adv_SecRender");
        RowAdvSwapChainBuffers.Title = LocalizationService.GetString("Adv_SwapChainBuffers");
        RowAdvPresentSyncMode.Title = LocalizationService.GetString("Adv_PresentSyncMode");
        RowAdvSwDecodeThreads.Title = LocalizationService.GetString("Adv_SwDecodeThreads");
        RowAdvHostGpuZeroCopy.Title = LocalizationService.GetString("Adv_HostGpuZeroCopy");
        RowAdvHostFecMode.Title = LocalizationService.GetString("Adv_HostFecMode");
        RowAdvHostCaptureMode.Title = LocalizationService.GetString("Adv_HostCaptureMode");

        LocalizationService.SetComboItems(AdvKcpModeCombo,
            ("Adv_KcpModeAuto", "0"),
            ("Adv_KcpModeDisabled", "1"));
        LocalizationService.SetComboItems(AdvSwapChainBuffersCombo,
            ("Adv_SwapChain2", "2"),
            ("Adv_SwapChain3", "3"));
        LocalizationService.SetComboItems(AdvPresentSyncModeCombo,
            ("Adv_PresentFollowVsync", "0"),
            ("Adv_PresentImmediate", "1"),
            ("Adv_PresentForceVsync", "2"));
        LocalizationService.SetComboItems(AdvHostFecModeCombo,
            ("Adv_HostFecAuto", "0"),
            ("Adv_HostFecOff", "1"));
        LocalizationService.SetComboItems(AdvHostCaptureModeCombo,
            ("Adv_HostCaptureDxgi", "0"),
            ("Adv_HostCaptureGdi", "1"));
    }

    private void LoadAdvancedValues()
    {
        if (AllowCaptureSettingsSwitch == null) return;
        bool prev = _loading;
        _loading = true;
        try
        {
            var s = App.Engine.SettingsService.Settings;
            AllowCaptureSettingsSwitch.IsOn = s.AllowCaptureSettingsWhileControlled;
            EnableAdvancedSettingsSwitch.IsOn = s.AdvancedSettingsUnlocked;

            AdvStunProbeTimeoutBox.Value = Math.Clamp(s.AdvStunProbeTimeoutMs, 1000, 10000);
            AdvP2pPunchTimeoutBox.Value = Math.Clamp(s.AdvP2pPunchTimeoutMs, 600, 6000);
            AdvP2pMaxAttemptsBox.Value = Math.Clamp(s.AdvP2pMaxAttempts, 1, 5);
            SelectByTag(AdvKcpModeCombo, Math.Clamp(s.AdvKcpMode, 0, 1).ToString());
            AdvKcpIntervalBox.Value = Math.Clamp(s.AdvKcpIntervalMs, 5, 40);
            AdvKcpMinRtoBox.Value = Math.Clamp(s.AdvKcpMinRtoMs, 10, 100);
            AdvKcpWndSizeBox.Value = Math.Clamp(s.AdvKcpWndSize, 32, 512);

            AdvRelayAutoUpgradeSwitch.IsOn = s.AdvRelayAutoUpgradeP2p;
            AdvRelayUpgradeDelayBox.Value = Math.Clamp(s.AdvRelayUpgradeInitialDelaySec, 1, 120);
            AdvRelayUpgradeIntervalBox.Value = Math.Clamp(s.AdvRelayUpgradeIntervalSec, 10, 180);
            AdvRelayMaxVideoQueueBox.Value = Math.Clamp(s.AdvRelayMaxVideoQueueKb, 128, 2048);
            AdvRelaySendWindowBox.Value = Math.Clamp(s.AdvRelaySendWindowMaxKb, 256, 4096);
            AdvRelayConnectTimeoutBox.Value = Math.Clamp(s.AdvRelayConnectTimeoutMs, 4000, 30000);
            AdvRelaySilenceTimeoutBox.Value = Math.Clamp(s.AdvRelaySilenceTimeoutMs, 2000, 15000);
            AdvRelayMaxBitrateBox.Value = Math.Clamp(s.AdvRelayMaxBitrateKbps, 2000, 60000);

            SelectByTag(AdvSwapChainBuffersCombo, Math.Clamp(s.AdvSwapChainBufferCount, 2, 3).ToString());
            SelectByTag(AdvPresentSyncModeCombo, Math.Clamp(s.AdvPresentSyncMode, 0, 2).ToString());
            AdvSwDecodeThreadsBox.Value = Math.Clamp(s.AdvSwDecodeThreads, 0, 16);
            AdvHostGpuZeroCopySwitch.IsOn = s.AdvHostGpuZeroCopyEncode;
            SelectByTag(AdvHostFecModeCombo, Math.Clamp(s.AdvHostFecMode, 0, 1).ToString());
            SelectByTag(AdvHostCaptureModeCombo, Math.Clamp(s.AdvHostCaptureMode, 0, 1).ToString());

            UpdateAdvancedControlsEnabled();
        }
        finally
        {
            _loading = prev;
        }
    }

    private void UpdateAdvancedControlsEnabled()
    {
        var s = App.Engine.SettingsService.Settings;
        bool unlocked = s.AdvancedSettingsUnlocked;
        bool kcpActive = unlocked && s.AdvKcpMode != 1;
        bool upgradeActive = unlocked && s.AdvRelayAutoUpgradeP2p;

        ResetAdvancedDefaultsBtn.IsEnabled = unlocked;
        AdvancedControlsContainer.Opacity = unlocked ? 1.0 : 0.52;
        AdvancedControlsContainer.IsHitTestVisible = unlocked;

        AdvStunProbeTimeoutBox.IsEnabled = unlocked;
        AdvP2pPunchTimeoutBox.IsEnabled = unlocked;
        AdvP2pMaxAttemptsBox.IsEnabled = unlocked;
        AdvKcpModeCombo.IsEnabled = unlocked;
        AdvKcpIntervalBox.IsEnabled = kcpActive;
        AdvKcpMinRtoBox.IsEnabled = kcpActive;
        AdvKcpWndSizeBox.IsEnabled = kcpActive;

        AdvRelayAutoUpgradeSwitch.IsEnabled = unlocked;
        AdvRelayUpgradeDelayBox.IsEnabled = upgradeActive;
        AdvRelayUpgradeIntervalBox.IsEnabled = upgradeActive;
        AdvRelayMaxVideoQueueBox.IsEnabled = unlocked;
        AdvRelaySendWindowBox.IsEnabled = unlocked;
        AdvRelayConnectTimeoutBox.IsEnabled = unlocked;
        AdvRelaySilenceTimeoutBox.IsEnabled = unlocked;
        AdvRelayMaxBitrateBox.IsEnabled = unlocked;

        AdvSwapChainBuffersCombo.IsEnabled = unlocked;
        AdvPresentSyncModeCombo.IsEnabled = unlocked;
        AdvSwDecodeThreadsBox.IsEnabled = unlocked;
        AdvHostGpuZeroCopySwitch.IsEnabled = unlocked;
        AdvHostFecModeCombo.IsEnabled = unlocked;
        AdvHostCaptureModeCombo.IsEnabled = unlocked;
    }

    private void AllowCaptureSettingsSwitch_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        var service = App.Engine.SettingsService;
        if (App.Engine.Coordinator.IsHostSettingsLocked)
        {
            AllowCaptureSettingsSwitch.IsOn = service.Settings.AllowCaptureSettingsWhileControlled;
            return;
        }
        service.Settings.AllowCaptureSettingsWhileControlled = AllowCaptureSettingsSwitch.IsOn;
        service.SaveSettings();
    }

    private async void EnableAdvancedSettingsSwitch_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;

        var s = App.Engine.SettingsService.Settings;
        if (!EnableAdvancedSettingsSwitch.IsOn)
        {
            s.AdvancedSettingsUnlocked = false;
            s.ResetAdvancedSettingsToDefaults();
            App.Engine.SettingsService.SaveSettings();
            App.Engine.ApplyAdvancedTuning();
            LoadAdvancedValues();
            return;
        }

        if (_showingAdvancedUnlockDialog) return;
        _showingAdvancedUnlockDialog = true;
        try
        {
            bool confirmed = await ShowAdvancedSettingsWarningDialogAsync();
            if (confirmed)
            {
                s.AdvancedSettingsUnlocked = true;
                App.Engine.SettingsService.SaveSettings();
                App.Engine.ApplyAdvancedTuning();
                UpdateAdvancedControlsEnabled();
            }
            else
            {
                bool prev = _loading;
                _loading = true;
                try
                {
                    EnableAdvancedSettingsSwitch.IsOn = false;
                }
                finally
                {
                    _loading = prev;
                }
                UpdateAdvancedControlsEnabled();
            }
        }
        finally
        {
            _showingAdvancedUnlockDialog = false;
        }
    }

    private async Task<bool> ShowAdvancedSettingsWarningDialogAsync()
    {
        if (XamlRoot == null) return false;

        var contentPanel = new StackPanel { Spacing = 10, MinWidth = 360, MaxWidth = 460 };
        contentPanel.Children.Add(new InfoBar
        {
            Severity = InfoBarSeverity.Warning,
            IsOpen = true,
            IsClosable = false,
            Message = LocalizationService.GetString("Adv_WarnIntro")
        });

        string[] bulletKeys =
        [
            "Adv_WarnRiskP2p",
            "Adv_WarnRiskRelay",
            "Adv_WarnRiskRender",
            "Adv_WarnRecoveryHint"
        ];
        foreach (string key in bulletKeys)
        {
            contentPanel.Children.Add(new TextBlock
            {
                Text = "• " + LocalizationService.GetString(key),
                FontSize = 13,
                TextWrapping = TextWrapping.Wrap,
                Opacity = 0.9
            });
        }

        int remainingSeconds = 3;
        var dlg = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = LocalizationService.GetString("Adv_WarnDialogTitle"),
            Content = contentPanel,
            PrimaryButtonText = LocalizationService.Format("Adv_WarnConfirmCountdownFmt", remainingSeconds),
            CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
            DefaultButton = ContentDialogButton.Close,
            IsPrimaryButtonEnabled = false
        };

        var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        timer.Tick += (_, _) =>
        {
            remainingSeconds--;
            if (remainingSeconds <= 0)
            {
                timer.Stop();
                dlg.PrimaryButtonText = LocalizationService.GetString("Adv_WarnConfirmReady");
                dlg.IsPrimaryButtonEnabled = true;
                dlg.DefaultButton = ContentDialogButton.Primary;
            }
            else
            {
                dlg.PrimaryButtonText = LocalizationService.Format("Adv_WarnConfirmCountdownFmt", remainingSeconds);
            }
        };

        dlg.Closing += (_, _) => timer.Stop();
        timer.Start();
        try
        {
            var result = await dlg.ShowAsync();
            return result == ContentDialogResult.Primary && remainingSeconds <= 0;
        }
        catch
        {
            return false;
        }
        finally
        {
            timer.Stop();
        }
    }

    private void ResetAdvancedDefaultsBtn_Click(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        var s = App.Engine.SettingsService.Settings;
        if (!s.AdvancedSettingsUnlocked) return;

        s.ResetAdvancedSettingsToDefaults();
        App.Engine.SettingsService.SaveSettings();
        App.Engine.ApplyAdvancedTuning();
        LoadAdvancedValues();
    }

    private void AdvancedNumberBox_ValueChanged(NumberBox sender, NumberBoxValueChangedEventArgs args)
    {
        if (_loading) return;
        var s = App.Engine.SettingsService.Settings;
        if (!s.AdvancedSettingsUnlocked) return;

        s.AdvStunProbeTimeoutMs = ReadClampedInt(AdvStunProbeTimeoutBox, 3500, 1000, 10000);
        s.AdvP2pPunchTimeoutMs = ReadClampedInt(AdvP2pPunchTimeoutBox, 1800, 600, 6000);
        s.AdvP2pMaxAttempts = ReadClampedInt(AdvP2pMaxAttemptsBox, 2, 1, 5);
        s.AdvKcpIntervalMs = ReadClampedInt(AdvKcpIntervalBox, 10, 5, 40);
        s.AdvKcpMinRtoMs = ReadClampedInt(AdvKcpMinRtoBox, 20, 10, 100);
        s.AdvKcpWndSize = ReadClampedInt(AdvKcpWndSizeBox, 128, 32, 512);
        s.AdvRelayUpgradeInitialDelaySec = ReadClampedInt(AdvRelayUpgradeDelayBox, 1, 1, 120);
        s.AdvRelayUpgradeIntervalSec = ReadClampedInt(AdvRelayUpgradeIntervalBox, 15, 10, 180);
        s.AdvRelayMaxVideoQueueKb = ReadClampedInt(AdvRelayMaxVideoQueueBox, 512, 128, 2048);
        s.AdvRelaySendWindowMaxKb = ReadClampedInt(AdvRelaySendWindowBox, 1024, 256, 4096);
        s.AdvRelayConnectTimeoutMs = ReadClampedInt(AdvRelayConnectTimeoutBox, 12000, 4000, 30000);
        s.AdvRelaySilenceTimeoutMs = ReadClampedInt(AdvRelaySilenceTimeoutBox, 4000, 2000, 15000);
        s.AdvRelayMaxBitrateKbps = ReadClampedInt(AdvRelayMaxBitrateBox, 16000, 2000, 60000);
        s.AdvSwDecodeThreads = ReadClampedInt(AdvSwDecodeThreadsBox, 4, 0, 16);

        App.Engine.SettingsService.SaveSettings();
        App.Engine.ApplyAdvancedTuning();
    }

    private void AdvancedCombo_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading) return;
        var s = App.Engine.SettingsService.Settings;
        if (!s.AdvancedSettingsUnlocked) return;

        if (AdvKcpModeCombo.SelectedItem is ComboBoxItem kcpItem &&
            int.TryParse(kcpItem.Tag?.ToString(), out int kcpMode))
            s.AdvKcpMode = Math.Clamp(kcpMode, 0, 1);

        if (AdvSwapChainBuffersCombo.SelectedItem is ComboBoxItem bufItem &&
            int.TryParse(bufItem.Tag?.ToString(), out int bufCount))
            s.AdvSwapChainBufferCount = Math.Clamp(bufCount, 2, 3);

        if (AdvPresentSyncModeCombo.SelectedItem is ComboBoxItem syncItem &&
            int.TryParse(syncItem.Tag?.ToString(), out int syncMode))
            s.AdvPresentSyncMode = Math.Clamp(syncMode, 0, 2);

        if (AdvHostFecModeCombo.SelectedItem is ComboBoxItem fecItem &&
            int.TryParse(fecItem.Tag?.ToString(), out int fecMode))
            s.AdvHostFecMode = Math.Clamp(fecMode, 0, 1);

        if (AdvHostCaptureModeCombo.SelectedItem is ComboBoxItem capItem &&
            int.TryParse(capItem.Tag?.ToString(), out int capMode))
            s.AdvHostCaptureMode = Math.Clamp(capMode, 0, 1);

        UpdateAdvancedControlsEnabled();
        App.Engine.SettingsService.SaveSettings();
        App.Engine.ApplyAdvancedTuning();
    }

    private void AdvancedSwitch_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        var s = App.Engine.SettingsService.Settings;
        if (!s.AdvancedSettingsUnlocked) return;

        s.AdvRelayAutoUpgradeP2p = AdvRelayAutoUpgradeSwitch.IsOn;
        s.AdvHostGpuZeroCopyEncode = AdvHostGpuZeroCopySwitch.IsOn;

        UpdateAdvancedControlsEnabled();
        App.Engine.SettingsService.SaveSettings();
        App.Engine.ApplyAdvancedTuning();
    }

    private static int ReadClampedInt(NumberBox box, int fallback, int min, int max)
        => double.IsNaN(box.Value) ? fallback : Math.Clamp((int)Math.Round(box.Value), min, max);
}
