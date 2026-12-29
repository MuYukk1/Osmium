using System.Diagnostics;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Osmium.App.Services;
using Osmium.Core.Models;

namespace Osmium.App.Views;

public sealed partial class AccountPage : Page
{
    private CancellationTokenSource? _oauthCts;
    private bool _authApiChecking;
    private AccountApiResult<OAuthProvidersData>? _oauthDiscovery;
    private int _oauthProbeGen;
    private OAuthBindingsData? _oauthBindings;
    private bool _oauthBindingsLoading;
    private bool _oauthBindingsFailed;
    private int _oauthBindingsGen;

    private bool ClientUpdateRequired => _oauthDiscovery?.Code == OsmiumErrorCode.VersionUnsupported;

    private bool CanAttemptAuth => !_isBusy && !ClientUpdateRequired && App.Engine.AccountService.HasAgreementConsent;

    private bool IsOAuthProviderAvailable(string provider)
        => _oauthDiscovery is { Ok: true, Data: { } providers } && provider switch
        {
            "google" => providers.Google,
            "github" => providers.GitHub,
            "apple" => providers.Apple,
            "microsoft" => providers.Microsoft,
            "qq" => providers.Qq,
            "wechat" => providers.Wechat,
            _ => false
        };

    private void BtnRetryAuthApi_Click(object sender, RoutedEventArgs e)
    {
        if (_authApiChecking || _isBusy) return;
        if (ClientUpdateRequired)
        {
            OpenUrlInSystemBrowser("https://github.com/OsmiumRemote/Osmium/releases/latest");
            return;
        }
        _ = RefreshAuthAvailabilityAsync();
    }

    private async Task RefreshAuthAvailabilityAsync()
    {
        if (_authApiChecking || App.Engine.AccountService.IsLoggedIn) return;
        int gen = ++_oauthProbeGen;
        _authApiChecking = true;
        _oauthDiscovery = null;
        ApplyAuthAvailabilityUi();

        var res = await App.Engine.AccountService.GetOAuthProvidersAsync();
        if (gen != _oauthProbeGen) return;

        _authApiChecking = false;
        _oauthDiscovery = res;
        ApplyAuthAvailabilityUi();
    }

    private void ApplyAuthAvailabilityUi()
    {
        if (BtnChooseLogin == null) return;
        bool loggedIn = App.Engine.AccountService.IsLoggedIn;
        bool showUnavailable = !loggedIn && _oauthDiscovery is { } result &&
                               (ClientUpdateRequired || !result.Ok || result.Data == null);
        AuthApiUnavailableBar.Visibility = showUnavailable ? Visibility.Visible : Visibility.Collapsed;
        AuthApiUnavailableBar.IsOpen = showUnavailable;
        if (showUnavailable)
        {
            AuthApiUnavailableBar.Severity = ClientUpdateRequired ? InfoBarSeverity.Error : InfoBarSeverity.Warning;
            AuthApiUnavailableBar.Title = LocalizationService.GetString(ClientUpdateRequired
                ? "Acc_ClientUpdateRequiredTitle"
                : "Acc_AuthServiceUnavailableTitle");
            AuthApiUnavailableBar.Message = LocalizationService.GetString(ClientUpdateRequired
                ? "Acc_ErrVersionUnsupported"
                : "Acc_AuthServiceUnavailableDesc");
        }

        BtnRetryAuthApi.Content = LocalizationService.GetString(ClientUpdateRequired
            ? "Acc_OpenReleasesBtn"
            : "Acc_RetryBtn");
        BtnRetryAuthApi.IsEnabled = !_authApiChecking && !_isBusy;

        bool canAuth = CanAttemptAuth;
        BtnChooseLogin.IsEnabled = canAuth;
        BtnChooseQrLogin.IsEnabled = canAuth;
        BtnChooseLoginKey.IsEnabled = canAuth;
        BtnChooseRegister.IsEnabled = canAuth;
        BtnChooseReset.IsEnabled = canAuth;

        var visibleButtons = new List<Button>(6);
        foreach (var (button, provider) in new[]
                 {
                     (BtnOAuthGoogle, "google"), (BtnOAuthGitHub, "github"),
                     (BtnOAuthApple, "apple"),
                     (BtnOAuthMicrosoft, "microsoft"),
                     (BtnOAuthQq, "qq"), (BtnOAuthWechat, "wechat")
                 })
        {
            bool visible = IsOAuthProviderAvailable(provider);
            button.Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
            button.IsEnabled = canAuth && visible;
            if (visible) visibleButtons.Add(button);
        }

        if (visibleButtons.Count == 0)
        {
            OAuthSectionDivider.Visibility = Visibility.Collapsed;
            OAuthSectionPanel.Visibility = Visibility.Collapsed;
        }
        else
        {
            int columns = visibleButtons.Count > 3 ? (visibleButtons.Count + 1) / 2 : visibleButtons.Count;
            OAuthButtonsGrid.ColumnDefinitions.Clear();
            OAuthButtonsGrid.RowDefinitions.Clear();
            for (int i = 0; i < columns; i++)
                OAuthButtonsGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            for (int i = 0; i < visibleButtons.Count; i++)
            {
                if (i % columns == 0)
                    OAuthButtonsGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
                Grid.SetColumn(visibleButtons[i], i % columns);
                Grid.SetRow(visibleButtons[i], i / columns);
            }

            OAuthSectionDivider.Visibility = Visibility.Visible;
            OAuthSectionPanel.Visibility = Visibility.Visible;
        }

        UpdateOtpCooldownVisuals();
    }

    private void BtnOAuthGoogle_Click(object sender, RoutedEventArgs e)
        => _ = StartOAuthLoginFlowAsync("google");

    private void BtnOAuthGitHub_Click(object sender, RoutedEventArgs e)
        => _ = StartOAuthLoginFlowAsync("github");

    private void BtnOAuthApple_Click(object sender, RoutedEventArgs e)
        => _ = StartOAuthLoginFlowAsync("apple");

    private void BtnOAuthMicrosoft_Click(object sender, RoutedEventArgs e)
        => _ = StartOAuthLoginFlowAsync("microsoft");

    private void BtnOAuthQq_Click(object sender, RoutedEventArgs e)
        => _ = StartOAuthLoginFlowAsync("qq");

    private void BtnOAuthWechat_Click(object sender, RoutedEventArgs e)
        => _ = StartOAuthLoginFlowAsync("wechat");

    private void StopOAuthLoginFlow()
    {
        var oldCts = _oauthCts;
        _oauthCts = null;
        try
        {
            oldCts?.Cancel();
            oldCts?.Dispose();
        }
        catch
        {
        }
    }

    private static string GetOAuthProviderDisplayName(string provider) => provider switch
    {
        "google" => LocalizationService.GetString("Acc_OAuthGoogleBtn"),
        "github" => LocalizationService.GetString("Acc_OAuthGitHubBtn"),
        "apple" => LocalizationService.GetString("Acc_OAuthAppleBtn"),
        "microsoft" => LocalizationService.GetString("Acc_OAuthMicrosoftBtn"),
        "qq" => LocalizationService.GetString("Acc_OAuthQqBtn"),
        "wechat" => LocalizationService.GetString("Acc_OAuthWechatBtn"),
        _ => provider
    };

    private static void OpenUrlInSystemBrowser(string url)
    {
        if (string.IsNullOrWhiteSpace(url)) return;
        try
        {
            Process.Start(new ProcessStartInfo
            {
                FileName = url,
                UseShellExecute = true
            });
        }
        catch
        {
        }
    }

    private async Task StartOAuthLoginFlowAsync(string provider)
    {
        if (!CanAttemptAuth || !IsOAuthProviderAvailable(provider) || XamlRoot == null) return;
        var acc = App.Engine.AccountService;
        SetBusy(true);
        StatusInfoBar.IsOpen = false;
        OAuthStartData? session = null;
        try
        {
            var startRes = await acc.StartOAuthLoginAsync(provider);
            if (!startRes.Ok || startRes.Data == null || string.IsNullOrWhiteSpace(startRes.Data.AuthorizeUrl))
            {
                ShowStatus(InfoBarSeverity.Error,
                    acc.FormatFriendlyError(startRes.Code, startRes.HttpStatusCode, startRes.RetryAfter));
                return;
            }

            session = startRes.Data;
        }
        finally
        {
            SetBusy(false);
        }

        OpenUrlInSystemBrowser(session.AuthorizeUrl);

        string providerName = GetOAuthProviderDisplayName(provider);
        var ring = new ProgressRing
        {
            Width = 28,
            Height = 28,
            IsActive = true,
            HorizontalAlignment = HorizontalAlignment.Center
        };
        var waitingText = new TextBlock
        {
            Text = LocalizationService.Format("Acc_OAuthWaitingDescFmt", providerName),
            FontSize = 13,
            TextWrapping = TextWrapping.Wrap,
            TextAlignment = TextAlignment.Center,
            MaxWidth = 360
        };
        var tipText = new TextBlock
        {
            Text = LocalizationService.GetString("Acc_OAuthBrowserTip"),
            FontSize = 12,
            Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"],
            TextWrapping = TextWrapping.Wrap,
            TextAlignment = TextAlignment.Center,
            MaxWidth = 360
        };
        var contentPanel = new StackPanel
        {
            Spacing = 12,
            MinWidth = 320,
            MaxWidth = 380,
            Padding = new Thickness(0, 6, 0, 4)
        };
        contentPanel.Children.Add(ring);
        contentPanel.Children.Add(waitingText);
        contentPanel.Children.Add(tipText);

        var dlg = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = LocalizationService.Format("Acc_OAuthDialogTitleFmt", providerName),
            Content = contentPanel,
            SecondaryButtonText = LocalizationService.GetString("Acc_OAuthReopenBrowserBtn"),
            CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
            DefaultButton = ContentDialogButton.Close
        };

        string authUrl = session.AuthorizeUrl;
        dlg.SecondaryButtonClick += (_, args) =>
        {
            args.Cancel = true;
            OpenUrlInSystemBrowser(authUrl);
        };

        StopOAuthLoginFlow();
        var cts = new CancellationTokenSource();
        _oauthCts = cts;
        var ct = cts.Token;

        AccountLoginSessionData? completedSession = null;
        string? pendingTwoFaToken = null;
        string? terminalError = null;
        bool finishedByPoll = false;
        var activeSession = session;

        _ = Task.Run(async () =>
        {
            int intervalMs = Math.Clamp(activeSession.PollIntervalMs, 1000, 3000);
            int netErrs = 0;
            try
            {
                while (!ct.IsCancellationRequested)
                {
                    await Task.Delay(intervalMs, ct);
                    if (ct.IsCancellationRequested) break;

                    var pollRes = await acc.PollOAuthStatusAsync(activeSession.PollUrl, activeSession.PollSecret);
                    if (ct.IsCancellationRequested) break;

                    if (pollRes.Code == OsmiumErrorCode.NetworkError)
                    {
                        netErrs++;
                        if (netErrs >= 10)
                        {
                            terminalError = acc.FormatFriendlyError(pollRes.Code, pollRes.HttpStatusCode);
                            finishedByPoll = true;
                            DispatcherQueue.TryEnqueue(() => dlg.Hide());
                            return;
                        }

                        continue;
                    }

                    netErrs = 0;

                    if (pollRes.Ok && pollRes.Data != null)
                    {
                        if (string.Equals(pollRes.Data.State, "two_fa_required", StringComparison.OrdinalIgnoreCase) &&
                            !string.IsNullOrWhiteSpace(pollRes.Data.TwoFaToken))
                        {
                            pendingTwoFaToken = pollRes.Data.TwoFaToken.Trim();
                            finishedByPoll = true;
                            DispatcherQueue.TryEnqueue(() => dlg.Hide());
                            return;
                        }

                        if (string.Equals(pollRes.Data.State, "completed", StringComparison.OrdinalIgnoreCase) &&
                            pollRes.Data.Session != null)
                        {
                            completedSession = pollRes.Data.Session;
                            finishedByPoll = true;
                            DispatcherQueue.TryEnqueue(() => dlg.Hide());
                            return;
                        }

                        continue;
                    }

                    if (pollRes.RequiresTwoFa && pollRes.TwoFaChallenge != null &&
                        !string.IsNullOrWhiteSpace(pollRes.TwoFaChallenge.TwoFaToken))
                    {
                        pendingTwoFaToken = pollRes.TwoFaChallenge.TwoFaToken.Trim();
                        finishedByPoll = true;
                        DispatcherQueue.TryEnqueue(() => dlg.Hide());
                        return;
                    }

                    terminalError = acc.FormatFriendlyError(pollRes.Code, pollRes.HttpStatusCode, pollRes.RetryAfter);
                    finishedByPoll = true;
                    DispatcherQueue.TryEnqueue(() => dlg.Hide());
                    return;
                }
            }
            catch (OperationCanceledException)
            {
            }
        }, ct);

        try
        {
            await dlg.ShowAsync();
        }
        finally
        {
            StopOAuthLoginFlow();
        }

        if (!string.IsNullOrEmpty(pendingTwoFaToken))
        {
            await ShowTwoFaVerifyDialogAsync(string.Empty, pendingTwoFaToken);
        }
        else if (completedSession != null)
        {
            acc.ApplyLoginSession(completedSession.Email, completedSession);
            _wizardStep = -1;
            if (!acc.IsProfileComplete)
            {
                ShowStatus(
                    InfoBarSeverity.Warning,
                    LocalizationService.GetString(acc.HasEmail
                        ? "Acc_OAuthNeedPwdToast"
                        : "Acc_OAuthNeedEmailPwdToast"));
            }
            else
            {
                ShowStatus(InfoBarSeverity.Success, LocalizationService.GetString("Acc_MsgLoginSuccess"));
            }

            RefreshViewState();
            _ = RefreshAllAccountDataAsync();
            _ = App.Engine.SyncSignalingStatusAsync();
        }
        else if (!string.IsNullOrEmpty(terminalError))
        {
            ShowStatus(InfoBarSeverity.Error, terminalError);
        }
        else if (!finishedByPoll)
        {
            _ = acc.CancelOAuthLoginAsync(activeSession.State, activeSession.PollSecret);
            ShowStatus(InfoBarSeverity.Informational, LocalizationService.GetString("Acc_OAuthCancelled"));
        }
    }

    private void BtnRetryOAuthBindings_Click(object sender, RoutedEventArgs e)
    {
        if (_oauthBindingsLoading || _isBusy) return;
        _ = RefreshOAuthBindingsAsync();
    }

    private async Task RefreshOAuthBindingsAsync()
    {
        var acc = App.Engine.AccountService;
        if (!acc.IsLoggedIn)
        {
            _oauthBindings = null;
            _oauthBindingsLoading = false;
            _oauthBindingsFailed = false;
            ApplyOAuthBindingsUi();
            return;
        }

        int gen = ++_oauthBindingsGen;
        _oauthBindingsLoading = true;
        _oauthBindingsFailed = false;
        ApplyOAuthBindingsUi();
        try
        {
            var res = await acc.GetOAuthBindingsAsync();
            if (gen != _oauthBindingsGen || !acc.IsLoggedIn) return;
            if (res.Ok && res.Data != null)
            {
                _oauthBindings = res.Data;
                _oauthBindingsFailed = false;
            }
            else if (_oauthBindings == null)
            {
                _oauthBindingsFailed = true;
            }
        }
        finally
        {
            if (gen == _oauthBindingsGen)
            {
                _oauthBindingsLoading = false;
            }
        }

        ApplyOAuthBindingsUi();
    }

    private void ApplyOAuthBindingsUi()
    {
        if (ThirdPartyBindingsCard == null) return;
        var acc = App.Engine.AccountService;
        if (!acc.IsLoggedIn)
        {
            ThirdPartyBindingsCard.Visibility = Visibility.Collapsed;
            return;
        }

        ThirdPartyBindingsHeaderText.Text = LocalizationService.GetString("Acc_OAuthBindingsHeader");
        BtnRetryOAuthBindings.Content = LocalizationService.GetString("Acc_RetryBtn");

        if (_oauthBindings == null)
        {
            if (!_oauthBindingsLoading && !_oauthBindingsFailed)
            {
                ThirdPartyBindingsCard.Visibility = Visibility.Collapsed;
                return;
            }

            ThirdPartyBindingsCard.Visibility = Visibility.Visible;
            RowOAuthBindingsStatus.Visibility = Visibility.Visible;
            OAuthBindingsStatusText.Text = LocalizationService.GetString(
                _oauthBindingsFailed ? "Acc_OAuthBindingsLoadFailed" : "Acc_OAuthBindingsLoading");
            BtnRetryOAuthBindings.Visibility = _oauthBindingsFailed ? Visibility.Visible : Visibility.Collapsed;
            BtnRetryOAuthBindings.IsEnabled = !_oauthBindingsLoading && !_isBusy;
            RowBindGoogle.Visibility = Visibility.Collapsed;
            DividerBindGitHub.Visibility = Visibility.Collapsed;
            RowBindGitHub.Visibility = Visibility.Collapsed;
            DividerBindApple.Visibility = Visibility.Collapsed;
            RowBindApple.Visibility = Visibility.Collapsed;
            DividerBindMicrosoft.Visibility = Visibility.Collapsed;
            RowBindMicrosoft.Visibility = Visibility.Collapsed;
            DividerBindQq.Visibility = Visibility.Collapsed;
            RowBindQq.Visibility = Visibility.Collapsed;
            DividerBindWechat.Visibility = Visibility.Collapsed;
            RowBindWechat.Visibility = Visibility.Collapsed;
            return;
        }

        RowOAuthBindingsStatus.Visibility = Visibility.Collapsed;
        BtnRetryOAuthBindings.Visibility = Visibility.Collapsed;

        var avail = _oauthBindings.Available;
        var bound = _oauthBindings.Bound;
        bool hostControlled = App.Engine.Coordinator.IsHostStreaming;
        bool canModify = !hostControlled && !acc.IsLocked && acc.IsProfileComplete && !_isBusy;

        string boundText = LocalizationService.GetString("Acc_OAuthBoundStatus");
        string unboundText = LocalizationService.GetString("Acc_OAuthUnboundStatus");
        string bindBtnText = LocalizationService.GetString("Acc_OAuthBindBtn");
        string unbindBtnText = LocalizationService.GetString("Acc_OAuthUnbindBtn");

        bool anyVisible = false;
        void UpdateRow(Grid row, Border? divider, TextBlock title, TextBlock status, Button button,
            string resource, bool available, bool linked)
        {
            bool visible = available || linked;
            row.Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
            if (divider is not null)
                divider.Visibility = visible && anyVisible ? Visibility.Visible : Visibility.Collapsed;
            title.Text = LocalizationService.GetString(resource);
            status.Text = linked ? boundText : unboundText;
            button.Content = linked ? unbindBtnText : bindBtnText;
            button.IsEnabled = canModify && visible;
            anyVisible |= visible;
        }

        UpdateRow(RowBindGoogle, null, BindGoogleTitleText, BindGoogleStatusText, BtnBindGoogle,
            "Acc_OAuthGoogleBtn", avail.Google, bound.Google);
        UpdateRow(RowBindGitHub, DividerBindGitHub, BindGitHubTitleText, BindGitHubStatusText, BtnBindGitHub,
            "Acc_OAuthGitHubBtn", avail.GitHub, bound.GitHub);
        UpdateRow(RowBindApple, DividerBindApple, BindAppleTitleText, BindAppleStatusText, BtnBindApple,
            "Acc_OAuthAppleBtn", avail.Apple, bound.Apple);
        UpdateRow(RowBindMicrosoft, DividerBindMicrosoft, BindMicrosoftTitleText, BindMicrosoftStatusText, BtnBindMicrosoft,
            "Acc_OAuthMicrosoftBtn", avail.Microsoft, bound.Microsoft);
        UpdateRow(RowBindQq, DividerBindQq, BindQqTitleText, BindQqStatusText, BtnBindQq,
            "Acc_OAuthQqBtn", avail.Qq, bound.Qq);
        UpdateRow(RowBindWechat, DividerBindWechat, BindWechatTitleText, BindWechatStatusText, BtnBindWechat,
            "Acc_OAuthWechatBtn", avail.Wechat, bound.Wechat);
        ThirdPartyBindingsCard.Visibility = anyVisible ? Visibility.Visible : Visibility.Collapsed;
    }

    private void BtnBindGoogle_Click(object sender, RoutedEventArgs e)
        => _ = HandleOAuthBindingActionAsync("google");

    private void BtnBindGitHub_Click(object sender, RoutedEventArgs e)
        => _ = HandleOAuthBindingActionAsync("github");

    private void BtnBindApple_Click(object sender, RoutedEventArgs e)
        => _ = HandleOAuthBindingActionAsync("apple");

    private void BtnBindMicrosoft_Click(object sender, RoutedEventArgs e)
        => _ = HandleOAuthBindingActionAsync("microsoft");

    private void BtnBindQq_Click(object sender, RoutedEventArgs e)
        => _ = HandleOAuthBindingActionAsync("qq");

    private void BtnBindWechat_Click(object sender, RoutedEventArgs e)
        => _ = HandleOAuthBindingActionAsync("wechat");

    private bool IsOAuthProviderBound(string provider) => _oauthBindings != null && provider switch
    {
        "google" => _oauthBindings.Bound.Google,
        "github" => _oauthBindings.Bound.GitHub,
        "apple" => _oauthBindings.Bound.Apple,
        "microsoft" => _oauthBindings.Bound.Microsoft,
        "qq" => _oauthBindings.Bound.Qq,
        "wechat" => _oauthBindings.Bound.Wechat,
        _ => false
    };

    private async Task HandleOAuthBindingActionAsync(string provider)
    {
        if (_isBusy || App.Engine.Coordinator.IsHostStreaming || XamlRoot == null) return;
        var acc = App.Engine.AccountService;
        if (!acc.IsLoggedIn || acc.IsLocked || !acc.IsProfileComplete) return;

        if (IsOAuthProviderBound(provider))
        {
            await UnbindOAuthProviderFlowAsync(provider);
        }
        else
        {
            await StartOAuthBindFlowAsync(provider);
        }
    }

    private async Task UnbindOAuthProviderFlowAsync(string provider)
    {
        if (XamlRoot == null) return;
        string providerName = GetOAuthProviderDisplayName(provider);
        var dlg = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = LocalizationService.GetString("Acc_OAuthUnbindConfirmTitle"),
            Content = new TextBlock
            {
                Text = LocalizationService.Format("Acc_OAuthUnbindConfirmBodyFmt", providerName),
                FontSize = 13,
                TextWrapping = TextWrapping.Wrap,
                MaxWidth = 360
            },
            PrimaryButtonText = LocalizationService.GetString("Acc_OAuthUnbindBtn"),
            CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
            DefaultButton = ContentDialogButton.Close
        };

        if (await dlg.ShowAsync() != ContentDialogResult.Primary) return;

        var acc = App.Engine.AccountService;
        SetBusy(true);
        try
        {
            var res = await acc.UnbindOAuthProviderAsync(provider);
            if (res.Ok)
            {
                ShowStatus(InfoBarSeverity.Success, LocalizationService.Format("Acc_MsgOAuthUnboundFmt", providerName));
                await RefreshOAuthBindingsAsync();
            }
            else
            {
                ShowStatus(InfoBarSeverity.Error,
                    acc.FormatFriendlyError(res.Code, res.HttpStatusCode, res.RetryAfter));
            }
        }
        finally
        {
            SetBusy(false);
        }
    }

    private async Task StartOAuthBindFlowAsync(string provider)
    {
        if (XamlRoot == null) return;
        var acc = App.Engine.AccountService;
        SetBusy(true);
        StatusInfoBar.IsOpen = false;
        OAuthStartData? session = null;
        try
        {
            var startRes = await acc.StartOAuthBindAsync(provider);
            if (!startRes.Ok || startRes.Data == null || string.IsNullOrWhiteSpace(startRes.Data.AuthorizeUrl))
            {
                ShowStatus(InfoBarSeverity.Error,
                    acc.FormatFriendlyError(startRes.Code, startRes.HttpStatusCode, startRes.RetryAfter));
                return;
            }

            session = startRes.Data;
        }
        finally
        {
            SetBusy(false);
        }

        OpenUrlInSystemBrowser(session.AuthorizeUrl);

        string providerName = GetOAuthProviderDisplayName(provider);
        var ring = new ProgressRing
        {
            Width = 28,
            Height = 28,
            IsActive = true,
            HorizontalAlignment = HorizontalAlignment.Center
        };
        var waitingText = new TextBlock
        {
            Text = LocalizationService.Format("Acc_OAuthBindWaitingDescFmt", providerName),
            FontSize = 13,
            TextWrapping = TextWrapping.Wrap,
            TextAlignment = TextAlignment.Center,
            MaxWidth = 360
        };
        var tipText = new TextBlock
        {
            Text = LocalizationService.GetString("Acc_OAuthBindBrowserTip"),
            FontSize = 12,
            Foreground = (Brush)Application.Current.Resources["TextFillColorSecondaryBrush"],
            TextWrapping = TextWrapping.Wrap,
            TextAlignment = TextAlignment.Center,
            MaxWidth = 360
        };
        var contentPanel = new StackPanel
        {
            Spacing = 12,
            MinWidth = 320,
            MaxWidth = 380,
            Padding = new Thickness(0, 6, 0, 4)
        };
        contentPanel.Children.Add(ring);
        contentPanel.Children.Add(waitingText);
        contentPanel.Children.Add(tipText);

        var dlg = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = LocalizationService.Format("Acc_OAuthBindDialogTitleFmt", providerName),
            Content = contentPanel,
            SecondaryButtonText = LocalizationService.GetString("Acc_OAuthReopenBrowserBtn"),
            CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
            DefaultButton = ContentDialogButton.Close
        };

        string authUrl = session.AuthorizeUrl;
        dlg.SecondaryButtonClick += (dialog, args) =>
        {
            args.Cancel = true;
            OpenUrlInSystemBrowser(authUrl);
        };

        StopOAuthLoginFlow();
        var cts = new CancellationTokenSource();
        _oauthCts = cts;
        var ct = cts.Token;

        bool bindSucceeded = false;
        string? terminalError = null;
        bool finishedByPoll = false;
        var activeSession = session;

        _ = Task.Run(async () =>
        {
            int intervalMs = Math.Clamp(activeSession.PollIntervalMs, 1000, 3000);
            int netErrs = 0;
            try
            {
                while (!ct.IsCancellationRequested)
                {
                    await Task.Delay(intervalMs, ct);
                    if (ct.IsCancellationRequested) break;

                    var pollRes = await acc.PollOAuthStatusAsync(activeSession.PollUrl, activeSession.PollSecret);
                    if (ct.IsCancellationRequested) break;

                    if (pollRes.Code == OsmiumErrorCode.NetworkError)
                    {
                        netErrs++;
                        if (netErrs >= 10)
                        {
                            terminalError = acc.FormatFriendlyError(pollRes.Code, pollRes.HttpStatusCode);
                            finishedByPoll = true;
                            DispatcherQueue.TryEnqueue(() => dlg.Hide());
                            return;
                        }

                        continue;
                    }

                    netErrs = 0;

                    if (pollRes.Ok && pollRes.Data != null)
                    {
                        if (string.Equals(pollRes.Data.State, "completed", StringComparison.OrdinalIgnoreCase) &&
                            pollRes.Data.Bound)
                        {
                            bindSucceeded = true;
                            finishedByPoll = true;
                            DispatcherQueue.TryEnqueue(() => dlg.Hide());
                            return;
                        }

                        continue;
                    }

                    terminalError = acc.FormatFriendlyError(pollRes.Code, pollRes.HttpStatusCode, pollRes.RetryAfter);
                    finishedByPoll = true;
                    DispatcherQueue.TryEnqueue(() => dlg.Hide());
                    return;
                }
            }
            catch (OperationCanceledException)
            {
            }
        }, ct);

        try
        {
            await dlg.ShowAsync();
        }
        finally
        {
            StopOAuthLoginFlow();
        }

        if (bindSucceeded)
        {
            ShowStatus(InfoBarSeverity.Success, LocalizationService.Format("Acc_MsgOAuthBoundFmt", providerName));
            await RefreshOAuthBindingsAsync();
        }
        else if (!string.IsNullOrEmpty(terminalError))
        {
            ShowStatus(InfoBarSeverity.Error, terminalError);
            await RefreshOAuthBindingsAsync();
        }
        else if (!finishedByPoll)
        {
            _ = acc.CancelOAuthLoginAsync(activeSession.State, activeSession.PollSecret);
            ShowStatus(InfoBarSeverity.Informational, LocalizationService.GetString("Acc_OAuthBindCancelled"));
        }
    }
}
