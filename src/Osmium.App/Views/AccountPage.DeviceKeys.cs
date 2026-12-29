using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Osmium.App.Services;
using Osmium.Core.Models;

namespace Osmium.App.Views;

public sealed partial class AccountPage
{
    private static nint PasskeyOwner => App.MainWindowInstance is { } window
        ? WinRT.Interop.WindowNative.GetWindowHandle(window)
        : 0;

    private async Task SignInWithPasskeyAsync()
    {
        var account = App.Engine.AccountService;
        if (!CanAttemptAuth || !account.CanUseDeviceKeys || account.IsLoggedIn) return;
        long generation = account.LoginGeneration;
        string? token = null;
        SetBusy(true);
        try
        {
            var options = await account.PrepareDeviceKeyAsync();
            if (account.LoginGeneration != generation || XamlRoot == null) return;
            if (!options.Ok || options.Data == null)
            {
                ShowStatus(InfoBarSeverity.Error, account.FormatFriendlyError(options.Code, options.HttpStatusCode, options.RetryAfter));
                return;
            }

            var proof = await WindowsPasskey.RequestAsync(PasskeyOwner, options.Data, false);
            if (account.LoginGeneration != generation || XamlRoot == null || !account.CanUseDeviceKeys) return;
            var result = await account.VerifyDeviceKeyAsync(proof);
            if (account.LoginGeneration != generation || XamlRoot == null) return;
            if (result.RequiresTwoFa && result.TwoFaChallenge != null)
            {
                token = result.TwoFaChallenge.TwoFaToken;
            }
            else if (result.Ok && result.Data is { Stoken.Length: > 0 } data)
            {
                account.ApplyLoginSession(data.Email, data);
                AuthPasswordBox.Password = "";
                _wizardStep = -1;
                ShowStatus(InfoBarSeverity.Success, LocalizationService.GetString("Acc_MsgLoginSuccess"));
                RefreshViewState();
                _ = RefreshAllAccountDataAsync();
                _ = App.Engine.SyncSignalingStatusAsync();
            }
            else
            {
                ShowStatus(InfoBarSeverity.Error, account.FormatFriendlyError(result.Code, result.HttpStatusCode, result.RetryAfter));
            }
        }
        catch (OperationCanceledException)
        {
            ShowStatus(InfoBarSeverity.Informational, LocalizationService.GetString("Acc_DeviceKeyCancelled"));
        }
        catch
        {
            ShowStatus(InfoBarSeverity.Error, LocalizationService.GetString("Acc_DeviceKeyFailed"));
        }
        finally
        {
            SetBusy(false);
        }

        if (token != null && generation == account.LoginGeneration)
            await ShowTwoFaVerifyDialogAsync(string.Empty, token);
    }

    private async Task<bool> ShowCreateDeviceKeyAsync()
    {
        if (XamlRoot == null) return false;
        var account = App.Engine.AccountService;
        long generation = account.LoginGeneration;
        var name = new TextBox
        {
            Header = LocalizationService.GetString("Acc_LoginKeyNameLabel"),
            PlaceholderText = LocalizationService.GetString("Acc_LoginKeyNamePlaceholder"),
            MaxLength = 40,
            Text = Environment.MachineName
        };
        var password = new Controls.TogglePasswordBox
        {
            Header = LocalizationService.GetString("Acc_RowPassword"),
            PlaceholderText = LocalizationService.GetString("Acc_PasswordPlaceholder")
        };
        var otp = new TextBox
        {
            MaxLength = 6,
            Header = LocalizationService.GetString("Acc_TwoFaCodeLabel"),
            PlaceholderText = LocalizationService.GetString("Acc_TwoFaCodePlaceholder"),
            Visibility = account.TwoFaEnabled ? Visibility.Visible : Visibility.Collapsed
        };
        var message = new TextBlock
        {
            TextWrapping = TextWrapping.Wrap,
            Foreground = (Brush)Application.Current.Resources["SystemFillColorCriticalBrush"]
        };
        var panel = new StackPanel { Spacing = 12, MinWidth = 340, MaxWidth = 420 };
        panel.Children.Add(new TextBlock
        {
            Text = LocalizationService.GetString("Acc_DeviceKeyAbout"),
            TextWrapping = TextWrapping.Wrap,
            Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"]
        });
        panel.Children.Add(name);
        panel.Children.Add(password);
        panel.Children.Add(otp);
        panel.Children.Add(message);
        var dialog = new ContentDialog
        {
            XamlRoot = XamlRoot, RequestedTheme = ActualTheme,
            Title = LocalizationService.GetString("Acc_DeviceKeyAdd"),
            PrimaryButtonText = LocalizationService.GetString("Acc_DeviceKeyAdd"),
            CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
            Content = panel
        };
        dialog.PrimaryButtonClick += async (_, args) =>
        {
            var deferral = args.GetDeferral();
            args.Cancel = true;
            try
            {
                if (generation != account.LoginGeneration || !account.CanUseDeviceKeys) return;
                if (password.Password.Length is < 8 or > 128)
                {
                    message.Text = LocalizationService.GetString("Acc_ErrPasswordLength");
                    return;
                }
                if (account.TwoFaEnabled && (otp.Text.Length != 6 || !otp.Text.All(char.IsAsciiDigit)))
                {
                    message.Text = LocalizationService.GetString("Acc_ErrEnterTwoFaCode");
                    return;
                }
                message.Text = string.Empty;
                var options = await account.PrepareDeviceKeyRegistrationAsync(name.Text.Trim(), password.Password,
                    account.TwoFaEnabled ? otp.Text : null);
                password.Password = "";
                otp.Text = "";
                if (!options.Ok || options.Data == null)
                {
                    message.Text = account.FormatFriendlyError(options.Code, options.HttpStatusCode, options.RetryAfter);
                    return;
                }
                if (generation != account.LoginGeneration || XamlRoot == null) return;
                var proof = await WindowsPasskey.RequestAsync(PasskeyOwner, options.Data, true);
                if (generation != account.LoginGeneration || XamlRoot == null || !account.CanUseDeviceKeys) return;
                var result = await account.RegisterDeviceKeyAsync(proof);
                if (!result.Ok)
                {
                    message.Text = account.FormatFriendlyError(result.Code, result.HttpStatusCode, result.RetryAfter);
                    return;
                }
                args.Cancel = false;
            }
            catch (OperationCanceledException)
            {
                message.Text = LocalizationService.GetString("Acc_DeviceKeyCancelled");
            }
            catch
            {
                message.Text = LocalizationService.GetString("Acc_DeviceKeyFailed");
            }
            finally { deferral.Complete(); }
        };
        return await dialog.ShowAsync() == ContentDialogResult.Primary;
    }

    private void AddLoginFactors(ContentDialog dialog, StackPanel panel, TextBlock description, TextBox code,
        TextBlock message, string token, Action<bool> selectEmail, Action<AccountLoginSessionData> success)
    {
        var account = App.Engine.AccountService;
        long generation = account.LoginGeneration;
        var action = new Button
        {
            Content = LocalizationService.GetString("Acc_PhoneRequest"),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            Visibility = Visibility.Collapsed
        };
        var number = new TextBlock
        {
            FontSize = 30, TextAlignment = TextAlignment.Center,
            CharacterSpacing = 140, Visibility = Visibility.Collapsed
        };
        var send = new Button { HorizontalAlignment = HorizontalAlignment.Stretch };
        var switchCode = new Button { HorizontalAlignment = HorizontalAlignment.Stretch, Visibility = Visibility.Collapsed };
        panel.Children.Add(number);
        panel.Children.Add(switchCode);
        panel.Children.Add(send);
        panel.Children.Add(action);
        var countdown = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
        long retryAt = 0;
        string? destination = null;
        bool email = false;
        bool sending = false;
        bool closed = false;
        CancellationTokenSource? active = null;
        bool Available() => !closed && XamlRoot != null && account.LoginGeneration == generation && account.HasAgreementConsent;
        void UpdateSend()
        {
            int seconds = (int)Math.Max(0, (retryAt - Environment.TickCount64 + 999) / 1000);
            if (seconds == 0) countdown.Stop();
            send.Content = seconds > 0
                ? string.Format(LocalizationService.GetString("Acc_OtpResendCooldownFmt"), seconds)
                : LocalizationService.GetString(destination == null ? "Acc_FactorEmailSend" : "Acc_FactorEmailResend");
            send.IsEnabled = !sending && seconds == 0 && active == null;
            switchCode.IsEnabled = !sending && active == null;
        }
        void ShowCode(bool waiting)
        {
            code.Visibility = waiting ? Visibility.Collapsed : Visibility.Visible;
            send.Visibility = waiting ? Visibility.Collapsed : Visibility.Visible;
            switchCode.Visibility = !waiting && destination != null ? Visibility.Visible : Visibility.Collapsed;
            switchCode.Content = LocalizationService.GetString(email ? "Acc_PhoneFallback" : "Acc_FactorEmailExisting");
            code.Header = LocalizationService.GetString(email ? "Acc_RowOtp" : "Acc_TwoFaCodeLabel");
            description.Text = waiting ? LocalizationService.GetString("Acc_PhoneInstructions")
                : email ? string.Format(LocalizationService.GetString("Acc_FactorEmailSent"), destination)
                    + "\n" + LocalizationService.GetString("Acc_EmailCodeSpamHint")
                : LocalizationService.GetString("Acc_TwoFaLoginDesc");
            UpdateSend();
            number.Visibility = waiting ? Visibility.Visible : Visibility.Collapsed;
            action.Content = LocalizationService.GetString(waiting ? "Acc_PhoneFallback" : "Acc_PhoneRequest");
            dialog.IsPrimaryButtonEnabled = !waiting;
            code.Text = "";
            if (!waiting) number.Text = "";
        }
        countdown.Tick += (_, _) => UpdateSend();
        UpdateSend();
        switchCode.Click += (_, _) =>
        {
            if (!Available() || sending || active != null || !panel.IsHitTestVisible || destination == null) return;
            email = !email;
            selectEmail(email);
            message.Text = "";
            ShowCode(false);
            code.Focus(FocusState.Programmatic);
        };
        send.Click += async (_, _) =>
        {
            if (!Available() || sending || active != null || !panel.IsHitTestVisible || retryAt > Environment.TickCount64) return;
            sending = true;
            message.Text = "";
            action.IsEnabled = dialog.IsPrimaryButtonEnabled = false;
            UpdateSend();
            try
            {
                var result = await account.SendTwoFaEmailAsync(token);
                if (!Available()) return;
                if (result.RequiresCaptcha && result.Challenge != null)
                {
                    var solved = await CloudCaptchaWindow.ShowChallengeAsync<AccountOtpSentData>(account, result.Challenge);
                    if (!Available()) return;
                    if (solved == null)
                    {
                        message.Text = LocalizationService.GetString("Conn_CaptchaCancelled");
                        return;
                    }
                    result = solved;
                }
                if (!result.Ok || result.Data == null)
                {
                    message.Text = account.FormatFriendlyError(result.Code, result.HttpStatusCode, result.RetryAfter);
                    if (result.RetryAfter is { TotalSeconds: > 0 } retry)
                    {
                        retryAt = Environment.TickCount64 + (long)Math.Min(300000, retry.TotalMilliseconds);
                        countdown.Start();
                    }
                    return;
                }
                destination = result.Data.MaskedEmail;
                email = true;
                selectEmail(true);
                retryAt = Environment.TickCount64 + Math.Clamp(result.Data.RetryAfterSeconds, 60, 300) * 1000L;
                countdown.Start();
                ShowCode(false);
                code.Focus(FocusState.Programmatic);
            }
            catch
            {
                if (Available()) message.Text = LocalizationService.GetString("Acc_ErrNetwork");
            }
            finally
            {
                sending = false;
                if (!closed)
                {
                    action.IsEnabled = dialog.IsPrimaryButtonEnabled = true;
                    UpdateSend();
                }
            }
        };
        dialog.Closed += (_, _) =>
        {
            closed = true;
            countdown.Stop();
            active?.Cancel();
            number.Text = "";
        };
        dialog.PrimaryButtonClick += (_, _) => active?.Cancel();
        dialog.Opened += async (_, _) =>
        {
            try
            {
                var response = await account.GetPhoneOptionAsync(token);
                if (Available() && response.Ok && response.Data?.Available == true)
                    action.Visibility = Visibility.Visible;
            }
            catch { action.Visibility = Visibility.Collapsed; }
        };
        action.Click += async (_, _) =>
        {
            if (active != null)
            {
                active.Cancel();
                action.IsEnabled = false;
                return;
            }
            if (!Available() || sending || !panel.IsHitTestVisible) return;
            using var attempt = new CancellationTokenSource();
            active = attempt;
            UpdateSend();
            var ct = attempt.Token;
            message.Text = "";
            action.IsEnabled = false;
            dialog.IsPrimaryButtonEnabled = false;
            string? id = null;
            bool completed = false;
            try
            {
                var response = await account.RequestPhoneApprovalAsync(token);
                if (!response.Ok || response.Data is not { Code.Length: 6, RequestId.Length: > 0 } data)
                {
                    if (Available()) message.Text = account.FormatFriendlyError(response.Code, response.HttpStatusCode, response.RetryAfter);
                    return;
                }
                id = data.RequestId;
                if (!Available() || ct.IsCancellationRequested) return;
                var until = Environment.TickCount64 + Math.Clamp(data.ExpiresIn, 1, 120) * 1000L;
                action.IsEnabled = true;
                number.Text = data.Code;
                ShowCode(true);
                int failures = 0;
                while (Environment.TickCount64 < until)
                {
                    await Task.Delay(1500, ct);
                    if (!Available()) return;
                    var status = await account.PollPhoneApprovalAsync(token, id);
                    if (!Available() || ct.IsCancellationRequested) return;
                    if (status.Session != null)
                    {
                        completed = true;
                        success(status.Session);
                        dialog.Hide();
                        return;
                    }
                    if (status.State == "pending") { failures = 0; continue; }
                    if (status.State == "unavailable" && ++failures < 3) continue;
                    message.Text = LocalizationService.GetString(status.State == "denied" ? "Acc_PhoneDenied" : "Acc_PhoneExpired");
                    return;
                }
                message.Text = LocalizationService.GetString("Acc_PhoneExpired");
            }
            catch (OperationCanceledException) { }
            catch
            {
                if (Available()) message.Text = LocalizationService.GetString("Acc_PhoneExpired");
            }
            finally
            {
                active = null;
                if (!completed && id != null) _ = account.CancelPhoneApprovalAsync(token, id);
                if (!closed && !completed)
                {
                    action.IsEnabled = true;
                    ShowCode(false);
                }
            }
        };
    }
}
