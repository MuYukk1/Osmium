using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Microsoft.Web.WebView2.Core;
using Osmium.App.Helpers;
using Osmium.App.Services;
using Osmium.Core.Models;
using Osmium.Core.Services;

namespace Osmium.App.Views;

public sealed partial class FeedbackPortalWindow : Window
{
    private const string EntryUrl = "https://feedback.osmium.org.cn/client";
    private const string ScriptGuard = "if(window===top && location.href==='" + EntryUrl + "')";
    private static FeedbackPortalWindow? _active;
    private readonly AccountService _account;
    private readonly long _generation;
    private FeedbackUpload? _upload;
    private bool _closed;
    private bool _popupConfigured;
    private bool _popupPending;

    private FeedbackPortalWindow(AccountService account, long generation, FeedbackUpload upload)
    {
        _account = account;
        _generation = generation;
        _upload = upload;
        CrashReports.TrackView(typeof(FeedbackPortalWindow), CrashUiAction.Creating);
        InitializeComponent();
        Title = WindowHeaderText.Text = LocalizationService.GetString(
            upload.Target == FeedbackTarget.Suggest ? "Feedback_Suggest" : "Feedback_Title");
        ClosePopupButton.Content = LocalizationService.GetString("Dialog_Close");
        OpenError.Text = LocalizationService.GetString("Feedback_OpenFailed");
        RootGrid.RequestedTheme = App.Engine.SettingsService.Settings.UiTheme switch
        {
            AppThemePreference.Dark => ElementTheme.Dark,
            AppThemePreference.Light => ElementTheme.Light,
            _ => ElementTheme.Default
        };
        ImmersiveWindowHelper.SetCustomTitleBar(this, AppTitleBar);
        if (!ExtendsContentIntoTitleBar)
        {
            AppTitleBar.Visibility = Visibility.Collapsed;
            TitleBarRow.Height = new GridLength(0);
        }
        try { SystemBackdrop = new MicaBackdrop(); } catch { }
        ApplyFrame();
        RootGrid.ActualThemeChanged += (_, _) => ApplyFrame();
        Activated += (_, _) => ImmersiveWindowHelper.SyncContentBridges(this);
        SizeChanged += (_, _) => ImmersiveWindowHelper.SyncContentBridges(this);
        WindowManagerHelper.ResizeWithDpi(AppWindow, this, 1120, 780);
        WindowManagerHelper.CenterWindowOnScreen(AppWindow, 1120, 780);
        Closed += (_, _) =>
        {
            _closed = true;
            _upload = null;
            _account.SessionChanged -= CheckOwner;
            if (_active == this) _active = null;
            PortalWebView.Close();
            PopupWebView.Close();
        };
    }

    private void ApplyFrame() =>
        ImmersiveWindowHelper.ApplyImmersiveFrame(this, RootGrid.ActualTheme == ElementTheme.Dark);

    public static void Show(AccountService account, long generation, FeedbackUpload upload)
    {
        if (account.LoginGeneration != generation) return;
        _active?.Close();
        var window = new FeedbackPortalWindow(account, generation, upload);
        _active = window;
        account.SessionChanged += window.CheckOwner;
        window.Activate();
        window.CheckOwner();
        _ = window.InitializeAsync();
    }

    private bool IsCurrent => !_closed && _account.LoginGeneration == _generation && !_account.IsLocked;

    private void CheckOwner()
    {
        DispatcherQueue.TryEnqueue(() =>
        {
            if (!_closed && !IsCurrent) Close();
        });
    }

    private static bool Allowed(string address, bool popup, bool frame = false)
    {
        if (address == "about:blank") return popup || frame;
        if (!Uri.TryCreate(address, UriKind.Absolute, out var uri) ||
            uri.Scheme != Uri.UriSchemeHttps || uri.UserInfo.Length != 0 || uri.Port != 443) return false;
        string host = uri.IdnHost;
        if (host is "feedback.osmium.org.cn" or "web.osmium.org.cn") return true;
        if (frame && (host is "geetest.com" or "geevisit.com" or "gsensebot.com" ||
            host.EndsWith(".geetest.com", StringComparison.Ordinal) || host.EndsWith(".geevisit.com", StringComparison.Ordinal) ||
            host.EndsWith(".gsensebot.com", StringComparison.Ordinal))) return true;
        return popup && host is "api.osmium.org.cn" or "accounts.google.com" or "github.com" or
            "login.microsoftonline.com" or "login.live.com" or "appleid.apple.com" or "account.apple.com" or
            "graph.qq.com" or "open.weixin.qq.com" or "xui.ptlogin2.qq.com";
    }

    private void Configure(CoreWebView2 view, bool popup)
    {
        view.Settings.AreDefaultContextMenusEnabled = false;
        view.Settings.IsStatusBarEnabled = false;
        view.Settings.AreDevToolsEnabled = false;
        view.Settings.AreBrowserAcceleratorKeysEnabled = false;
        view.Settings.IsWebMessageEnabled = !popup;
        view.PermissionRequested += (_, args) => args.State = CoreWebView2PermissionState.Deny;
        view.NavigationStarting += (_, args) => args.Cancel = !IsCurrent || !Allowed(args.Uri, popup);
        view.FrameNavigationStarting += (_, args) => args.Cancel = !IsCurrent || !Allowed(args.Uri, popup, true);
        view.NewWindowRequested += (sender, args) =>
        {
            args.Handled = true;
            if (!popup && args.IsUserInitiated && Allowed(args.Uri, true) && args.Uri != "about:blank")
                _ = ShowPopupAsync(args.Uri);
        };
    }

    private async Task InitializeAsync()
    {
        try
        {
            await PortalWebView.EnsureCoreWebView2Async();
            if (!IsCurrent) return;
            var core = PortalWebView.CoreWebView2;
            Configure(core, false);
            core.NavigationCompleted += PageReady;
            core.WebMessageReceived += HandleAuth;
            core.Navigate(EntryUrl);
        }
        catch { Failed(); }
    }

    private void Failed()
    {
        if (_closed) return;
        LoadingRing.IsActive = false;
        PortalWebView.Visibility = Visibility.Collapsed;
        OpenError.Visibility = Visibility.Visible;
    }

    private async void PageReady(CoreWebView2 sender, CoreWebView2NavigationCompletedEventArgs args)
    {
        if (!IsCurrent || _upload is not { } upload || sender.Source != EntryUrl) return;
        _upload = null;
        if (!args.IsSuccess)
        {
            Failed();
            return;
        }
        LoadingRing.IsActive = false;
        try
        {
            string target = upload.Target switch
            {
                FeedbackTarget.Mine => "mine",
                FeedbackTarget.Suggest => "suggest",
                _ => "report"
            };
            if (upload.Ticket is null)
            {
                await sender.ExecuteScriptAsync(ScriptGuard + $" window.osmiumFeedbackManual('{target}');");
                return;
            }
            const int chunkSize = 96 * 1024;
            for (int i = 0; i < upload.Content.Length; i += chunkSize)
            {
                if (!IsCurrent || sender.Source != EntryUrl) return;
                var chunk = upload.Content.Slice(i, Math.Min(chunkSize, upload.Content.Length - i));
                string text = Convert.ToBase64String(chunk.Span);
                await sender.ExecuteScriptAsync(ScriptGuard + $" window.osmiumFeedbackChunk('{text}');");
            }
            if (IsCurrent && sender.Source == EntryUrl)
                await sender.ExecuteScriptAsync(ScriptGuard + $" void window.osmiumFeedbackLogin('{upload.Ticket}','{target}');");
        }
        catch { Failed(); }
    }

    private async void HandleAuth(CoreWebView2 sender, CoreWebView2WebMessageReceivedEventArgs args)
    {
        if (!IsCurrent || args.Source != "https://web.osmium.org.cn/?feedback=login" || sender.Source != args.Source) return;
        string message;
        try { message = args.TryGetWebMessageAsString(); } catch { return; }
        if (message == "close")
        {
            await HidePopupAsync(false);
            return;
        }
        if (message.Length <= 2048 && Allowed(message, true) && Uri.TryCreate(message, UriKind.Absolute, out var uri) &&
            uri.IdnHost == "api.osmium.org.cn" &&
            (uri.AbsolutePath == "/api/auth/oauth/launch" || uri.AbsolutePath.StartsWith("/captcha/", StringComparison.Ordinal)))
            await ShowPopupAsync(uri.AbsoluteUri);
    }

    private async Task ShowPopupAsync(string url)
    {
        if (_popupPending || !IsCurrent) return;
        _popupPending = true;
        PopupOverlay.Visibility = Visibility.Visible;
        try
        {
            await PopupWebView.EnsureCoreWebView2Async();
            if (!_popupPending || !IsCurrent) return;
            var core = PopupWebView.CoreWebView2;
            if (!_popupConfigured)
            {
                Configure(core, true);
                _popupConfigured = true;
            }
            core.Navigate(url);
        }
        catch { await HidePopupAsync(true); }
    }

    private async Task HidePopupAsync(bool dismissed)
    {
        if (_closed || !_popupPending) return;
        _popupPending = false;
        PopupOverlay.Visibility = Visibility.Collapsed;
        try
        {
            PopupWebView.CoreWebView2?.Navigate("about:blank");
            if (dismissed)
                await PortalWebView.CoreWebView2.ExecuteScriptAsync("window.dispatchEvent(new Event('osmium-feedback-auth-closed'));");
        }
        catch { }
    }

    private void OnClosePopupClick(object sender, RoutedEventArgs args) => _ = HidePopupAsync(true);
}
