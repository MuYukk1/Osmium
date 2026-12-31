using System.Runtime.InteropServices;
using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Navigation;
using Osmium.App.Helpers;
using Osmium.App.Services;
using Osmium.Core.Models;
using Windows.Foundation;
using Windows.Graphics.Imaging;
using Windows.Storage;
using Windows.Storage.Streams;
using Windows.System;

namespace Osmium.App.Views;

public sealed partial class AccountPage : Page
{
    private async void BtnChangeEmail_Click(object sender, RoutedEventArgs e)
    {
        if (_isBusy || App.Engine.Coordinator.IsHostStreaming || XamlRoot == null) return;
        var acc = App.Engine.AccountService;
        bool isAddEmail = !acc.HasEmail && !acc.HasPassword;
        if (acc.HasEmail && !acc.HasPassword) return;

        int dlgStep = 0;
        int dlgAnimGen = 0;
        bool dlgSending = false;
        DateTimeOffset dlgCooldownUntil = DateTimeOffset.MinValue;
        var dlgCooldownTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };

        var stepIndicator = new TextBlock
        {
            Text = LocalizationService.Format("Acc_StepProgressFmt", 1, 2),
            FontSize = 12,
            Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"]
        };

        var step0Transform = new TranslateTransform();
        var pwdBox = new Controls.TogglePasswordBox
        {
            Header = LocalizationService.GetString("Acc_RowPassword"),
            PlaceholderText = LocalizationService.GetString("Acc_PasswordPlaceholder"),
            Visibility = isAddEmail ? Visibility.Collapsed : Visibility.Visible
        };
        var currentEmailHintText = new TextBlock
        {
            Text = LocalizationService.Format("Acc_ConfirmPrimaryEmailHintFmt", acc.CurrentEmail),
            FontSize = 12.5,
            TextWrapping = TextWrapping.Wrap,
            Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"],
            Visibility = isAddEmail ? Visibility.Collapsed : Visibility.Visible
        };
        var currentEmailBox = new TextBox
        {
            Header = LocalizationService.GetString("Acc_ConfirmCurrentEmailHeader"),
            PlaceholderText = LocalizationService.GetString("Acc_ConfirmEmailPlaceholder"),
            Visibility = isAddEmail ? Visibility.Collapsed : Visibility.Visible
        };
        var newEmailBox = new TextBox
        {
            Header = LocalizationService.GetString(isAddEmail ? "Acc_BindEmailHeader" : "Acc_NewEmailHeader"),
            PlaceholderText = LocalizationService.GetString("Acc_EmailPlaceholder")
        };
        var haveOtpBtn = new Button
        {
            Content = LocalizationService.GetString("Acc_WizardHaveOtpBtn"),
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
            BorderThickness = new Thickness(0),
            Height = 28,
            Padding = new Thickness(4, 2, 4, 2),
            FontSize = 12,
            Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"],
            HorizontalAlignment = HorizontalAlignment.Right
        };
        var step0Panel = new StackPanel { Spacing = 10, RenderTransform = step0Transform };
        if (!isAddEmail)
        {
            step0Panel.Children.Add(pwdBox);
            step0Panel.Children.Add(currentEmailHintText);
            step0Panel.Children.Add(currentEmailBox);
        }

        step0Panel.Children.Add(newEmailBox);
        step0Panel.Children.Add(haveOtpBtn);

        var step1Transform = new TranslateTransform();
        var targetEmailSummary = new TextBlock
        {
            FontSize = 13,
            Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"],
            TextWrapping = TextWrapping.Wrap
        };
        var otpBox = CreateEmailCodeBox();
        var resendBtn = new Button
        {
            Content = LocalizationService.GetString("Acc_WizardResendBtn"),
            CornerRadius = new CornerRadius(6),
            HorizontalAlignment = HorizontalAlignment.Left
        };
        var step1Panel = new StackPanel
            { Spacing = 10, Visibility = Visibility.Collapsed, RenderTransform = step1Transform };
        step1Panel.Children.Add(targetEmailSummary);
        step1Panel.Children.Add(otpBox);
        step1Panel.Children.Add(resendBtn);

        var stageHost = new Grid { MinWidth = 340, MaxWidth = 400 };
        stageHost.SizeChanged += SlideHost_SizeChanged;
        stageHost.Children.Add(step0Panel);
        stageHost.Children.Add(step1Panel);

        var feedbackText = new TextBlock
        {
            FontSize = 12,
            TextWrapping = TextWrapping.Wrap,
            MaxWidth = 380,
            Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"]
        };

        var rootPanel = new StackPanel { Spacing = 10, MinWidth = 340, MaxWidth = 400 };
        rootPanel.Children.Add(stepIndicator);
        rootPanel.Children.Add(stageHost);
        rootPanel.Children.Add(feedbackText);

        var dlg = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = LocalizationService.GetString(isAddEmail ? "Acc_AddEmailBtn" : "Acc_ChangeEmailBtn"),
            Content = rootPanel,
            PrimaryButtonText = LocalizationService.GetString("Acc_WizardSendAndNextBtn"),
            CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
            DefaultButton = ContentDialogButton.Primary
        };

        void UpdateDialogCooldownUi()
        {
            int rem = (int)Math.Max(0, Math.Ceiling((dlgCooldownUntil - DateTimeOffset.UtcNow).TotalSeconds));
            if (rem > 0)
            {
                if (!dlgCooldownTimer.IsEnabled) dlgCooldownTimer.Start();
                resendBtn.IsEnabled = false;
                resendBtn.Content = LocalizationService.Format("Acc_OtpResendCooldownFmt", rem);
                if (dlgStep == 0)
                {
                    dlg.PrimaryButtonText = LocalizationService.Format("Acc_OtpSendCooldownFmt", rem);
                    dlg.IsPrimaryButtonEnabled = false;
                }
            }
            else
            {
                if (dlgCooldownTimer.IsEnabled) dlgCooldownTimer.Stop();
                resendBtn.IsEnabled = !dlgSending;
                resendBtn.Content = LocalizationService.GetString("Acc_WizardResendBtn");
                if (dlgStep == 0)
                {
                    dlg.PrimaryButtonText = LocalizationService.GetString("Acc_WizardSendAndNextBtn");
                    dlg.IsPrimaryButtonEnabled = !dlgSending;
                }
            }
        }

        dlgCooldownTimer.Tick += (_, _) => UpdateDialogCooldownUi();

        void SwitchDialogStep(int nextStep)
        {
            bool forward = nextStep > dlgStep;
            dlgStep = nextStep;
            stepIndicator.Text = LocalizationService.Format("Acc_StepProgressFmt", dlgStep + 1, 2);
            dlg.SecondaryButtonText = dlgStep == 1 ? LocalizationService.GetString("Acc_WizardBackBtn") : string.Empty;
            if (dlgStep == 1)
            {
                dlg.PrimaryButtonText = LocalizationService.GetString("Acc_SaveBtn");
                dlg.IsPrimaryButtonEnabled = true;
            }

            UpdateDialogCooldownUi();

            int gen = ++dlgAnimGen;
            if (dlgStep == 1)
            {
                targetEmailSummary.Text =
                    $"{LocalizationService.GetString(isAddEmail ? "Acc_BindEmailHeader" : "Acc_WizardNewEmail")}: {newEmailBox.Text.Trim()}";
                AnimateHorizontalSwap(step0Panel, step0Transform, step1Panel, step1Transform, forward: forward,
                    () => gen == dlgAnimGen, 44);
                DispatcherQueue.TryEnqueue(() => otpBox.Focus(FocusState.Programmatic));
            }
            else
            {
                AnimateHorizontalSwap(step1Panel, step1Transform, step0Panel, step0Transform, forward: forward,
                    () => gen == dlgAnimGen, 44);
                DispatcherQueue.TryEnqueue(() => newEmailBox.Focus(FocusState.Programmatic));
            }
        }

        haveOtpBtn.Click += (_, _) =>
        {
            string? pwd = isAddEmail ? null : pwdBox.Password;
            string nextMail = newEmailBox.Text.Trim();
            if (!isAddEmail && (string.IsNullOrEmpty(pwd) || pwd.Length < 8))
            {
                feedbackText.Text = LocalizationService.GetString("Acc_ErrPasswordLength");
                return;
            }

            if (string.IsNullOrWhiteSpace(nextMail) || !nextMail.Contains('@'))
            {
                feedbackText.Text = LocalizationService.GetString("Acc_ErrInvalidEmail");
                return;
            }

            feedbackText.Text = string.Empty;
            SwitchDialogStep(1);
        };

        async Task<bool> TriggerChangeEmailOtpAsync()
        {
            string? pwd = isAddEmail ? null : pwdBox.Password;
            string? curMail = isAddEmail ? null : currentEmailBox.Text.Trim();
            string nextMail = newEmailBox.Text.Trim();
            if (!isAddEmail && (string.IsNullOrEmpty(pwd) || pwd.Length < 8))
            {
                feedbackText.Text = LocalizationService.GetString("Acc_ErrPasswordLength");
                return false;
            }

            if (!isAddEmail && (string.IsNullOrWhiteSpace(curMail) || !curMail.Contains('@')))
            {
                feedbackText.Text = LocalizationService.GetString("Acc_ErrInvalidEmail");
                return false;
            }

            if (string.IsNullOrWhiteSpace(nextMail) || !nextMail.Contains('@'))
            {
                feedbackText.Text = LocalizationService.GetString("Acc_ErrInvalidEmail");
                return false;
            }

            var startRes = await acc.StartChangeEmailSendCodeAsync(pwd, curMail, nextMail);
            if (startRes.Code == OsmiumErrorCode.OtpCooldown)
            {
                var cd = startRes.RetryAfter.HasValue && startRes.RetryAfter.Value.TotalSeconds > 0
                    ? startRes.RetryAfter.Value
                    : TimeSpan.FromSeconds(60);
                dlgCooldownUntil = DateTimeOffset.UtcNow.Add(cd);
                UpdateDialogCooldownUi();
                feedbackText.Text = acc.FormatFriendlyError(startRes.Code, startRes.HttpStatusCode);
                return true;
            }

            if (!startRes.RequiresCaptcha || startRes.Challenge == null)
            {
                feedbackText.Text =
                    acc.FormatFriendlyError(startRes.Code, startRes.HttpStatusCode, startRes.RetryAfter);
                return false;
            }

            var pollRes = await CloudCaptchaWindow.ShowChallengeAsync<AccountOtpSentData>(acc, startRes.Challenge);
            if (pollRes == null)
            {
                feedbackText.Text = LocalizationService.GetString("Conn_CaptchaCancelled");
                return false;
            }

            if (pollRes.Ok)
            {
                dlgCooldownUntil = DateTimeOffset.UtcNow.AddSeconds(60);
                UpdateDialogCooldownUi();
                feedbackText.Text = LocalizationService.Format("Acc_OtpSentFmt", nextMail);
                return true;
            }

            if (pollRes.Code == OsmiumErrorCode.OtpCooldown)
            {
                var cd = pollRes.RetryAfter.HasValue && pollRes.RetryAfter.Value.TotalSeconds > 0
                    ? pollRes.RetryAfter.Value
                    : TimeSpan.FromSeconds(60);
                dlgCooldownUntil = DateTimeOffset.UtcNow.Add(cd);
                UpdateDialogCooldownUi();
            }

            feedbackText.Text = acc.FormatFriendlyError(pollRes.Code, pollRes.HttpStatusCode, pollRes.RetryAfter);
            return false;
        }

        resendBtn.Click += async (_, _) =>
        {
            if (dlgSending || dlgCooldownUntil > DateTimeOffset.UtcNow) return;
            dlgSending = true;
            resendBtn.IsEnabled = false;
            try
            {
                await TriggerChangeEmailOtpAsync();
            }
            finally
            {
                dlgSending = false;
                UpdateDialogCooldownUi();
            }
        };

        dlg.SecondaryButtonClick += (_, args) =>
        {
            if (dlgStep == 1)
            {
                args.Cancel = true;
                SwitchDialogStep(0);
            }
        };

        dlg.PrimaryButtonClick += async (dialog, args) =>
        {
            var deferral = args.GetDeferral();
            try
            {
                if (dlgStep == 0)
                {
                    args.Cancel = true;
                    if (await TriggerChangeEmailOtpAsync())
                    {
                        SwitchDialogStep(1);
                    }

                    return;
                }

                string? pwd = isAddEmail ? null : pwdBox.Password;
                var res = await acc.ConfirmChangeEmailAsync(pwd, newEmailBox.Text, otpBox.Text);
                if (!res.Ok)
                {
                    args.Cancel = true;
                    feedbackText.Text = acc.FormatFriendlyError(res.Code, res.HttpStatusCode, res.RetryAfter);
                }
                else
                {
                    ShowStatus(
                        InfoBarSeverity.Success,
                        LocalizationService.GetString(isAddEmail ? "Acc_MsgEmailAddedNeedPwd" : "Acc_MsgEmailUpdated"));
                    RefreshViewState();
                    _ = App.Engine.SyncSignalingStatusAsync();
                }
            }
            finally
            {
                deferral.Complete();
            }
        };

        try
        {
            await dlg.ShowAsync();
        }
        finally
        {
            dlgCooldownTimer.Stop();
        }
    }

    private async void BtnSetPassword_Click(object sender, RoutedEventArgs e)
    {
        if (_isBusy || App.Engine.Coordinator.IsHostStreaming || XamlRoot == null) return;
        var acc = App.Engine.AccountService;
        if (!acc.HasEmail || acc.HasPassword) return;

        int dlgStep = 0;
        int dlgAnimGen = 0;
        bool dlgSending = false;
        DateTimeOffset dlgCooldownUntil = DateTimeOffset.MinValue;
        var dlgCooldownTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };

        var stepIndicator = new TextBlock
        {
            Text = LocalizationService.Format("Acc_StepProgressFmt", 1, 2),
            FontSize = 12,
            Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"]
        };

        var step0Transform = new TranslateTransform();
        var boundEmailText = new TextBlock
        {
            Text = LocalizationService.Format("Acc_ConfirmEmailHintFmt", acc.CurrentEmail),
            FontSize = 13,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            TextWrapping = TextWrapping.Wrap
        };
        var confirmEmailBox = new TextBox
        {
            Header = LocalizationService.GetString("Acc_ConfirmEmailHeader"),
            PlaceholderText = LocalizationService.GetString("Acc_ConfirmEmailPlaceholder")
        };
        var haveOtpBtn = new Button
        {
            Content = LocalizationService.GetString("Acc_WizardHaveOtpBtn"),
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
            BorderThickness = new Thickness(0),
            Height = 28,
            Padding = new Thickness(4, 2, 4, 2),
            FontSize = 12,
            Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"],
            HorizontalAlignment = HorizontalAlignment.Right
        };
        var step0Panel = new StackPanel { Spacing = 10, RenderTransform = step0Transform };
        step0Panel.Children.Add(boundEmailText);
        step0Panel.Children.Add(confirmEmailBox);
        step0Panel.Children.Add(haveOtpBtn);

        var step1Transform = new TranslateTransform();
        var otpBox = CreateEmailCodeBox();
        var newPwdBox = new Controls.TogglePasswordBox
        {
            Header = LocalizationService.GetString("Acc_RowPassword"),
            PlaceholderText = LocalizationService.GetString("Acc_PasswordPlaceholder")
        };
        var confirmPwdBox = new Controls.TogglePasswordBox
        {
            Header = LocalizationService.GetString("Acc_RowConfirmPassword"),
            PlaceholderText = LocalizationService.GetString("Acc_ConfirmPasswordPlaceholder")
        };
        var resendBtn = new Button
        {
            Content = LocalizationService.GetString("Acc_WizardResendBtn"),
            CornerRadius = new CornerRadius(6),
            HorizontalAlignment = HorizontalAlignment.Left
        };
        var step1Panel = new StackPanel
            { Spacing = 10, Visibility = Visibility.Collapsed, RenderTransform = step1Transform };
        step1Panel.Children.Add(otpBox);
        step1Panel.Children.Add(newPwdBox);
        step1Panel.Children.Add(confirmPwdBox);
        step1Panel.Children.Add(resendBtn);

        var stageHost = new Grid { MinWidth = 340, MaxWidth = 400 };
        stageHost.SizeChanged += SlideHost_SizeChanged;
        stageHost.Children.Add(step0Panel);
        stageHost.Children.Add(step1Panel);

        var feedbackText = new TextBlock
        {
            FontSize = 12,
            TextWrapping = TextWrapping.Wrap,
            MaxWidth = 380,
            Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"]
        };

        var rootPanel = new StackPanel { Spacing = 10, MinWidth = 340, MaxWidth = 400 };
        rootPanel.Children.Add(stepIndicator);
        rootPanel.Children.Add(stageHost);
        rootPanel.Children.Add(feedbackText);

        var dlg = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = LocalizationService.GetString("Acc_RowSetPassword"),
            Content = rootPanel,
            PrimaryButtonText = LocalizationService.GetString("Acc_WizardSendAndNextBtn"),
            CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
            DefaultButton = ContentDialogButton.Primary
        };

        void UpdateDialogCooldownUi()
        {
            int rem = (int)Math.Max(0, Math.Ceiling((dlgCooldownUntil - DateTimeOffset.UtcNow).TotalSeconds));
            if (rem > 0)
            {
                if (!dlgCooldownTimer.IsEnabled) dlgCooldownTimer.Start();
                resendBtn.IsEnabled = false;
                resendBtn.Content = LocalizationService.Format("Acc_OtpResendCooldownFmt", rem);
                if (dlgStep == 0)
                {
                    dlg.PrimaryButtonText = LocalizationService.Format("Acc_OtpSendCooldownFmt", rem);
                    dlg.IsPrimaryButtonEnabled = false;
                }
            }
            else
            {
                if (dlgCooldownTimer.IsEnabled) dlgCooldownTimer.Stop();
                resendBtn.IsEnabled = !dlgSending;
                resendBtn.Content = LocalizationService.GetString("Acc_WizardResendBtn");
                if (dlgStep == 0)
                {
                    dlg.PrimaryButtonText = LocalizationService.GetString("Acc_WizardSendAndNextBtn");
                    dlg.IsPrimaryButtonEnabled = !dlgSending;
                }
            }
        }

        dlgCooldownTimer.Tick += (_, _) => UpdateDialogCooldownUi();

        void SwitchDialogStep(int nextStep)
        {
            bool forward = nextStep > dlgStep;
            dlgStep = nextStep;
            stepIndicator.Text = LocalizationService.Format("Acc_StepProgressFmt", dlgStep + 1, 2);
            dlg.SecondaryButtonText = dlgStep == 1 ? LocalizationService.GetString("Acc_WizardBackBtn") : string.Empty;
            if (dlgStep == 1)
            {
                dlg.PrimaryButtonText = LocalizationService.GetString("Acc_SaveBtn");
                dlg.IsPrimaryButtonEnabled = true;
            }

            UpdateDialogCooldownUi();

            int gen = ++dlgAnimGen;
            if (dlgStep == 1)
            {
                AnimateHorizontalSwap(step0Panel, step0Transform, step1Panel, step1Transform, forward: forward,
                    () => gen == dlgAnimGen, 44);
                DispatcherQueue.TryEnqueue(() => otpBox.Focus(FocusState.Programmatic));
            }
            else
            {
                AnimateHorizontalSwap(step1Panel, step1Transform, step0Panel, step0Transform, forward: forward,
                    () => gen == dlgAnimGen, 44);
            }
        }

        haveOtpBtn.Click += (_, _) =>
        {
            feedbackText.Text = string.Empty;
            SwitchDialogStep(1);
        };

        async Task<bool> TriggerSetPasswordOtpAsync()
        {
            string confirmMail = confirmEmailBox.Text.Trim();
            if (string.IsNullOrWhiteSpace(confirmMail) || !confirmMail.Contains('@'))
            {
                feedbackText.Text = LocalizationService.GetString("Acc_ErrInvalidEmail");
                return false;
            }

            var startRes = await acc.StartSetPasswordSendCodeAsync(confirmMail);
            if (startRes.Code == OsmiumErrorCode.OtpCooldown)
            {
                var cd = startRes.RetryAfter.HasValue && startRes.RetryAfter.Value.TotalSeconds > 0
                    ? startRes.RetryAfter.Value
                    : TimeSpan.FromSeconds(60);
                dlgCooldownUntil = DateTimeOffset.UtcNow.Add(cd);
                UpdateDialogCooldownUi();
                feedbackText.Text = acc.FormatFriendlyError(startRes.Code, startRes.HttpStatusCode);
                return true;
            }

            if (!startRes.RequiresCaptcha || startRes.Challenge == null)
            {
                feedbackText.Text =
                    acc.FormatFriendlyError(startRes.Code, startRes.HttpStatusCode, startRes.RetryAfter);
                return false;
            }

            var pollRes = await CloudCaptchaWindow.ShowChallengeAsync<AccountOtpSentData>(acc, startRes.Challenge);
            if (pollRes == null)
            {
                feedbackText.Text = LocalizationService.GetString("Conn_CaptchaCancelled");
                return false;
            }

            if (pollRes.Ok)
            {
                dlgCooldownUntil = DateTimeOffset.UtcNow.AddSeconds(60);
                UpdateDialogCooldownUi();
                feedbackText.Text = LocalizationService.Format("Acc_OtpSentFmt", acc.CurrentEmail);
                return true;
            }

            if (pollRes.Code == OsmiumErrorCode.OtpCooldown)
            {
                var cd = pollRes.RetryAfter.HasValue && pollRes.RetryAfter.Value.TotalSeconds > 0
                    ? pollRes.RetryAfter.Value
                    : TimeSpan.FromSeconds(60);
                dlgCooldownUntil = DateTimeOffset.UtcNow.Add(cd);
                UpdateDialogCooldownUi();
            }

            feedbackText.Text = acc.FormatFriendlyError(pollRes.Code, pollRes.HttpStatusCode, pollRes.RetryAfter);
            return false;
        }

        resendBtn.Click += async (_, _) =>
        {
            if (dlgSending || dlgCooldownUntil > DateTimeOffset.UtcNow) return;
            dlgSending = true;
            resendBtn.IsEnabled = false;
            try
            {
                await TriggerSetPasswordOtpAsync();
            }
            finally
            {
                dlgSending = false;
                UpdateDialogCooldownUi();
            }
        };

        dlg.SecondaryButtonClick += (_, args) =>
        {
            if (dlgStep == 1)
            {
                args.Cancel = true;
                SwitchDialogStep(0);
            }
        };

        dlg.PrimaryButtonClick += async (dialog, args) =>
        {
            var deferral = args.GetDeferral();
            try
            {
                if (dlgStep == 0)
                {
                    args.Cancel = true;
                    if (await TriggerSetPasswordOtpAsync())
                    {
                        SwitchDialogStep(1);
                    }

                    return;
                }

                string otp = otpBox.Text.Trim();
                if (otp.Length != 6 || !otp.All(char.IsDigit))
                {
                    args.Cancel = true;
                    feedbackText.Text = LocalizationService.GetString("Acc_ErrEnterOtpFirst");
                    return;
                }

                string newPwd = newPwdBox.Password;
                if (string.IsNullOrEmpty(newPwd) || newPwd.Length < 8 || newPwd.Length > 128)
                {
                    args.Cancel = true;
                    feedbackText.Text = LocalizationService.GetString("Acc_ErrPasswordLength");
                    return;
                }

                if (newPwd != confirmPwdBox.Password)
                {
                    args.Cancel = true;
                    feedbackText.Text = LocalizationService.GetString("Acc_ErrPasswordMismatch");
                    return;
                }

                var res = await acc.ConfirmSetPasswordAsync(otp, newPwd);
                if (!res.Ok)
                {
                    args.Cancel = true;
                    feedbackText.Text = acc.FormatFriendlyError(res.Code, res.HttpStatusCode, res.RetryAfter);
                }
                else
                {
                    ShowStatus(InfoBarSeverity.Success, LocalizationService.GetString("Acc_MsgPasswordSetSuccess"));
                    RefreshViewState();
                    _ = App.Engine.SyncSignalingStatusAsync();
                }
            }
            finally
            {
                deferral.Complete();
            }
        };

        try
        {
            await dlg.ShowAsync();
        }
        finally
        {
            dlgCooldownTimer.Stop();
        }
    }

    private async void BtnRefreshStatus_Click(object sender, RoutedEventArgs e)
    {
        if (_isBusy) return;
        SetBusy(true);
        try
        {
            await RefreshAllAccountDataAsync();
            RefreshViewState();
        }
        finally
        {
            SetBusy(false);
        }
    }

    private async void BtnManageRecoveryEmail_Click(object sender, RoutedEventArgs e)
    {
        if (_isBusy || App.Engine.Coordinator.IsHostStreaming || XamlRoot == null) return;
        var acc = App.Engine.AccountService;
        if (!acc.IsProfileComplete) return;
        bool hasExisting = acc.HasRecoveryEmail;

        int dlgStep = 0;
        bool dlgSending = false;
        DateTimeOffset dlgCooldownUntil = DateTimeOffset.MinValue;
        var dlgCooldownTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };

        var stepIndicator = new TextBlock
        {
            Text = LocalizationService.Format("Acc_StepProgressFmt", 1, 2),
            FontSize = 12,
            Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"]
        };

        var pwdBox = new Controls.TogglePasswordBox
        {
            Header = LocalizationService.GetString("Acc_RowPassword"),
            PlaceholderText = LocalizationService.GetString("Acc_PasswordPlaceholder")
        };
        var primaryHintText = new TextBlock
        {
            Text = LocalizationService.Format("Acc_ConfirmPrimaryEmailHintFmt", acc.CurrentEmail),
            FontSize = 12.5,
            TextWrapping = TextWrapping.Wrap,
            Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"]
        };
        var currentEmailBox = new TextBox
        {
            Header = LocalizationService.GetString("Acc_ConfirmCurrentEmailHeader"),
            PlaceholderText = LocalizationService.GetString("Acc_ConfirmEmailPlaceholder")
        };
        var recoveryEmailBox = new TextBox
        {
            Header = LocalizationService.GetString("Acc_RecoveryEmailHeader"),
            PlaceholderText = LocalizationService.GetString("Acc_RecoveryEmailPlaceholder")
        };
        var step0Panel = new StackPanel { Spacing = 10 };
        step0Panel.Children.Add(pwdBox);
        step0Panel.Children.Add(primaryHintText);
        step0Panel.Children.Add(currentEmailBox);
        step0Panel.Children.Add(recoveryEmailBox);

        var otpSummaryText = new TextBlock
        {
            FontSize = 13,
            Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"],
            TextWrapping = TextWrapping.Wrap
        };
        var otpBox = CreateEmailCodeBox();
        var resendBtn = new Button
        {
            Content = LocalizationService.GetString("Acc_WizardResendBtn"),
            CornerRadius = new CornerRadius(6),
            HorizontalAlignment = HorizontalAlignment.Left
        };
        var step1Panel = new StackPanel { Spacing = 10, Visibility = Visibility.Collapsed };
        step1Panel.Children.Add(otpSummaryText);
        step1Panel.Children.Add(otpBox);
        step1Panel.Children.Add(resendBtn);

        var feedbackText = new TextBlock
        {
            FontSize = 12,
            TextWrapping = TextWrapping.Wrap,
            MaxWidth = 380,
            Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"]
        };

        var rootPanel = new StackPanel { Spacing = 10, MinWidth = 340, MaxWidth = 400 };
        rootPanel.Children.Add(stepIndicator);
        rootPanel.Children.Add(step0Panel);
        rootPanel.Children.Add(step1Panel);
        rootPanel.Children.Add(feedbackText);

        var dlg = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = LocalizationService.GetString(hasExisting
                ? "Acc_RecoveryEmailChangeTitle"
                : "Acc_RecoveryEmailAddTitle"),
            Content = rootPanel,
            PrimaryButtonText = LocalizationService.GetString("Acc_WizardSendAndNextBtn"),
            CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
            DefaultButton = ContentDialogButton.Primary
        };

        void UpdateCooldownUi()
        {
            int rem = (int)Math.Max(0, Math.Ceiling((dlgCooldownUntil - DateTimeOffset.UtcNow).TotalSeconds));
            if (rem > 0)
            {
                if (!dlgCooldownTimer.IsEnabled) dlgCooldownTimer.Start();
                resendBtn.IsEnabled = false;
                resendBtn.Content = LocalizationService.Format("Acc_OtpResendCooldownFmt", rem);
                if (dlgStep == 0)
                {
                    dlg.PrimaryButtonText = LocalizationService.Format("Acc_OtpSendCooldownFmt", rem);
                    dlg.IsPrimaryButtonEnabled = false;
                }
            }
            else
            {
                if (dlgCooldownTimer.IsEnabled) dlgCooldownTimer.Stop();
                resendBtn.IsEnabled = !dlgSending;
                resendBtn.Content = LocalizationService.GetString("Acc_WizardResendBtn");
                if (dlgStep == 0)
                {
                    dlg.PrimaryButtonText = LocalizationService.GetString("Acc_WizardSendAndNextBtn");
                    dlg.IsPrimaryButtonEnabled = !dlgSending;
                }
            }
        }

        dlgCooldownTimer.Tick += (_, _) => UpdateCooldownUi();

        async Task<bool> SendOtpAsync()
        {
            string pwd = pwdBox.Password;
            string curMail = currentEmailBox.Text.Trim();
            string recMail = recoveryEmailBox.Text.Trim();
            if (string.IsNullOrEmpty(pwd) || pwd.Length < 8)
            {
                feedbackText.Text = LocalizationService.GetString("Acc_ErrPasswordLength");
                return false;
            }

            if (string.IsNullOrWhiteSpace(curMail) || !curMail.Contains('@') ||
                string.IsNullOrWhiteSpace(recMail) || !recMail.Contains('@'))
            {
                feedbackText.Text = LocalizationService.GetString("Acc_ErrInvalidEmail");
                return false;
            }

            var startRes = await acc.StartBindRecoveryEmailSendCodeAsync(pwd, curMail, recMail);
            if (startRes.Code == OsmiumErrorCode.OtpCooldown)
            {
                var cd = startRes.RetryAfter.HasValue && startRes.RetryAfter.Value.TotalSeconds > 0
                    ? startRes.RetryAfter.Value
                    : TimeSpan.FromSeconds(60);
                dlgCooldownUntil = DateTimeOffset.UtcNow.Add(cd);
                UpdateCooldownUi();
                feedbackText.Text = acc.FormatFriendlyError(startRes.Code, startRes.HttpStatusCode);
                return true;
            }

            if (!startRes.RequiresCaptcha || startRes.Challenge == null)
            {
                feedbackText.Text =
                    acc.FormatFriendlyError(startRes.Code, startRes.HttpStatusCode, startRes.RetryAfter);
                return false;
            }

            var pollRes = await CloudCaptchaWindow.ShowChallengeAsync<AccountOtpSentData>(acc, startRes.Challenge);
            if (pollRes == null)
            {
                feedbackText.Text = LocalizationService.GetString("Conn_CaptchaCancelled");
                return false;
            }

            if (pollRes.Ok)
            {
                dlgCooldownUntil = DateTimeOffset.UtcNow.AddSeconds(60);
                UpdateCooldownUi();
                feedbackText.Text = LocalizationService.Format("Acc_OtpSentFmt", recMail);
                return true;
            }

            feedbackText.Text = acc.FormatFriendlyError(pollRes.Code, pollRes.HttpStatusCode, pollRes.RetryAfter);
            return false;
        }

        resendBtn.Click += async (_, _) =>
        {
            if (dlgSending || dlgCooldownUntil > DateTimeOffset.UtcNow) return;
            dlgSending = true;
            resendBtn.IsEnabled = false;
            try
            {
                await SendOtpAsync();
            }
            finally
            {
                dlgSending = false;
                UpdateCooldownUi();
            }
        };

        dlg.SecondaryButtonClick += (_, args) =>
        {
            if (dlgStep == 1)
            {
                args.Cancel = true;
                dlgStep = 0;
                stepIndicator.Text = LocalizationService.Format("Acc_StepProgressFmt", 1, 2);
                step0Panel.Visibility = Visibility.Visible;
                step1Panel.Visibility = Visibility.Collapsed;
                dlg.SecondaryButtonText = string.Empty;
                UpdateCooldownUi();
            }
        };

        dlg.PrimaryButtonClick += async (_, args) =>
        {
            var deferral = args.GetDeferral();
            try
            {
                if (dlgStep == 0)
                {
                    args.Cancel = true;
                    if (await SendOtpAsync())
                    {
                        dlgStep = 1;
                        stepIndicator.Text = LocalizationService.Format("Acc_StepProgressFmt", 2, 2);
                        otpSummaryText.Text =
                            LocalizationService.Format("Acc_OtpSentFmt", recoveryEmailBox.Text.Trim());
                        step0Panel.Visibility = Visibility.Collapsed;
                        step1Panel.Visibility = Visibility.Visible;
                        dlg.SecondaryButtonText = LocalizationService.GetString("Acc_WizardBackBtn");
                        dlg.PrimaryButtonText = LocalizationService.GetString("Acc_SaveBtn");
                        dlg.IsPrimaryButtonEnabled = true;
                        DispatcherQueue.TryEnqueue(() => otpBox.Focus(FocusState.Programmatic));
                    }

                    return;
                }

                string otp = otpBox.Text.Trim();
                if (otp.Length != 6 || !otp.All(char.IsDigit))
                {
                    args.Cancel = true;
                    feedbackText.Text = LocalizationService.GetString("Acc_ErrEnterOtpFirst");
                    return;
                }

                var res = await acc.ConfirmBindRecoveryEmailAsync(pwdBox.Password, recoveryEmailBox.Text.Trim(), otp);
                if (!res.Ok)
                {
                    args.Cancel = true;
                    feedbackText.Text = acc.FormatFriendlyError(res.Code, res.HttpStatusCode, res.RetryAfter);
                }
                else
                {
                    ShowStatus(InfoBarSeverity.Success, LocalizationService.GetString("Acc_MsgRecoveryEmailUpdated"));
                    RefreshViewState();
                }
            }
            finally
            {
                deferral.Complete();
            }
        };

        try
        {
            await dlg.ShowAsync();
        }
        finally
        {
            dlgCooldownTimer.Stop();
        }
    }

    private async void BtnRemoveRecoveryEmail_Click(object sender, RoutedEventArgs e)
    {
        if (_isBusy || App.Engine.Coordinator.IsHostStreaming || XamlRoot == null) return;
        var acc = App.Engine.AccountService;
        if (!acc.IsProfileComplete || !acc.HasRecoveryEmail) return;

        int dlgStep = 0;
        bool dlgSending = false;
        DateTimeOffset dlgCooldownUntil = DateTimeOffset.MinValue;
        var dlgCooldownTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };

        var stepIndicator = new TextBlock
        {
            Text = LocalizationService.Format("Acc_StepProgressFmt", 1, 2),
            FontSize = 12,
            Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"]
        };

        var pwdBox = new Controls.TogglePasswordBox
        {
            Header = LocalizationService.GetString("Acc_RowPassword"),
            PlaceholderText = LocalizationService.GetString("Acc_PasswordPlaceholder")
        };
        var hintText = new TextBlock
        {
            Text = LocalizationService.Format("Acc_ConfirmPrimaryEmailHintFmt", acc.CurrentEmail),
            FontSize = 12.5,
            TextWrapping = TextWrapping.Wrap,
            Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"]
        };
        var confirmEmailBox = new TextBox
        {
            Header = LocalizationService.GetString("Acc_ConfirmEmailHeader"),
            PlaceholderText = LocalizationService.GetString("Acc_ConfirmEmailPlaceholder")
        };
        var step0Panel = new StackPanel { Spacing = 10 };
        step0Panel.Children.Add(pwdBox);
        step0Panel.Children.Add(hintText);
        step0Panel.Children.Add(confirmEmailBox);

        var otpBox = CreateEmailCodeBox();
        var resendBtn = new Button
        {
            Content = LocalizationService.GetString("Acc_WizardResendBtn"),
            CornerRadius = new CornerRadius(6),
            HorizontalAlignment = HorizontalAlignment.Left
        };
        var step1Panel = new StackPanel { Spacing = 10, Visibility = Visibility.Collapsed };
        step1Panel.Children.Add(otpBox);
        step1Panel.Children.Add(resendBtn);

        var feedbackText = new TextBlock
        {
            FontSize = 12,
            TextWrapping = TextWrapping.Wrap,
            MaxWidth = 380,
            Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"]
        };

        var rootPanel = new StackPanel { Spacing = 10, MinWidth = 340, MaxWidth = 400 };
        rootPanel.Children.Add(stepIndicator);
        rootPanel.Children.Add(step0Panel);
        rootPanel.Children.Add(step1Panel);
        rootPanel.Children.Add(feedbackText);

        var dlg = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = LocalizationService.GetString("Acc_RecoveryEmailRemoveTitle"),
            Content = rootPanel,
            PrimaryButtonText = LocalizationService.GetString("Acc_WizardSendAndNextBtn"),
            CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
            DefaultButton = ContentDialogButton.Primary
        };

        void UpdateCooldownUi()
        {
            int rem = (int)Math.Max(0, Math.Ceiling((dlgCooldownUntil - DateTimeOffset.UtcNow).TotalSeconds));
            if (rem > 0)
            {
                if (!dlgCooldownTimer.IsEnabled) dlgCooldownTimer.Start();
                resendBtn.IsEnabled = false;
                resendBtn.Content = LocalizationService.Format("Acc_OtpResendCooldownFmt", rem);
                if (dlgStep == 0)
                {
                    dlg.PrimaryButtonText = LocalizationService.Format("Acc_OtpSendCooldownFmt", rem);
                    dlg.IsPrimaryButtonEnabled = false;
                }
            }
            else
            {
                if (dlgCooldownTimer.IsEnabled) dlgCooldownTimer.Stop();
                resendBtn.IsEnabled = !dlgSending;
                resendBtn.Content = LocalizationService.GetString("Acc_WizardResendBtn");
                if (dlgStep == 0)
                {
                    dlg.PrimaryButtonText = LocalizationService.GetString("Acc_WizardSendAndNextBtn");
                    dlg.IsPrimaryButtonEnabled = !dlgSending;
                }
            }
        }

        dlgCooldownTimer.Tick += (_, _) => UpdateCooldownUi();

        async Task<bool> SendOtpAsync()
        {
            string pwd = pwdBox.Password;
            string confirmMail = confirmEmailBox.Text.Trim();
            if (string.IsNullOrEmpty(pwd) || pwd.Length < 8)
            {
                feedbackText.Text = LocalizationService.GetString("Acc_ErrPasswordLength");
                return false;
            }

            if (string.IsNullOrWhiteSpace(confirmMail) || !confirmMail.Contains('@'))
            {
                feedbackText.Text = LocalizationService.GetString("Acc_ErrInvalidEmail");
                return false;
            }

            var startRes = await acc.StartRemoveRecoveryEmailSendCodeAsync(pwd, confirmMail);
            if (startRes.Code == OsmiumErrorCode.OtpCooldown)
            {
                var cd = startRes.RetryAfter.HasValue && startRes.RetryAfter.Value.TotalSeconds > 0
                    ? startRes.RetryAfter.Value
                    : TimeSpan.FromSeconds(60);
                dlgCooldownUntil = DateTimeOffset.UtcNow.Add(cd);
                UpdateCooldownUi();
                feedbackText.Text = acc.FormatFriendlyError(startRes.Code, startRes.HttpStatusCode);
                return true;
            }

            if (!startRes.RequiresCaptcha || startRes.Challenge == null)
            {
                feedbackText.Text =
                    acc.FormatFriendlyError(startRes.Code, startRes.HttpStatusCode, startRes.RetryAfter);
                return false;
            }

            var pollRes = await CloudCaptchaWindow.ShowChallengeAsync<AccountOtpSentData>(acc, startRes.Challenge);
            if (pollRes == null)
            {
                feedbackText.Text = LocalizationService.GetString("Conn_CaptchaCancelled");
                return false;
            }

            if (pollRes.Ok)
            {
                dlgCooldownUntil = DateTimeOffset.UtcNow.AddSeconds(60);
                UpdateCooldownUi();
                feedbackText.Text = LocalizationService.Format("Acc_OtpSentFmt", acc.CurrentEmail);
                return true;
            }

            feedbackText.Text = acc.FormatFriendlyError(pollRes.Code, pollRes.HttpStatusCode, pollRes.RetryAfter);
            return false;
        }

        resendBtn.Click += async (_, _) =>
        {
            if (dlgSending || dlgCooldownUntil > DateTimeOffset.UtcNow) return;
            dlgSending = true;
            resendBtn.IsEnabled = false;
            try
            {
                await SendOtpAsync();
            }
            finally
            {
                dlgSending = false;
                UpdateCooldownUi();
            }
        };

        dlg.PrimaryButtonClick += async (_, args) =>
        {
            var deferral = args.GetDeferral();
            try
            {
                if (dlgStep == 0)
                {
                    args.Cancel = true;
                    if (await SendOtpAsync())
                    {
                        dlgStep = 1;
                        stepIndicator.Text = LocalizationService.Format("Acc_StepProgressFmt", 2, 2);
                        step0Panel.Visibility = Visibility.Collapsed;
                        step1Panel.Visibility = Visibility.Visible;
                        dlg.PrimaryButtonText = LocalizationService.GetString("Acc_RemoveRecoveryEmailBtn");
                        dlg.IsPrimaryButtonEnabled = true;
                        DispatcherQueue.TryEnqueue(() => otpBox.Focus(FocusState.Programmatic));
                    }

                    return;
                }

                string otp = otpBox.Text.Trim();
                if (otp.Length != 6 || !otp.All(char.IsDigit))
                {
                    args.Cancel = true;
                    feedbackText.Text = LocalizationService.GetString("Acc_ErrEnterOtpFirst");
                    return;
                }

                var res = await acc.ConfirmRemoveRecoveryEmailAsync(pwdBox.Password, otp);
                if (!res.Ok)
                {
                    args.Cancel = true;
                    feedbackText.Text = acc.FormatFriendlyError(res.Code, res.HttpStatusCode, res.RetryAfter);
                }
                else
                {
                    ShowStatus(InfoBarSeverity.Success, LocalizationService.GetString("Acc_MsgRecoveryEmailRemoved"));
                    RefreshViewState();
                }
            }
            finally
            {
                deferral.Complete();
            }
        };

        try
        {
            await dlg.ShowAsync();
        }
        finally
        {
            dlgCooldownTimer.Stop();
        }
    }

    private async void BtnToggleLock_Click(object sender, RoutedEventArgs e)
    {
        if (_isBusy || App.Engine.Coordinator.IsHostStreaming || XamlRoot == null) return;
        var acc = App.Engine.AccountService;
        bool lockTarget = !acc.IsLocked;
        bool allowRecoveryChannel =
            !lockTarget && acc.HasRecoveryEmail && !string.IsNullOrWhiteSpace(acc.CurrentRecoveryEmail);

        int dlgStep = 0;
        bool lockSending = false;
        DateTimeOffset lockCooldownUntil = DateTimeOffset.MinValue;
        var lockCooldownTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };

        var stepIndicator = new TextBlock
        {
            Text = LocalizationService.Format("Acc_StepProgressFmt", 1, 2),
            FontSize = 12,
            Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"]
        };

        var channelCombo = new ComboBox
        {
            Header = LocalizationService.GetString("Acc_UnlockChannelHeader"),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            Visibility = allowRecoveryChannel ? Visibility.Visible : Visibility.Collapsed
        };
        if (allowRecoveryChannel)
        {
            channelCombo.Items.Add(LocalizationService.Format("Acc_RecoveryChannelPrimaryFmt", acc.CurrentEmail));
            channelCombo.Items.Add(LocalizationService.Format("Acc_RecoveryChannelRecoveryFmt",
                acc.CurrentRecoveryEmail));
            channelCombo.SelectedIndex = 0;
        }

        string SelectedChannel() => allowRecoveryChannel && channelCombo.SelectedIndex == 1 ? "recovery" : "primary";
        string SelectedMaskedEmail() => SelectedChannel() == "recovery" ? acc.CurrentRecoveryEmail : acc.CurrentEmail;

        var emailHintText = new TextBlock
        {
            Text = LocalizationService.Format("Acc_ConfirmEmailHintFmt", SelectedMaskedEmail()),
            FontSize = 13,
            TextWrapping = TextWrapping.Wrap,
            Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"]
        };
        var confirmEmailBox = new TextBox
        {
            Header = LocalizationService.GetString("Acc_ConfirmEmailHeader"),
            PlaceholderText = LocalizationService.GetString("Acc_ConfirmEmailPlaceholder")
        };
        channelCombo.SelectionChanged += (_, _) =>
        {
            emailHintText.Text = LocalizationService.Format("Acc_ConfirmEmailHintFmt", SelectedMaskedEmail());
            confirmEmailBox.Text = string.Empty;
        };

        var step0Panel = new StackPanel { Spacing = 10 };
        if (allowRecoveryChannel) step0Panel.Children.Add(channelCombo);
        step0Panel.Children.Add(emailHintText);
        step0Panel.Children.Add(confirmEmailBox);

        var codeBox = CreateEmailCodeBox();
        var resendBtn = new Button
        {
            Content = LocalizationService.GetString("Acc_WizardResendBtn"),
            CornerRadius = new CornerRadius(6),
            HorizontalAlignment = HorizontalAlignment.Left
        };
        var step1Panel = new StackPanel { Spacing = 10, Visibility = Visibility.Collapsed };
        step1Panel.Children.Add(codeBox);
        step1Panel.Children.Add(resendBtn);

        var feedback = new TextBlock
        {
            FontSize = 12,
            TextWrapping = TextWrapping.Wrap,
            MaxWidth = 380,
            Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"]
        };

        var panel = new StackPanel { Spacing = 10, MinWidth = 340, MaxWidth = 400 };
        panel.Children.Add(stepIndicator);
        panel.Children.Add(step0Panel);
        panel.Children.Add(step1Panel);
        panel.Children.Add(feedback);

        var dlg = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = LocalizationService.GetString(lockTarget ? "Acc_LockBtn" : "Acc_UnlockBtn"),
            Content = panel,
            PrimaryButtonText = LocalizationService.GetString("Acc_WizardSendAndNextBtn"),
            CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
            DefaultButton = ContentDialogButton.Primary
        };

        void UpdateLockCooldownUi()
        {
            int rem = (int)Math.Max(0, Math.Ceiling((lockCooldownUntil - DateTimeOffset.UtcNow).TotalSeconds));
            if (rem > 0)
            {
                if (!lockCooldownTimer.IsEnabled) lockCooldownTimer.Start();
                resendBtn.IsEnabled = false;
                resendBtn.Content = LocalizationService.Format("Acc_OtpResendCooldownFmt", rem);
                if (dlgStep == 0)
                {
                    dlg.PrimaryButtonText = LocalizationService.Format("Acc_OtpSendCooldownFmt", rem);
                    dlg.IsPrimaryButtonEnabled = false;
                }
            }
            else
            {
                if (lockCooldownTimer.IsEnabled) lockCooldownTimer.Stop();
                resendBtn.IsEnabled = !lockSending;
                resendBtn.Content = LocalizationService.GetString("Acc_WizardResendBtn");
                if (dlgStep == 0)
                {
                    dlg.PrimaryButtonText = LocalizationService.GetString("Acc_WizardSendAndNextBtn");
                    dlg.IsPrimaryButtonEnabled = !lockSending;
                }
            }
        }

        lockCooldownTimer.Tick += (_, _) => UpdateLockCooldownUi();

        async Task<bool> SendLockOtpAsync()
        {
            string confirmMail = confirmEmailBox.Text.Trim();
            if (string.IsNullOrWhiteSpace(confirmMail) || !confirmMail.Contains('@'))
            {
                feedback.Text = LocalizationService.GetString("Acc_ErrInvalidEmail");
                return false;
            }

            string ch = SelectedChannel();
            var startRes = lockTarget
                ? await acc.SendLockCodeAsync(confirmMail)
                : await acc.SendUnlockCodeAsync(confirmMail, ch);
            if (startRes.Code == OsmiumErrorCode.OtpCooldown)
            {
                var cd = startRes.RetryAfter.HasValue && startRes.RetryAfter.Value.TotalSeconds > 0
                    ? startRes.RetryAfter.Value
                    : TimeSpan.FromSeconds(60);
                lockCooldownUntil = DateTimeOffset.UtcNow.Add(cd);
                UpdateLockCooldownUi();
                feedback.Text = acc.FormatFriendlyError(startRes.Code, startRes.HttpStatusCode);
                return true;
            }

            if (!startRes.RequiresCaptcha || startRes.Challenge == null)
            {
                feedback.Text = acc.FormatFriendlyError(startRes.Code, startRes.HttpStatusCode, startRes.RetryAfter);
                return false;
            }

            var pollRes = await CloudCaptchaWindow.ShowChallengeAsync<AccountOtpSentData>(acc, startRes.Challenge);
            if (pollRes == null)
            {
                feedback.Text = LocalizationService.GetString("Conn_CaptchaCancelled");
                return false;
            }

            if (pollRes.Ok)
            {
                lockCooldownUntil = DateTimeOffset.UtcNow.AddSeconds(60);
                UpdateLockCooldownUi();
                feedback.Text = LocalizationService.Format("Acc_OtpSentFmt", SelectedMaskedEmail());
                return true;
            }

            if (pollRes.Code == OsmiumErrorCode.OtpCooldown)
            {
                var cd = pollRes.RetryAfter.HasValue && pollRes.RetryAfter.Value.TotalSeconds > 0
                    ? pollRes.RetryAfter.Value
                    : TimeSpan.FromSeconds(60);
                lockCooldownUntil = DateTimeOffset.UtcNow.Add(cd);
                UpdateLockCooldownUi();
            }

            feedback.Text = acc.FormatFriendlyError(pollRes.Code, pollRes.HttpStatusCode, pollRes.RetryAfter);
            return false;
        }

        resendBtn.Click += async (_, _) =>
        {
            if (lockSending || lockCooldownUntil > DateTimeOffset.UtcNow) return;
            lockSending = true;
            resendBtn.IsEnabled = false;
            try
            {
                await SendLockOtpAsync();
            }
            finally
            {
                lockSending = false;
                UpdateLockCooldownUi();
            }
        };

        dlg.SecondaryButtonClick += (_, args) =>
        {
            if (dlgStep == 1)
            {
                args.Cancel = true;
                dlgStep = 0;
                stepIndicator.Text = LocalizationService.Format("Acc_StepProgressFmt", 1, 2);
                step0Panel.Visibility = Visibility.Visible;
                step1Panel.Visibility = Visibility.Collapsed;
                dlg.SecondaryButtonText = string.Empty;
                UpdateLockCooldownUi();
            }
        };

        dlg.PrimaryButtonClick += async (_, args) =>
        {
            var deferral = args.GetDeferral();
            try
            {
                if (dlgStep == 0)
                {
                    args.Cancel = true;
                    if (await SendLockOtpAsync())
                    {
                        dlgStep = 1;
                        stepIndicator.Text = LocalizationService.Format("Acc_StepProgressFmt", 2, 2);
                        step0Panel.Visibility = Visibility.Collapsed;
                        step1Panel.Visibility = Visibility.Visible;
                        dlg.SecondaryButtonText = LocalizationService.GetString("Acc_WizardBackBtn");
                        dlg.PrimaryButtonText = LocalizationService.GetString("Dialog_Ok");
                        dlg.IsPrimaryButtonEnabled = true;
                        DispatcherQueue.TryEnqueue(() => codeBox.Focus(FocusState.Programmatic));
                    }

                    return;
                }

                string ch = SelectedChannel();
                var res = lockTarget
                    ? await acc.ConfirmLockAsync(codeBox.Text)
                    : await acc.ConfirmUnlockAsync(codeBox.Text, ch);
                if (!res.Ok)
                {
                    args.Cancel = true;
                    feedback.Text = acc.FormatFriendlyError(res.Code, res.HttpStatusCode);
                }
                else
                {
                    RefreshViewState();
                }
            }
            finally
            {
                deferral.Complete();
            }
        };

        try
        {
            await dlg.ShowAsync();
        }
        finally
        {
            lockCooldownTimer.Stop();
        }
    }

    private async void BtnManageBlacklist_Click(object sender, RoutedEventArgs e)
    {
        if (_isBusy || App.Engine.Coordinator.IsHostStreaming || XamlRoot == null) return;
        var acc = App.Engine.AccountService;
        var listPanel = new StackPanel { Spacing = 8, MinWidth = 340, MaxWidth = 420 };

        async Task ReloadBlacklistAsync()
        {
            listPanel.Children.Clear();
            var res = await acc.GetBlacklistAsync();
            var items = res.Data?.Items ?? [];
            if (items.Count == 0)
            {
                listPanel.Children.Add(new TextBlock
                {
                    Text = LocalizationService.GetString("Acc_BlacklistEmpty"),
                    FontSize = 13,
                    Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"]
                });
                return;
            }

            foreach (var item in items)
            {
                var row = new Grid { ColumnSpacing = 12, Padding = new Thickness(0, 4, 0, 4) };
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
                row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

                var txt = new TextBlock
                {
                    Text = $"{item.BlockedUsername} - {item.LocalTimeText}",
                    FontSize = 13,
                    VerticalAlignment = VerticalAlignment.Center,
                    TextWrapping = TextWrapping.Wrap
                };
                var unblockBtn = new Button
                {
                    Content = LocalizationService.GetString("Acc_UnblockBtn"),
                    CornerRadius = new CornerRadius(6)
                };
                string blockedId = item.BlockedUserId;
                unblockBtn.Click += async (_, _) =>
                {
                    unblockBtn.IsEnabled = false;
                    await acc.RemoveBlacklistUserAsync(blockedId);
                    await ReloadBlacklistAsync();
                };

                Grid.SetColumn(txt, 0);
                Grid.SetColumn(unblockBtn, 1);
                row.Children.Add(txt);
                row.Children.Add(unblockBtn);
                listPanel.Children.Add(row);
            }
        }

        await ReloadBlacklistAsync();

        var dlg = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = LocalizationService.GetString("Acc_ManageBlacklistBtn"),
            Content = new ScrollViewer
            {
                MaxHeight = 320,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                Content = listPanel
            },
            CloseButtonText = LocalizationService.GetString("Assist_OkBtn"),
            DefaultButton = ContentDialogButton.Close
        };
        await dlg.ShowAsync();
    }

    private async void BtnLogout_Click(object sender, RoutedEventArgs e)
    {
        if (_isBusy || App.Engine.Coordinator.IsHostStreaming || XamlRoot == null) return;
        var revokeAllCheck = new CheckBox
        {
            Content = LocalizationService.GetString("Acc_LogoutRevokeAllCheck"),
            IsChecked = false
        };
        var dlg = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = LocalizationService.GetString("Acc_LogoutBtn"),
            Content = revokeAllCheck,
            PrimaryButtonText = LocalizationService.GetString("Acc_LogoutBtn"),
            CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
            DefaultButton = ContentDialogButton.Primary
        };
        if (await dlg.ShowAsync() != ContentDialogResult.Primary) return;

        SetBusy(true);
        try
        {
            await App.Engine.AccountService.LogoutAsync(revokeAllCheck.IsChecked == true);
            _wizardStep = -1;
            RefreshViewState();
        }
        finally
        {
            SetBusy(false);
        }
    }

    private async void BtnDeleteAccount_Click(object sender, RoutedEventArgs e)
    {
        if (_isBusy || App.Engine.Coordinator.IsHostStreaming || XamlRoot == null) return;
        var acc = App.Engine.AccountService;
        var pwdBox = new Controls.TogglePasswordBox
        {
            Header = LocalizationService.GetString("Acc_RowPassword"),
            PlaceholderText = LocalizationService.GetString("Acc_PasswordPlaceholder")
        };
        var errText = new TextBlock
        {
            FontSize = 12,
            TextWrapping = TextWrapping.Wrap,
            MaxWidth = 380,
            Foreground = (Brush)Application.Current.Resources["SystemFillColorCriticalBrush"]
        };
        var panel = new StackPanel { Spacing = 10, MinWidth = 340, MaxWidth = 400 };
        panel.Children.Add(pwdBox);
        panel.Children.Add(errText);

        var dlg = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = LocalizationService.GetString("Acc_DeleteAccountBtn"),
            Content = panel,
            PrimaryButtonText = LocalizationService.GetString("Dialog_Ok"),
            CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
            DefaultButton = ContentDialogButton.Close
        };

        dlg.PrimaryButtonClick += async (_, args) =>
        {
            var deferral = args.GetDeferral();
            try
            {
                var res = await acc.DeleteAccountAsync(pwdBox.Password);
                if (!res.Ok)
                {
                    args.Cancel = true;
                    errText.Text = acc.FormatFriendlyError(res.Code, res.HttpStatusCode);
                }
                else
                {
                    _wizardStep = -1;
                    RefreshViewState();
                }
            }
            finally
            {
                deferral.Complete();
            }
        };

        await dlg.ShowAsync();
    }

    private async void BtnRefreshDevices_Click(object sender, RoutedEventArgs e)
        => await LoadDevicesTabAsync();

    private async Task LoadDevicesTabAsync(int offset = 0)
    {
        if (_loadingDevicesPage) return;
        _loadingDevicesPage = true;
        try
        {
            var account = App.Engine.AccountService;
            long generation = account.LoginGeneration;
            var res = offset == 0 ? await account.RefreshDevicesAsync() : await account.GetDevicesPageAsync(offset);
            if (generation != account.LoginGeneration) return;
            if (res.Ok && res.Data != null)
            {
                _devicePageOffset = offset;
                _nextDeviceOffset = res.Data.NextOffset;
                _totalDevices = res.Data.TotalDevices;
                _maximumDevices = res.Data.MaxDevices;
                RenderDevicesList(res.Data.Devices, explicitPage: true);
            }
            else
            {
                ShowStatus(InfoBarSeverity.Error, account.FormatFriendlyError(res.Code, res.HttpStatusCode));
            }
        }
        finally
        {
            _loadingDevicesPage = false;
        }
    }

    private void RenderDevicesList(IReadOnlyList<AccountDeviceDto> devices, bool explicitPage = false)
    {
        if (DevicesListPanel == null || !explicitPage && _devicePageOffset > 0) return;
        DevicesCountText.Text = $"{_totalDevices ?? devices.Count} / {_maximumDevices}";
        DevicesListPanel.Children.Clear();
        AddAccountPagination(DevicesListPanel,
            _devicePageOffset > 0 ? () => LoadDevicesTabAsync(Math.Max(0, _devicePageOffset - 100)) : null,
            _nextDeviceOffset is int next ? () => LoadDevicesTabAsync(next) : null);

        bool hostControlled = App.Engine.Coordinator.IsHostStreaming;
        bool profileComplete = App.Engine.AccountService.IsProfileComplete;
        string localId = DeviceIdentity.NormalizeDeviceId(App.Engine.SettingsService.Identity.DeviceId);
        var criticalBrush = Application.Current.Resources["SystemFillColorCriticalBrush"] as Brush;

        foreach (var dev in devices.Take(100))
        {
            string normId = DeviceIdentity.NormalizeDeviceId(dev.DeviceId);
            bool isCurrentDevice = string.Equals(normId, localId, StringComparison.Ordinal);
            string statusText = LocalizationService.GetString(App.DeviceStatusKey(dev));
            string ipText = string.IsNullOrWhiteSpace(dev.LastIp) ? "-" : dev.LastIp;

            var card = new Controls.SettingsRowCard
            {
                Title = $"{dev.DeviceName} - {dev.FormattedDeviceId}",
                Description = $"{statusText} - {dev.OsVersion} - {ipText}",
                Glyph = "\uF35A"
            };

            var rightStack = new StackPanel
                { Orientation = Orientation.Horizontal, Spacing = 8, VerticalAlignment = VerticalAlignment.Center };

            if (!isCurrentDevice && dev.IsComputerDevice && dev.AllowRemotePower)
            {
                var capturedPowerDev = dev;
                if (!dev.IsOnline)
                {
                    bool hasMacs = dev.WolMacs.Count > 0;
                    var wakeBtn = new Button
                    {
                        Content = LocalizationService.GetString("Power_ActionWake"),
                        CornerRadius = new CornerRadius(6),
                        IsEnabled = !hostControlled && profileComplete && hasMacs
                    };
                    if (!profileComplete)
                    {
                        ToolTipService.SetToolTip(wakeBtn,
                            LocalizationService.GetString("Power_ProfileIncompleteHint"));
                    }
                    else if (!hasMacs)
                    {
                        ToolTipService.SetToolTip(wakeBtn, LocalizationService.GetString("Power_TargetNoMacHint"));
                    }

                    wakeBtn.Click += async (_, _) =>
                    {
                        if (App.Engine.Coordinator.IsHostStreaming || XamlRoot == null) return;
                        wakeBtn.IsEnabled = false;
                        try
                        {
                            await RemotePowerDialogHelper.ExecuteAsync(
                                XamlRoot, ActualTheme, capturedPowerDev, "wake", requireConfirm: false);
                        }
                        finally
                        {
                            await LoadDevicesTabAsync(_devicePageOffset);
                        }
                    };
                    rightStack.Children.Add(wakeBtn);
                }
                else
                {
                    var restartBtn = new Button
                    {
                        Content = LocalizationService.GetString("Power_ActionRestart"),
                        CornerRadius = new CornerRadius(6),
                        IsEnabled = !hostControlled && profileComplete
                    };
                    var shutdownBtn = new Button
                    {
                        Content = LocalizationService.GetString("Power_ActionShutdown"),
                        CornerRadius = new CornerRadius(6),
                        Foreground = criticalBrush,
                        IsEnabled = !hostControlled && profileComplete
                    };
                    if (!profileComplete)
                    {
                        string tip = LocalizationService.GetString("Power_ProfileIncompleteHint");
                        ToolTipService.SetToolTip(restartBtn, tip);
                        ToolTipService.SetToolTip(shutdownBtn, tip);
                    }

                    restartBtn.Click += async (_, _) =>
                    {
                        if (App.Engine.Coordinator.IsHostStreaming || XamlRoot == null) return;
                        restartBtn.IsEnabled = false;
                        shutdownBtn.IsEnabled = false;
                        try
                        {
                            await RemotePowerDialogHelper.ExecuteAsync(
                                XamlRoot, ActualTheme, capturedPowerDev, "restart", requireConfirm: true);
                        }
                        finally
                        {
                            await LoadDevicesTabAsync(_devicePageOffset);
                        }
                    };
                    shutdownBtn.Click += async (_, _) =>
                    {
                        if (App.Engine.Coordinator.IsHostStreaming || XamlRoot == null) return;
                        restartBtn.IsEnabled = false;
                        shutdownBtn.IsEnabled = false;
                        try
                        {
                            await RemotePowerDialogHelper.ExecuteAsync(
                                XamlRoot, ActualTheme, capturedPowerDev, "shutdown", requireConfirm: true);
                        }
                        finally
                        {
                            await LoadDevicesTabAsync(_devicePageOffset);
                        }
                    };
                    rightStack.Children.Add(restartBtn);
                    rightStack.Children.Add(shutdownBtn);
                }
            }

            var renameBtn = new Button
            {
                Content = LocalizationService.GetString("Set_DeviceRenameBtn"),
                CornerRadius = new CornerRadius(6),
                IsEnabled = !hostControlled
            };
            var capturedDev = dev;
            renameBtn.Click += async (_, _) =>
            {
                if (App.Engine.Coordinator.IsHostStreaming || XamlRoot == null) return;
                var (updated, cleared) = await DeviceRenameDialogHelper.ShowAsync(XamlRoot, ActualTheme, capturedDev);
                if (updated)
                {
                    App.MainWindowInstance?.SyncSameAccountPeerNavItems();
                    ShowStatus(
                        InfoBarSeverity.Success,
                        LocalizationService.GetString(cleared ? "Set_DeviceRenameCleared" : "Set_DeviceRenameSuccess"));
                }
            };
            rightStack.Children.Add(renameBtn);

            var removeBtn = new Button
            {
                Content = LocalizationService.GetString("Acc_RemoveDeviceBtn"),
                CornerRadius = new CornerRadius(6),
                IsEnabled = !hostControlled
            };
            string targetId = dev.DeviceId;
            string normTargetId = DeviceIdentity.NormalizeDeviceId(targetId);
            removeBtn.Click += async (_, _) =>
            {
                if (App.Engine.Coordinator.IsHostStreaming) return;
                removeBtn.IsEnabled = false;
                try
                {
                    var res = await App.Engine.AccountService.RemoveDeviceAsync(targetId);
                    if (res.Ok)
                    {
                        var s = App.Engine.SettingsService.Settings;
                        if (s.HiddenSidebarDeviceIds != null && s.HiddenSidebarDeviceIds.Remove(normTargetId))
                        {
                            App.Engine.SettingsService.SaveSettings();
                        }

                        App.MainWindowInstance?.SyncSameAccountPeerNavItems();
                        ShowStatus(
                            InfoBarSeverity.Success,
                            LocalizationService.GetString("Set_DeviceSignOutSuccess"));
                        await LoadDevicesTabAsync(_devicePageOffset);
                    }
                    else
                    {
                        ShowStatus(
                            InfoBarSeverity.Error,
                            App.Engine.AccountService.FormatFriendlyError(res.Code, res.HttpStatusCode));
                        removeBtn.IsEnabled = !App.Engine.Coordinator.IsHostStreaming;
                    }
                }
                catch (Exception ex)
                {
                    ShowStatus(InfoBarSeverity.Error, ex.Message);
                    removeBtn.IsEnabled = !App.Engine.Coordinator.IsHostStreaming;
                }
            };
            rightStack.Children.Add(removeBtn);

            card.ActionContent = rightStack;
            DevicesListPanel.Children.Add(card);
        }
    }

    private async void BtnRefreshHistory_Click(object sender, RoutedEventArgs e)
        => await LoadHistoryTabAsync();

    private async Task LoadHistoryTabAsync(int direction = 0)
    {
        if (HistoryListPanel == null) return;
        var page = await ReadHistoryPageAsync(_loginPager, direction,
            App.Engine.AccountService.GetLoginHistoryAsync, data => data.NextCursor);
        if (page == null) return;
        HistoryListPanel.Children.Clear();
        AddAccountPagination(HistoryListPanel,
            _loginPager.Previous.Count > 0 ? () => LoadHistoryTabAsync(-1) : null,
            _loginPager.Next != null ? () => LoadHistoryTabAsync(1) : null);

        var records = page.Records;
        if (records.Count == 0)
        {
            HistoryListPanel.Children.Add(new TextBlock
            {
                Text = LocalizationService.GetString("Acc_HistoryEmpty"),
                FontSize = 13,
                Margin = new Thickness(8, 8, 0, 0),
                Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"]
            });
            return;
        }

        foreach (var rec in records.Take(100))
        {
            string resolvedName = App.Engine.AccountService.ResolveAccountDeviceName(rec.DeviceId, rec.DeviceName);
            var card = new Controls.SettingsRowCard
            {
                Title = $"{resolvedName} - {rec.FormattedDeviceId}",
                ShowIcon = false
            };
            string eventTag = rec.EventType switch
            {
                "qr_login" => $" - {LocalizationService.GetString("Acc_HistoryQrTag")}",
                "qr_login_external" => $" - {LocalizationService.GetString("Acc_HistoryQrExtTag")}",
                "oauth_google" => $" - {LocalizationService.GetString("Acc_OAuthGoogleBtn")}",
                "oauth_github" => $" - {LocalizationService.GetString("Acc_OAuthGitHubBtn")}",
                "oauth_apple" => $" - {LocalizationService.GetString("Acc_OAuthAppleBtn")}",
                "oauth_microsoft" => $" - {LocalizationService.GetString("Acc_OAuthMicrosoftBtn")}",
                "oauth_qq" => " - QQ",
                "oauth_wechat" => $" - {LocalizationService.GetString("Acc_OAuthWechatBtn")}",
                _ => string.Empty
            };
            card.ActionContent = new TextBlock
            {
                Text = $"{rec.LocalTimeText} - {rec.Ip} - {rec.OsVersion}{eventTag}",
                FontSize = 12,
                Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"],
                VerticalAlignment = VerticalAlignment.Center
            };
            HistoryListPanel.Children.Add(card);
        }
    }

    private async void BtnRefreshRemoteHistory_Click(object sender, RoutedEventArgs e)
        => await LoadRemoteHistoryTabAsync();

    private async Task LoadRemoteHistoryTabAsync(int direction = 0)
    {
        if (RemoteHistoryListPanel == null) return;
        var page = await ReadHistoryPageAsync(_remotePager, direction,
            App.Engine.AccountService.GetRemoteHistoryAsync, data => data.NextCursor);
        if (page == null) return;
        var records = page.Records.Take(100).ToArray();
        _cachedRemoteHistory = records;
        RenderRemoteHistoryList(records);
    }

    private void RenderRemoteHistoryList(IReadOnlyList<AccountRemoteHistoryRecordDto> records)
    {
        if (RemoteHistoryListPanel == null) return;
        RemoteHistoryListPanel.Children.Clear();
        AddAccountPagination(RemoteHistoryListPanel,
            _remotePager.Previous.Count > 0 ? () => LoadRemoteHistoryTabAsync(-1) : null,
            _remotePager.Next != null ? () => LoadRemoteHistoryTabAsync(1) : null);

        if (records.Count == 0)
        {
            RemoteHistoryListPanel.Children.Add(new TextBlock
            {
                Text = LocalizationService.GetString("Acc_RemoteHistoryEmpty"),
                FontSize = 13,
                Margin = new Thickness(8, 8, 0, 0),
                Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"]
            });
            return;
        }

        var accentBrush = Application.Current.Resources["AccentTextFillColorPrimaryBrush"] as Brush;
        var secondaryBrush = Application.Current.Resources["TextFillColorSecondaryBrush"] as Brush;

        foreach (var rec in records)
        {
            bool isHost = string.Equals(rec.Role, "host", StringComparison.OrdinalIgnoreCase);
            string localName =
                App.Engine.AccountService.ResolveAccountDeviceName(rec.LocalDeviceId, rec.LocalDeviceName);
            string peerBaseName = rec.SameAccount
                ? App.Engine.AccountService.ResolveAccountDeviceName(rec.PeerDeviceId, rec.PeerDeviceName)
                : rec.PeerDeviceName;
            string peerDisplay = !rec.SameAccount && !string.IsNullOrWhiteSpace(rec.PeerUserName)
                ? $"{rec.PeerUserName} - {peerBaseName}"
                : peerBaseName;

            string title = isHost
                ? $"{peerDisplay} → {localName}"
                : $"{localName} → {peerDisplay}";

            string roleTag = rec.SameAccount
                ? LocalizationService.GetString("Acc_RemoteRoleSameAccount")
                : LocalizationService.GetString(isHost ? "Acc_RemoteRoleHost" : "Acc_RemoteRoleController");
            string viewOnlyPart = rec.ViewOnly
                ? $" - {LocalizationService.GetString("Acc_RemoteViewOnlyTag")}"
                : string.Empty;
            string idPair = isHost
                ? $"{rec.FormattedPeerDeviceId} → {rec.FormattedLocalDeviceId}"
                : $"{rec.FormattedLocalDeviceId} → {rec.FormattedPeerDeviceId}";

            string rightText;
            Brush? rightBrush;
            if (rec.InProgress)
            {
                rightText = $"{rec.LocalStartedTimeText} - {LocalizationService.GetString("Acc_RemoteInProgress")}";
                rightBrush = accentBrush ?? secondaryBrush;
            }
            else if (!string.IsNullOrWhiteSpace(rec.EndedAt))
            {
                rightText = $"{rec.LocalStartedTimeText} - {FormatRemoteDuration(rec.DurationSec)}";
                rightBrush = secondaryBrush;
            }
            else
            {
                rightText = rec.LocalStartedTimeText;
                rightBrush = secondaryBrush;
            }

            var card = new Controls.SettingsRowCard
            {
                Title = title,
                Description = $"{roleTag}{viewOnlyPart} - {idPair}",
                ShowIcon = false,
                ActionContent = new TextBlock
                {
                    Text = rightText,
                    FontSize = 12,
                    Foreground = rightBrush,
                    VerticalAlignment = VerticalAlignment.Center
                }
            };
            RemoteHistoryListPanel.Children.Add(card);
        }
    }

    private static string FormatRemoteDuration(long totalSeconds)
    {
        if (totalSeconds < 0) totalSeconds = 0;
        long hours = totalSeconds / 3600;
        long mins = (totalSeconds % 3600) / 60;
        long secs = totalSeconds % 60;
        if (hours > 0)
        {
            return mins > 0
                ? LocalizationService.Format("Acc_WaitHoursMinsFmt", hours, mins)
                : LocalizationService.Format("Acc_WaitHoursFmt", hours);
        }

        if (mins > 0)
        {
            return secs > 0
                ? LocalizationService.Format("Acc_DurationMinsSecsFmt", mins, secs)
                : LocalizationService.Format("Acc_WaitMinsFmt", mins);
        }

        return LocalizationService.Format("Acc_WaitSecsFmt", secs);
    }

    private void SetBusy(bool busy)
    {
        _isBusy = busy;
        BtnWizardBack.IsEnabled = !busy;
        BtnHaveOtpSkip.IsEnabled = !busy && CanAttemptAuth;
        BtnChangeWizardEmail.IsEnabled = !busy;
        WizardBusyRing.IsActive = busy && IsLoaded && App.MainWindowInstance?.PresentationPaused != true;
        WizardBusyRing.Visibility = busy ? Visibility.Visible : Visibility.Collapsed;
        ApplyAuthAvailabilityUi();
        ApplyHostSecurityLockdown();
    }

    internal void ShowMailRejection(string message) => ShowStatus(InfoBarSeverity.Error, message);

    private void ShowStatus(InfoBarSeverity severity, string message)
    {
        StatusInfoBar.Severity = severity;
        StatusInfoBar.Message = message;
        StatusInfoBar.IsOpen = true;
    }
}
