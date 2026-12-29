using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Osmium.App.Helpers;
using Osmium.App.Services;
using Windows.UI;
using Windows.UI.ViewManagement;

namespace Osmium.App.Views;

public sealed partial class SettingsPage
{
    private bool _importingBackground;
    private bool _refreshingBackground;

    private void LocalizeBackgroundSettings()
    {
        RowMainBackground.Title = LocalizationService.GetString("Set_MainBackground");
        LocalBackgroundItem.Text = LocalizationService.GetString("Set_BackgroundFile");
        UrlBackgroundItem.Text = LocalizationService.GetString("Set_BackgroundUrl");
        RemoveBackgroundButton.Content = LocalizationService.GetString("Set_BackgroundRemove");
        RowBackgroundAccent.Title = LocalizationService.GetString("Set_BackgroundAccent");
        AutomationProperties.SetName(BackgroundAccentSwitch, RowBackgroundAccent.Title);
        RowAccentColor.Title = AccentPicker.Header = LocalizationService.GetString("Set_AccentColor");
        ResetAccentButton.Content = LocalizationService.GetString("Set_AccentReset");
        RefreshBackgroundSettings();
    }

    private void RefreshBackgroundSettings()
    {
        if (App.MainWindowInstance is not { } window) return;
        _refreshingBackground = true;
        try
        {
            var settings = App.Engine.SettingsService.Settings;
            bool exists = window.HasBackgroundCopy;
            RowMainBackground.Description = LocalizationService.GetString(window.BackgroundUnreadable
                ? "Set_BackgroundError" : "Set_MainBackgroundHint");
            ChooseBackgroundButton.Content = LocalizationService.GetString(exists
                ? "Set_ChangeBackground" : "Set_ChooseBackground");
            ChooseBackgroundButton.IsEnabled = RemoveBackgroundButton.IsEnabled = !_importingBackground;
            BackgroundImportProgress.IsActive = _importingBackground;
            BackgroundImportProgress.Visibility = _importingBackground ? Visibility.Visible : Visibility.Collapsed;
            RemoveBackgroundButton.Visibility = exists ? Visibility.Visible : Visibility.Collapsed;
            BackgroundAccentDivider.Visibility = RowBackgroundAccent.Visibility =
                exists && !window.BackgroundUnreadable ? Visibility.Visible : Visibility.Collapsed;
            bool automatic = exists && settings.UseBackgroundAccent;
            BackgroundAccentSwitch.IsOn = automatic;
            RowBackgroundAccent.Description = LocalizationService.GetString(automatic && window.BackgroundAccent == null
                ? "Set_BackgroundAccentNeutral" : "Set_BackgroundAccentHint");
            Color manual = settings.ThemeAccentArgb is uint saved
                ? AccentResources.FromArgb(saved)
                : new UISettings().GetColorValue(UIColorType.Accent);
            AccentPicker.Color = automatic ? window.BackgroundAccent ?? manual : manual;
            ResetAccentButton.IsEnabled = automatic || settings.ThemeAccentArgb.HasValue;
        }
        finally
        {
            _refreshingBackground = false;
        }
    }

    private void BackgroundAccent_Toggled(object sender, RoutedEventArgs args)
    {
        if (_loading || _refreshingBackground) return;
        App.Engine.SettingsService.Settings.UseBackgroundAccent = BackgroundAccentSwitch.IsOn;
        SaveAccent();
    }

    private void AccentPicker_ColorCommitted(Color color) => SetManualAccent(AccentResources.ToArgb(color));

    private void ResetAccent_Click(object sender, RoutedEventArgs args) => SetManualAccent(null);

    private void SetManualAccent(uint? accent)
    {
        var settings = App.Engine.SettingsService.Settings;
        settings.ThemeAccentArgb = accent;
        if (App.MainWindowInstance?.HasBackgroundCopy == true) settings.UseBackgroundAccent = false;
        SaveAccent();
    }

    private void SaveAccent()
    {
        App.Engine.SettingsService.SaveSettings();
        App.MainWindowInstance?.RefreshAccent();
        RefreshBackgroundSettings();
    }

    private async void LocalBackground_Click(object sender, RoutedEventArgs args) =>
        await ChooseBackgroundAsync(fromUrl: false);

    private async void UrlBackground_Click(object sender, RoutedEventArgs args) =>
        await ChooseBackgroundAsync(fromUrl: true);

    private async Task ChooseBackgroundAsync(bool fromUrl)
    {
        if (_importingBackground || App.MainWindowInstance is not { } window) return;
        BackgroundErrorBar.IsOpen = false;
        _importingBackground = true;
        RefreshBackgroundSettings();
        try
        {
            string? source;
            if (fromUrl)
            {
                var input = new TextBox
                {
                    Header = LocalizationService.GetString("Set_BackgroundUrlHint"),
                    MaxLength = 4096,
                    IsSpellCheckEnabled = false,
                    IsTextPredictionEnabled = false,
                    MinWidth = 300
                };
                var dialog = new ContentDialog
                {
                    XamlRoot = XamlRoot,
                    RequestedTheme = ActualTheme,
                    Title = LocalizationService.GetString("Set_BackgroundUrl"),
                    Content = input,
                    PrimaryButtonText = LocalizationService.GetString("Dialog_Ok"),
                    CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
                    DefaultButton = ContentDialogButton.Primary,
                    IsPrimaryButtonEnabled = false
                };
                input.TextChanged += (_, _) => dialog.IsPrimaryButtonEnabled = WindowBackgroundStore.IsImageAddress(input.Text);
                dialog.Opened += (_, _) => input.Focus(FocusState.Programmatic);
                if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
                source = input.Text.Trim();
            }
            else
            {
                source = await ImageFilePicker.PickAsync(window, ImageFilePicker.Background);
                if (!IsLoaded) return;
            }

            if (!string.IsNullOrWhiteSpace(source))
                await window.ImportBackgroundAsync(source, fromUrl);
        }
        catch (Exception ex)
        {
            App.Engine.Logging.Warn($"Background import failed ({ex.GetType().Name})");
            BackgroundErrorBar.Message = LocalizationService.GetString("Set_BackgroundError");
            BackgroundErrorBar.IsOpen = true;
        }
        finally
        {
            _importingBackground = false;
            RefreshBackgroundSettings();
        }
    }

    private void RemoveBackground_Click(object sender, RoutedEventArgs args)
    {
        if (_importingBackground || App.MainWindowInstance is not { } window) return;
        BackgroundErrorBar.IsOpen = false;
        try
        {
            window.RemoveBackground();
        }
        catch (Exception ex)
        {
            App.Engine.Logging.Warn($"Background removal failed ({ex.GetType().Name})");
            BackgroundErrorBar.Message = LocalizationService.GetString("Set_BackgroundDeleteError");
            BackgroundErrorBar.IsOpen = true;
        }
    }
}
