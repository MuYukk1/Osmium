using Microsoft.UI.Xaml;
using Microsoft.Web.WebView2.Core;
using Osmium.App.Helpers;
using Osmium.App.Services;
using Osmium.Core.Services;

namespace Osmium.App.Views;

public sealed partial class AgreementWindow : Window
{
    private static AgreementWindow? _active;
    private readonly Uri _document;
    private bool _closed;
    private bool _configured;

    private AgreementWindow(Uri document, string title)
    {
        _document = document;
        CrashReports.TrackView(typeof(AgreementWindow), CrashUiAction.Creating);
        InitializeComponent();
        Title = WindowHeaderText.Text = title;
        Retry.Content = LocalizationService.GetString("Acc_AgreementsRetry");
        ImmersiveWindowHelper.SetCustomTitleBar(this, AppTitleBar);
        if (!ExtendsContentIntoTitleBar)
        {
            AppTitleBar.Visibility = Visibility.Collapsed;
            TitleBarRow.Height = new GridLength(0);
        }
        ImmersiveWindowHelper.ApplyImmersiveFrame(this, false);
        Activated += (_, _) => ImmersiveWindowHelper.SyncContentBridges(this);
        SizeChanged += (_, _) => ImmersiveWindowHelper.SyncContentBridges(this);
        WindowManagerHelper.ResizeWithDpi(AppWindow, this, 860, 720);
        WindowManagerHelper.CenterWindowOnScreen(AppWindow, 860, 720);
        Closed += (_, _) =>
        {
            _closed = true;
            if (_active == this) _active = null;
            Reader.Close();
        };
    }

    public static void Show(Uri document, string title)
    {
        if (document.Scheme != Uri.UriSchemeHttps || document.UserInfo.Length != 0) return;
        if (_active is { } current && current._document == document)
        {
            current.Activate();
            return;
        }
        _active?.Close();
        var window = new AgreementWindow(document, title);
        _active = window;
        window.Activate();
        _ = window.LoadAsync();
    }

    private async Task LoadAsync()
    {
        Retry.Visibility = Visibility.Collapsed;
        Loading.IsActive = true;
        Reader.Visibility = Visibility.Visible;
        try
        {
            await Reader.EnsureCoreWebView2Async();
            if (_closed) return;
            var view = Reader.CoreWebView2;
            if (!_configured)
            {
                view.Settings.IsScriptEnabled = false;
                view.Settings.IsWebMessageEnabled = false;
                view.Settings.AreDefaultContextMenusEnabled = false;
                view.Settings.AreDevToolsEnabled = false;
                view.Settings.IsStatusBarEnabled = false;
                view.PermissionRequested += (_, args) => args.State = CoreWebView2PermissionState.Deny;
                view.NewWindowRequested += (_, args) => args.Handled = true;
                view.DownloadStarting += (_, args) => args.Cancel = true;
                view.FrameNavigationStarting += (_, args) => args.Cancel = true;
                view.NavigationStarting += (_, args) =>
                {
                    args.Cancel = _closed || !Uri.TryCreate(args.Uri, UriKind.Absolute, out var uri) ||
                        uri.UserInfo.Length != 0 || uri != _document;
                };
                view.NavigationCompleted += (_, args) =>
                {
                    if (_closed || args.WebErrorStatus == CoreWebView2WebErrorStatus.OperationCanceled) return;
                    Loading.IsActive = false;
                    if (!args.IsSuccess && args.HttpStatusCode != 409) ShowRetry();
                };
                _configured = true;
            }
            view.Navigate(_document.AbsoluteUri);
        }
        catch
        {
            if (!_closed) ShowRetry();
        }
    }

    private void ShowRetry()
    {
        Loading.IsActive = false;
        Reader.Visibility = Visibility.Collapsed;
        Retry.Visibility = Visibility.Visible;
    }

    private void Retry_Click(object sender, RoutedEventArgs e) => _ = LoadAsync();
}
