using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Osmium.App.Services;
using Windows.System;

namespace Osmium.App.Views;

public sealed partial class SettingsPage
{
    private void UpdateBossKeyText()
    {
        if (BossKeyButton == null) return;
        var settings = App.Engine.SettingsService.Settings;
        BossKeyButton.Content = BossHotkey.Format(settings.BossKeyModifiers, settings.BossKeyVirtualKey);
    }

    private async void BossKey_Click(object sender, RoutedEventArgs args)
    {
        if (XamlRoot == null || App.CurrentApp is not { } app) return;
        var settingsService = App.Engine.SettingsService;
        var settings = settingsService.Settings;
        uint modifiers = settings.BossKeyModifiers;
        uint key = settings.BossKeyVirtualKey;
        var value = new TextBox
        {
            Header = LocalizationService.GetString("Set_BossKeyPrompt"),
            Text = BossHotkey.Format(modifiers, key),
            IsReadOnly = true
        };
        var error = new TextBlock { TextWrapping = TextWrapping.Wrap };
        var content = new StackPanel { Spacing = 8 };
        content.Children.Add(value);
        content.Children.Add(error);
        var dialog = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = LocalizationService.GetString("Set_BossKey"),
            Content = content,
            PrimaryButtonText = LocalizationService.GetString("Acc_SaveBtn"),
            CloseButtonText = LocalizationService.GetString("Dialog_Cancel")
        };
        dialog.Opened += (_, _) => value.Focus(FocusState.Programmatic);
        value.PreviewKeyDown += (_, e) =>
        {
            if (e.Key == VirtualKey.Escape) return;
            e.Handled = true;
            uint next = (uint)e.Key;
            if (next is 0x10 or 0x11 or 0x12 or 0x5B or 0x5C or >= 0xA0 and <= 0xA5) return;
            uint nextModifiers = BossHotkey.ReadModifiers();
            if (!BossHotkey.IsValid(nextModifiers, next))
            {
                error.Text = LocalizationService.GetString("Set_BossKeyInvalid");
                return;
            }
            modifiers = nextModifiers;
            key = next;
            value.Text = BossHotkey.Format(modifiers, key);
            error.Text = string.Empty;
        };
        dialog.PrimaryButtonClick += (_, e) =>
        {
            if (!app.TrySetBossKey(modifiers, key))
            {
                error.Text = LocalizationService.GetString("Set_BossKeyUnavailable");
                e.Cancel = true;
                return;
            }
            settings.BossKeyModifiers = modifiers;
            settings.BossKeyVirtualKey = key;
            settingsService.SaveSettings();
            UpdateBossKeyText();
        };
        await dialog.ShowAsync();
    }
}
