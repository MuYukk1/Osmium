using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Osmium.App.Services;
using Osmium.Core.Services;

namespace Osmium.App.Views;

internal static class SteamPreferencesDialog
{
    private static string L(string key) => LocalizationService.GetString("Steam_" + key);
    internal static string Label(string mode) => L(mode switch
    {
        "online" => "Online", "offline" => "Offline", "inherit" => "Inherit", _ => "Ask"
    });

    internal static string Error(string? reason) => L(reason switch
    {
        "STEAM_MISSING" => "Missing",
        "STEAM_GAME_MISSING" => "GameMissing",
        "STEAM_DISABLED" => "Disabled",
        "STEAM_UNSUPPORTED" => "NotSupported",
        "STEAM_DEVICE_OFFLINE" => "OfflineHost",
        "STEAM_BUSY" => "Busy",
        "STEAM_CLIENT_INVALID" => "InvalidClient",
        "STEAM_RESTART_REQUIRED" => "Restart",
        "STEAM_OFFLINE_UNAVAILABLE" => "OfflineUnavailable",
        _ => "Unavailable"
    });

    private static TextBlock Caption(string text) =>
        new() { Text = text, TextWrapping = TextWrapping.Wrap, Opacity = .78, FontSize = 13 };

    internal static async Task<string?> ChooseAsync(FrameworkElement source, string id, string name)
    {
        var account = App.Engine.AccountService;
        var generation = account.LoginGeneration;
        var result = await account.GetSteamPreferencesAsync();
        if (source.XamlRoot == null || !source.IsLoaded || generation != account.LoginGeneration) return null;
        string? selected = result.Ok ? result.Data?.Resolve(id) : null;
        if (SteamShortcut.IsChoice(selected)) return selected;
        var remember = new CheckBox { Content = L("Remember") };
        var content = new StackPanel { Spacing = 12, MaxWidth = 400 };
        content.Children.Add(Caption(L("Note")));
        content.Children.Add(remember);
        var dialog = new ContentDialog
        {
            XamlRoot = source.XamlRoot, RequestedTheme = source.ActualTheme,
            Title = name, Content = content, PrimaryButtonText = L("Online"),
            SecondaryButtonText = L("Offline"), CloseButtonText = L("Cancel")
        };
        string? picked = (await dialog.ShowAsync()) switch
        {
            ContentDialogResult.Primary => "online",
            ContentDialogResult.Secondary => "offline",
            _ => null
        };
        if (picked == null || generation != account.LoginGeneration) return null;
        if (remember.IsChecked == true && !(await account.SaveSteamPreferenceAsync(picked, id, name)).Ok)
        {
            if (source.XamlRoot != null) await new ContentDialog
            {
                XamlRoot = source.XamlRoot, RequestedTheme = source.ActualTheme,
                Title = L("Settings"), Content = L("SaveFailed"), CloseButtonText = L("Confirm")
            }.ShowAsync();
        }
        return generation == account.LoginGeneration && source.IsLoaded ? picked : null;
    }

    internal static async Task ManageAsync(FrameworkElement source, string? id = null, string? name = null)
    {
        if (source.XamlRoot == null || !source.IsLoaded) return;
        var account = App.Engine.AccountService;
        long generation = account.LoginGeneration;
        var result = await account.GetSteamPreferencesAsync();
        if (source.XamlRoot == null || !source.IsLoaded || generation != account.LoginGeneration) return;
        if (!result.Ok || result.Data == null)
        {
            await new ContentDialog
            {
                XamlRoot = source.XamlRoot, RequestedTheme = source.ActualTheme,
                Title = L("Settings"), Content = L("SaveFailed"), CloseButtonText = L("Confirm")
            }.ShowAsync();
            return;
        }

        var prefs = result.Data;
        var panel = new StackPanel { Spacing = 12, MinWidth = 330, MaxWidth = 460 };
        var status = Caption("");
        var dialog = new ContentDialog
        {
            XamlRoot = source.XamlRoot, RequestedTheme = source.ActualTheme, Title = L("Settings"),
            Content = new ScrollViewer { Content = panel, MaxHeight = 445 },
            CloseButtonText = LocalizationService.GetString("Dialog_Close")
        };
        bool saving = false;
        dialog.Closing += (_, args) => args.Cancel = saving;
        void Choice(string appId, string label, string current)
        {
            var values = appId.Length == 0 ? new[] { "ask", "online", "offline" } : new[] { "inherit", "ask", "online", "offline" };
            var combo = new ComboBox
            {
                Header = label, ItemsSource = values.Select(Label).ToList(), HorizontalAlignment = HorizontalAlignment.Stretch,
                SelectedIndex = Array.IndexOf(values, current)
            };
            combo.SelectionChanged += async (_, _) =>
            {
                if (saving || combo.SelectedIndex < 0 || generation != account.LoginGeneration) return;
                var chosen = values[combo.SelectedIndex];
                if (chosen == current) return;
                saving = true;
                panel.IsHitTestVisible = false;
                status.Text = LocalizationService.GetString("Acc_Loading");
                try
                {
                    var update = await account.SaveSteamPreferenceAsync(chosen, appId, label);
                    if (update.Ok && generation == account.LoginGeneration)
                    {
                        current = chosen;
                        status.Text = L("Saved");
                    }
                    else status.Text = L("SaveFailed");
                }
                catch { status.Text = L("SaveFailed"); }
                finally
                {
                    combo.SelectedIndex = Array.IndexOf(values, current);
                    panel.IsHitTestVisible = true;
                    saving = false;
                }
            };
            panel.Children.Add(combo);
        }
        panel.Children.Add(Caption(L("PolicyHint")));
        Choice("", L("Global"), prefs.Global);
        if (id != null) Choice(id, name ?? L("Specific"), prefs.GetChoice(id));
        else if (prefs.Entries.Length != 0)
        {
            panel.Children.Add(Caption(L("Overrides")));
            foreach (var item in prefs.Entries) Choice(item.Id, item.Name, item.Mode);
        }
        panel.Children.Add(Caption(L("Note")));
        panel.Children.Add(status);
        await dialog.ShowAsync();
    }
}
