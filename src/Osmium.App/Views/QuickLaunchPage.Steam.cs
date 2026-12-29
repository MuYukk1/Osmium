using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media.Animation;
using Osmium.App.Services;
using Osmium.Core.Models;
using Osmium.Core.Services;
using Windows.System;

namespace Osmium.App.Views;

public sealed partial class QuickLaunchPage
{
    private QuickLaunchAppDto? _steamApp;
    private CancellationTokenSource? _steamDetails;
    private ContentDialog? _steamPicker;
    private long _steamGeneration;
    private int _browseRevision;

    private static string SteamText(string key) => LocalizationService.GetString("Steam_" + key);
    private static string SteamLanguage => LocalizationService.ActiveLanguage.StartsWith("en", StringComparison.OrdinalIgnoreCase) ? "en" : "zh";

    private static string SizeText(long bytes) => bytes switch
    {
        <= 0 => SteamText("Unknown"),
        >= 1073741824 => $"{bytes / 1073741824d:0.##} GiB",
        >= 1048576 => $"{bytes / 1048576d:0.##} MiB",
        _ => $"{bytes / 1024d:0.##} KiB"
    };

    private void ResetSteamView()
    {
        _steamDetails?.Cancel();
        _steamDetails?.Dispose();
        _steamDetails = null;
        _steamApp = null;
        _steamPicker?.Hide();
        SteamHero.Source = null;
        SteamDetailView.Visibility = Visibility.Collapsed;
        SteamLoading.IsActive = false;
    }

    private async void WizardSteamBtn_Click(object sender, RoutedEventArgs e)
    {
        if (_steamPicker != null || XamlRoot == null || !_inAddWizard || _wizardStep != 1) return;
        var host = _wizardHostDeviceId;
        var account = App.Engine.AccountService;
        _steamGeneration = account.LoginGeneration;
        using var lifetime = new CancellationTokenSource();
        CancellationTokenSource? loading = null;
        var content = new StackPanel { Spacing = 10, MinWidth = 360, MaxWidth = 460 };
        var search = new TextBox { PlaceholderText = SteamText("Search"), MaxLength = 80, HorizontalAlignment = HorizontalAlignment.Stretch };
        var refresh = new Button { Content = SteamText("Refresh") };
        var previous = new Button { Content = SteamText("Previous"), IsEnabled = false };
        var next = new Button { Content = SteamText("Next"), IsEnabled = false };
        var count = new TextBlock { VerticalAlignment = VerticalAlignment.Center };
        var indicator = new ProgressRing { Width = 24, Height = 24, IsActive = false };
        var notice = new TextBlock { FontSize = 13, TextWrapping = TextWrapping.Wrap, Opacity = .78 };
        var list = new ListView { Height = 270, SelectionMode = ListViewSelectionMode.Single };
        var footer = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        footer.Children.Add(previous);
        footer.Children.Add(next);
        footer.Children.Add(count);
        footer.Children.Add(indicator);
        var bar = new Grid { ColumnSpacing = 8 };
        bar.ColumnDefinitions.Add(new ColumnDefinition());
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(refresh, 1);
        bar.Children.Add(search);
        bar.Children.Add(refresh);
        content.Children.Add(bar);
        content.Children.Add(list);
        content.Children.Add(footer);
        content.Children.Add(notice);
        var dialog = new ContentDialog
        {
            XamlRoot = XamlRoot, RequestedTheme = ActualTheme, Title = SteamText("Library"),
            Content = content, PrimaryButtonText = SteamText("Select"), IsPrimaryButtonEnabled = false,
            CloseButtonText = SteamText("Cancel")
        };
        _steamPicker = dialog;
        bool Valid() => !lifetime.IsCancellationRequested && IsLoaded && _inAddWizard && host == _wizardHostDeviceId &&
            account.LoginGeneration == _steamGeneration && account.IsLoggedIn;
        int page = 1;
        async Task Load(int index, bool force = false, bool debounce = false)
        {
            loading?.Cancel();
            var current = loading = CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token);
            list.Items.Clear();
            dialog.IsPrimaryButtonEnabled = false;
            previous.IsEnabled = next.IsEnabled = refresh.IsEnabled = false;
            notice.Text = SteamText("Loading");
            indicator.IsActive = true;
            count.Text = "";
            try
            {
                if (debounce) await Task.Delay(350, current.Token);
                var request = new SteamQuery("list", Page: index, Query: search.Text, Refresh: force);
                var result = await App.Engine.QuickLaunch.GetSteamPageAsync(host, request, current.Token);
                if (!Valid() || current.IsCancellationRequested) return;
                if (!string.IsNullOrEmpty(result.Reason))
                {
                    notice.Text = SteamPreferencesDialog.Error(result.Reason);
                    return;
                }
                page = index;
                var pages = Math.Max(1, (result.Total + SteamLibraryPage.PageSize - 1) / SteamLibraryPage.PageSize);
                count.Text = $"{index} / {pages}  -  {result.Total}";
                previous.IsEnabled = index > 1;
                next.IsEnabled = index < pages;
                notice.Text = result.Partial ? SteamText("Partial") : result.Total == 0 ? SteamText("Empty") : _wizardHostDisplayName;
                foreach (var game in result.Games)
                {
                    bool exists = _apps.Any(a => a.DeviceId == host && a.ExePath == game.Shortcut);
                    var row = new StackPanel { Spacing = 3, Margin = new Thickness(2, 7, 2, 7) };
                    row.Children.Add(new TextBlock { Text = game.Name, TextTrimming = TextTrimming.CharacterEllipsis, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });
                    row.Children.Add(new TextBlock
                    {
                        Text = SteamText("Id") + " " + game.Id + "  -  " + SizeText(game.Size) + (exists ? "  -  " + SteamText("Added") : ""),
                        FontSize = 12, Opacity = .72
                    });
                    list.Items.Add(new ListViewItem { Content = row, Tag = game, IsEnabled = !exists });
                }
            }
            catch (OperationCanceledException) {}
            catch (Exception) { if (Valid() && loading == current) notice.Text = SteamText("Unavailable"); }
            finally
            {
                if (loading == current)
                {
                    loading = null;
                    indicator.IsActive = false;
                    refresh.IsEnabled = true;
                }
                current.Dispose();
            }
        }
        previous.Click += (_, _) => _ = Load(page - 1);
        next.Click += (_, _) => _ = Load(page + 1);
        refresh.Click += (_, _) => _ = Load(1, true);
        search.TextChanged += (_, _) => _ = Load(1, debounce: true);
        list.SelectionChanged += (_, _) => dialog.IsPrimaryButtonEnabled = list.SelectedItem is ListViewItem { Tag: SteamGame };
        try
        {
            _ = Load(1);
            if (await dialog.ShowAsync() != ContentDialogResult.Primary || !Valid() ||
                list.SelectedItem is not ListViewItem { Tag: SteamGame game }) return;
            loading?.Cancel();
            _browseRevision++;
            SetWizardBusy(true);
            try
            {
                var data = await App.Engine.QuickLaunch.GetSteamPageAsync(host,
                    new SteamQuery("detail", game.Id, Language: SteamLanguage), lifetime.Token);
                if (!Valid()) return;
                if (data.Games is not [var installed] || installed.Id != game.Id)
                {
                    ShowWizardError(SteamPreferencesDialog.Error(data.Reason));
                    return;
                }
                _wizardValidatedExePath = installed.Shortcut;
                _wizardValidatedIconData = installed.Icon;
                WizardConfirmHostText.Text = _wizardHostDisplayName;
                WizardConfirmPathText.Text = "Steam - " + SteamText("Id") + " " + game.Id;
                WizardAppNameBox.Text = installed.Name;
                WizardPreviewIcon.Source = await DecodeDataUriToBitmapAsync(installed.Icon);
                if (!Valid()) return;
                WizardPreviewFallback.Visibility = WizardPreviewIcon.Source == null ? Visibility.Visible : Visibility.Collapsed;
                HideWizardError();
                TransitionWizardStep(2, forward: true);
            }
            finally { if (_inAddWizard) SetWizardBusy(false); }
        }
        catch (Exception) { if (Valid()) ShowWizardError(SteamText("Unavailable")); }
        finally
        {
            lifetime.Cancel();
            if (_steamPicker == dialog) _steamPicker = null;
        }
    }

    private async Task OpenSteamDetailAsync(QuickLaunchAppDto entry, string id)
    {
        ResetSteamView();
        _steamGeneration = App.Engine.AccountService.LoginGeneration;
        _steamApp = entry;
        var read = _steamDetails = new CancellationTokenSource();
        LauncherMainView.Visibility = Visibility.Collapsed;
        SteamDetailView.ChildrenTransitions ??= new TransitionCollection { new EntranceThemeTransition { FromVerticalOffset = 16 } };
        SteamDetailView.Visibility = Visibility.Visible;
        SteamTitle.Text = entry.Name;
        SteamTarget.Text = SteamText("Target") + " - " + entry.DeviceName;
        SteamGameTitle.Text = entry.Name;
        SteamGameId.Text = "Steam  /  " + SteamText("Id") + " " + id;
        SteamAbout.Text = SteamText("About");
        SteamDescription.Text = LocalizationService.GetString("Acc_Loading");
        SteamFields.Children.Clear();
        SteamManage.Content = SteamText("Settings");
        SteamPlay.Content = SteamText("Launch");
        SteamPlay.IsEnabled = true;
        SteamHelp.Text = SteamText("AuthHint");
        SteamCommunity.Content = SteamText("Community");
        SteamAccount.Content = SteamText("Account");
        SteamWorkshop.Content = SteamText("OpenWorkshop");
        SteamWorkshop.IsEnabled = true;
        SteamError.IsOpen = false;
        SteamLoading.IsActive = true;
        ToolTipService.SetToolTip(SteamBack, SteamText("Back"));
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(SteamBack, SteamText("Back"));
        try
        {
            var result = await App.Engine.QuickLaunch.GetSteamPageAsync(entry.DeviceId,
                new SteamQuery("detail", id, Language: SteamLanguage), read.Token);
            if (read != _steamDetails) return;
            if (result.Games is not [var game] || game.Id != id)
            {
                SteamError.Message = SteamPreferencesDialog.Error(result.Reason);
                SteamError.IsOpen = true;
                SteamDescription.Text = SteamText("NoDescription");
                return;
            }
            SteamGameTitle.Text = game.Name;
            SteamDescription.Text = string.IsNullOrWhiteSpace(game.Description) ? SteamText("NoDescription") : game.Description;
            AddSteamField("Publisher", game.Publisher);
            AddSteamField("Version", game.Version);
            AddSteamField("Build", game.Build);
            AddSteamField("Size", SizeText(game.Size));
            if (game.Workshop == false)
            {
                SteamWorkshop.IsEnabled = false;
                SteamHelp.Text = SteamText("NoWorkshop");
            }
            var hero = await DecodeDataUriToBitmapAsync(game.Hero);
            if (read == _steamDetails) SteamHero.Source = hero;
        }
        catch (OperationCanceledException) {}
        catch (Exception)
        {
            if (read == _steamDetails) SteamDescription.Text = SteamText("NoDescription");
        }
        finally { if (read == _steamDetails) SteamLoading.IsActive = false; }
    }

    private void AddSteamField(string key, string? text)
    {
        var grid = new Grid { ColumnSpacing = 16 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(145) });
        grid.ColumnDefinitions.Add(new ColumnDefinition());
        var label = new TextBlock { Text = SteamText(key), Opacity = .72, TextWrapping = TextWrapping.Wrap };
        var value = new TextBlock { Text = string.IsNullOrWhiteSpace(text) ? SteamText("Unknown") : text,
            IsTextSelectionEnabled = true, TextWrapping = TextWrapping.Wrap };
        Grid.SetColumn(value, 1);
        grid.Children.Add(label);
        grid.Children.Add(value);
        SteamFields.Children.Add(grid);
    }

    private void SteamBack_Click(object sender, RoutedEventArgs e)
    {
        ResetSteamView();
        SnapToLauncherMainImmediate();
    }

    private async void SteamManage_Click(object sender, RoutedEventArgs e)
    {
        if (_steamApp == null) return;
        SteamManage.IsEnabled = false;
        try { await SteamPreferencesDialog.ManageAsync(this, SteamShortcut.GetId(_steamApp.ExePath), _steamApp.Name); }
        finally { SteamManage.IsEnabled = true; }
    }

    private async void SteamCommunity_Click(object sender, RoutedEventArgs e)
    {
        if (SteamShortcut.GetId(_steamApp?.ExePath) is not { } id) return;
        try
        {
            if (await Launcher.LaunchUriAsync(new Uri("https://steamcommunity.com/app/" + id + "/"))) return;
        }
        catch {}
        SteamError.Message = SteamText("OpenError");
        SteamError.IsOpen = true;
    }

    private async void SteamPlay_Click(object sender, RoutedEventArgs e)
    {
        if (_steamApp != null) await LaunchSteamAsync(_steamApp, "play");
    }

    private async void SteamAccount_Click(object sender, RoutedEventArgs e)
    {
        if (_steamApp is not { } entry || _isLaunching) return;
        var prompt = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = SteamText("Account"),
            Content = SteamText("Guest"),
            PrimaryButtonText = SteamText("Switch"),
            CloseButtonText = SteamText("Cancel"),
            DefaultButton = ContentDialogButton.Close
        };
        if (await prompt.ShowAsync() == ContentDialogResult.Primary && IsLoaded && entry == _steamApp &&
            _steamGeneration == App.Engine.AccountService.LoginGeneration)
            await LaunchSteamAsync(entry, "chooser");
    }

    private async void SteamWorkshop_Click(object sender, RoutedEventArgs e)
    {
        if (_steamApp != null) await LaunchSteamAsync(_steamApp, "workshop");
    }

    private async Task LaunchSteamAsync(QuickLaunchAppDto entry, string action)
    {
        if (_isLaunching || SteamShortcut.GetId(entry.ExePath) is not { } id) return;
        SteamPlay.IsEnabled = SteamManage.IsEnabled = SteamAccount.IsEnabled = false;
        bool workshop = SteamWorkshop.IsEnabled;
        SteamWorkshop.IsEnabled = false;
        try
        {
            var mode = action != "play" ? "online" : await SteamPreferencesDialog.ChooseAsync(this, id, entry.Name);
            if (mode == null || !IsLoaded) return;
            await HandleAppTileClickedAsync(entry, mode, action);
        }
        catch (Exception)
        {
            if (IsLoaded) await ShowMessageDialogAsync(SteamText("Title"), SteamText("Unavailable"));
        }
        finally
        {
            SteamPlay.IsEnabled = SteamManage.IsEnabled = SteamAccount.IsEnabled = true;
            SteamWorkshop.IsEnabled = workshop;
        }
    }
}
