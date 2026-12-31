using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media.Imaging;
using Osmium.App.Services;
using Osmium.Core.Models;
using Windows.Storage.Streams;

namespace Osmium.App.Views;

public sealed partial class AccountPage
{
    private string _visibleUserId = string.Empty;
    private bool _selectingAccount;
    private bool CanPickAccount => !_isBusy && !_selectingAccount && !App.Engine.Coordinator.IsAnyRemoteSessionActive;

    private static async Task LoadSavedAvatarAsync(PersonPicture picture, string? uri)
    {
        if (uri == null || uri.Length > 128 * 1024 ||
            !uri.StartsWith("data:image/", StringComparison.OrdinalIgnoreCase)) return;
        int comma = uri.IndexOf(',');
        if (comma <= 0 || !uri[..comma].EndsWith(";base64", StringComparison.OrdinalIgnoreCase)) return;
        try
        {
            var bytes = Convert.FromBase64String(uri[(comma + 1)..]);
            using var stream = new InMemoryRandomAccessStream();
            await stream.WriteAsync(bytes.AsBuffer());
            stream.Seek(0);
            var image = new BitmapImage { DecodePixelWidth = 96 };
            await image.SetSourceAsync(stream);
            picture.ProfilePicture = image;
        }
        catch (Exception)
        {
            picture.ProfilePicture = null;
        }
    }

    private static Grid AccountChoice(SavedAccountInfo item, Action<bool> choose)
    {
        var grid = new Grid { ColumnSpacing = 10, Padding = new Thickness(0, 8, 0, 8) };
        foreach (var width in new[] { GridLength.Auto, new GridLength(1, GridUnitType.Star), GridLength.Auto, GridLength.Auto })
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = width });
        var title = string.IsNullOrWhiteSpace(item.Name) ? item.UserId : item.Name;
        var picture = new PersonPicture { DisplayName = title, Width = 40, Height = 40 };
        _ = LoadSavedAvatarAsync(picture, item.Avatar);
        grid.Children.Add(picture);
        var caption = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        caption.Children.Add(new TextBlock { Text = title, TextTrimming = TextTrimming.CharacterEllipsis });
        var email = item.EmailHint.Length > 0 ? item.EmailHint : LocalizationService.GetString("Acc_PickerNoEmail");
        caption.Children.Add(new TextBlock
        {
            Text = email,
            FontSize = 12,
            Opacity = 0.77,
            TextTrimming = TextTrimming.CharacterEllipsis
        });
        if (item.Expired)
            caption.Children.Add(new TextBlock
            {
                Text = LocalizationService.GetString("Acc_PickerExpired"),
                FontSize = 12,
                TextWrapping = TextWrapping.Wrap
            });
        Grid.SetColumn(caption, 1);
        grid.Children.Add(caption);
        FrameworkElement action;
        if (item.Current)
            action = new TextBlock
            {
                Text = LocalizationService.GetString("Acc_PickerCurrent"),
                VerticalAlignment = VerticalAlignment.Center,
                Opacity = 0.8
            };
        else
        {
            var activate = new Button { Content = LocalizationService.GetString("Acc_PickerSwitch") };
            activate.Click += (_, _) => choose(false);
            action = activate;
        }
        Grid.SetColumn(action, 2);
        grid.Children.Add(action);
        var remove = new Button { Content = new FontIcon { Glyph = "\uE74D", FontSize = 15 } };
        var removeText = LocalizationService.GetString("Acc_PickerRemove");
        ToolTipService.SetToolTip(remove, removeText);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(remove, removeText);
        remove.Click += (_, _) => choose(true);
        Grid.SetColumn(remove, 3);
        grid.Children.Add(remove);
        return grid;
    }

    private void ReturnToLogin()
    {
        _inQrLoginFlow = false;
        _wizardStep = -1;
        ++_wizardAnimGen;
        _otpTimer.Stop();
        AuthEmailBox.Text = string.Empty;
        AuthUsernameBox.Text = string.Empty;
        AuthPasswordBox.Password = string.Empty;
        AuthConfirmPasswordBox.Password = string.Empty;
        AuthOtpBox.Text = string.Empty;
        ResetAgreementConsent();
        RefreshViewState();
    }

    private async void BtnSwitchAccount_Click(object sender, RoutedEventArgs e)
    {
        if (!CanPickAccount || XamlRoot == null) return;
        _selectingAccount = true;
        BtnSwitchAccount.IsEnabled = false;
        var acc = App.Engine.AccountService;
        bool switching = false;
        bool Allowed() => IsLoaded && XamlRoot != null && !App.Engine.Coordinator.IsAnyRemoteSessionActive;
        try
        {
            StatusInfoBar.IsOpen = false;
            while (Allowed())
            {
                var generation = acc.LoginGeneration;
                var rows = new StackPanel { Spacing = 4, MinWidth = 320 };
                var dialog = new ContentDialog
                {
                    XamlRoot = XamlRoot,
                    RequestedTheme = ActualTheme,
                    Title = LocalizationService.GetString("Acc_PickerTitle"),
                    Content = new ScrollViewer
                    {
                        VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                        MaxHeight = 420,
                        Content = rows
                    },
                    PrimaryButtonText = LocalizationService.GetString("Acc_PickerAdd"),
                    CloseButtonText = LocalizationService.GetString("Dialog_Cancel")
                };
                SavedAccountInfo? selected = null;
                bool remove = false;
                foreach (var row in acc.ListAccounts())
                {
                    rows.Children.Add(AccountChoice(row, forget =>
                    {
                        selected = row;
                        remove = forget;
                        dialog.Hide();
                    }));
                }
                if (rows.Children.Count == 0)
                    rows.Children.Add(new TextBlock { Text = LocalizationService.GetString("Acc_PickerEmpty") });
                var result = await dialog.ShowAsync();
                if (!Allowed() || generation != acc.LoginGeneration) return;
                if (selected == null && result != ContentDialogResult.Primary) return;
                if (remove && selected != null)
                {
                    var confirm = new ContentDialog
                    {
                        XamlRoot = XamlRoot,
                        RequestedTheme = ActualTheme,
                        Title = LocalizationService.GetString("Acc_PickerRemove"),
                        Content = selected.Name + "\n" + LocalizationService.GetString("Acc_PickerForget"),
                        PrimaryButtonText = LocalizationService.GetString("Acc_PickerRemove"),
                        CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
                        DefaultButton = ContentDialogButton.Close
                    };
                    if (await confirm.ShowAsync() != ContentDialogResult.Primary) continue;
                    if (!Allowed() || generation != acc.LoginGeneration) return;
                    if (selected.Current)
                    {
                        await acc.LogoutAsync(forgetProfile: true);
                        if (!IsLoaded) return;
                        ReturnToLogin();
                    }
                    else if (!acc.ForgetSavedAccount(selected.UserId))
                    {
                        ShowStatus(InfoBarSeverity.Warning, LocalizationService.GetString("Acc_PickerFailed"));
                        return;
                    }
                    continue;
                }
                StopQrLoginSession(cancelRemote: true);
                StopOAuthLoginFlow();
                _inQrLoginFlow = false;
                if (selected == null || selected.Expired)
                {
                    if (!acc.SuspendAccount())
                    {
                        ShowStatus(InfoBarSeverity.Error, LocalizationService.GetString("Acc_PickerFailed"));
                        return;
                    }
                    ReturnToLogin();
                    return;
                }
                switching = true;
                SetBusy(true);
                var change = await acc.SwitchAccountAsync(selected.UserId, Allowed);
                if (!IsLoaded) return;
                RefreshViewState();
                if (change == AccountChangeResult.Done)
                {
                    ApplyTabSelection(0, animate: false);
                    return;
                }
                string key = change switch
                {
                    AccountChangeResult.Expired => "Acc_PickerExpired",
                    AccountChangeResult.Busy => "Acc_PickerBusy",
                    _ => "Acc_PickerFailed"
                };
                ShowStatus(InfoBarSeverity.Warning, LocalizationService.GetString(key));
                return;
            }
        }
        catch (Exception)
        {
            if (IsLoaded) ShowStatus(InfoBarSeverity.Error, LocalizationService.GetString("Acc_PickerFailed"));
        }
        finally
        {
            _selectingAccount = false;
            if (switching) SetBusy(false);
            BtnSwitchAccount.IsEnabled = CanPickAccount;
        }
    }
}
