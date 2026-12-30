using Microsoft.UI.Dispatching;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Osmium.App.Helpers;
using Osmium.App.Services;
using Osmium.Core.Models;

namespace Osmium.App.Views;

public sealed partial class RemoteSessionWindow
{
    private string _connectionDevice = string.Empty;
    private TextBlock? _connectionHeading;
    private TextBlock? _connectionStage;
    private string _connectionStageLabel = string.Empty;
    private DispatcherQueueTimer? _connectionCountdown;
    private long? _connectionDeadlineMs;
    private long? _countdownVisibleAtMs;
    private ProgressRing? _connectionProgress;
    private Button? _connectionCloseButton;
    private bool _connectionFailed;
    private bool _sessionUiStarted;

    internal bool HasAttachedSession => _launchArgs != null;
    internal bool IsClosed => _isClosed;

    internal RemoteSessionWindow(string targetName, string? heading, string? initialStage) : this()
    {
        _connectionDevice = string.IsNullOrWhiteSpace(targetName)
            ? LocalizationService.GetString("Session_DefaultHostTitle")
            : targetName;
        Title = LocalizationService.Format("Session_ConnectingTitleFmt", _connectionDevice);

        _connectionHeading = new TextBlock
        {
            Text = heading ?? LocalizationService.GetString("Assist_ConnectingTitle"),
            FontSize = 20,
            FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
            TextWrapping = TextWrapping.Wrap
        };
        var deviceText = new TextBlock
        {
            Text = LocalizationService.Format("Assist_TargetLabel", _connectionDevice),
            Opacity = 0.72,
            TextWrapping = TextWrapping.Wrap
        };
        _connectionProgress = new ProgressRing
        {
            IsActive = true,
            Width = 22,
            Height = 22,
            VerticalAlignment = VerticalAlignment.Top
        };
        _connectionStage = new TextBlock
        {
            Text = initialStage ?? LocalizationService.GetString("Assist_Connecting"),
            TextWrapping = TextWrapping.Wrap
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetLiveSetting(
            _connectionStage, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);
        var statusRow = new Grid { ColumnSpacing = 12 };
        statusRow.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        statusRow.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        Grid.SetColumn(_connectionStage, 1);
        statusRow.Children.Add(_connectionProgress);
        statusRow.Children.Add(_connectionStage);

        var body = new StackPanel { Spacing = 12 };
        body.Children.Add(_connectionHeading);
        body.Children.Add(deviceText);
        body.Children.Add(statusRow);

        _connectionCloseButton = new Button
        {
            Content = LocalizationService.GetString("Assist_CancelBtn"),
            HorizontalAlignment = HorizontalAlignment.Right,
            MinWidth = 92
        };
        _connectionCloseButton.Click += (_, _) => Close();
        Grid.SetRow(_connectionCloseButton, 1);

        var layout = new Grid { Margin = new Thickness(24), RowSpacing = 16 };
        layout.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        layout.Children.Add(new ScrollViewer
        {
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            Content = body
        });
        layout.Children.Add(_connectionCloseButton);

        var root = new Grid
        {
            RequestedTheme = App.Engine.SettingsService.Settings.UiTheme switch
            {
                AppThemePreference.Light => ElementTheme.Light,
                AppThemePreference.Dark => ElementTheme.Dark,
                _ => ElementTheme.Default
            }
        };
        root.Children.Add(layout);
        try
        {
            SystemBackdrop = new MicaBackdrop();
        }
        catch
        {
            root.Background = (Brush)Application.Current.Resources["ApplicationPageBackgroundThemeBrush"];
        }
        Content = root;

        SetSessionWindowIcon(AppWindow);
        WindowManagerHelper.ResizeWithDpi(AppWindow, this, 480, 300);
        WindowManagerHelper.CenterWindowOnScreen(AppWindow, 480, 300);
    }

    internal void ReportConnectionStage(string stage, long? deadlineMs)
    {
        long reportedAt = Environment.TickCount64;
        void Apply()
        {
            if (_isClosed || _connectionFailed || _connectionStage == null) return;
            _connectionStageLabel = stage;
            _connectionDeadlineMs = deadlineMs;
            if (deadlineMs != null) _countdownVisibleAtMs ??= reportedAt + 5000;
            UpdateConnectionCountdown();
        }

        if (DispatcherQueue.HasThreadAccess) Apply();
        else DispatcherQueue.TryEnqueue(Apply);
    }

    private void UpdateConnectionCountdown()
    {
        if (_connectionStage is not { } text) return;
        long now = Environment.TickCount64;
        long remaining = (_connectionDeadlineMs ?? now) - now;
        bool visible = remaining > 0 && now >= _countdownVisibleAtMs;
        string status = visible
            ? _connectionStageLabel + "\n" + LocalizationService.Format("Conn_StageCountdownFmt", (remaining + 999) / 1000)
            : _connectionStageLabel;
        bool recovering = !_connectionFailed && Continuation?.Recovery.Active == true;
        if (recovering)
            status += "\n" + LocalizationService.Format("Conn_RecoveryElapsed", Continuation!.Recovery.ElapsedSeconds);
        if (text.Text != status) text.Text = status;

        if (remaining <= 0 && !recovering)
        {
            _connectionCountdown?.Stop();
            return;
        }

        if (_connectionCountdown == null)
        {
            _connectionCountdown = DispatcherQueue.CreateTimer();
            _connectionCountdown.Interval = TimeSpan.FromMilliseconds(250);
            _connectionCountdown.Tick += (_, _) => UpdateConnectionCountdown();
        }
        if (!_connectionCountdown.IsRunning) _connectionCountdown.Start();
    }

    internal void ShowConnectionFailure(string message)
    {
        if (_isClosed || _connectionStage == null || _connectionHeading == null ||
            _connectionProgress == null || _connectionCloseButton == null) return;

        _connectionFailed = true;
        _connectionStageLabel = message;
        _connectionDeadlineMs = null;
        UpdateConnectionCountdown();
        _connectionHeading.Text = LocalizationService.GetString("Assist_ErrorTitle");
        Title = $"{_connectionDevice} · {_connectionHeading.Text}";
        _connectionStage.IsTextSelectionEnabled = true;
        _connectionProgress.IsActive = false;
        _connectionProgress.Visibility = Visibility.Collapsed;
        _connectionCloseButton.Content = LocalizationService.GetString("Assist_OkBtn");
    }

    private void ClearConnectionProgress()
    {
        _connectionDeadlineMs = null;
        _countdownVisibleAtMs = null;
        _connectionCountdown?.Stop();
        _connectionCountdown = null;
        if (_connectionProgress != null) _connectionProgress.IsActive = false;
        _connectionProgress = null;
        _connectionHeading = null;
        _connectionStage = null;
        _connectionCloseButton = null;
    }

    private static void SetSessionWindowIcon(AppWindow appWindow)
    {
        string icon = Path.Combine(AppContext.BaseDirectory, "Assets", "osmium.ico");
        if (File.Exists(icon)) appWindow.SetIcon(icon);
    }
}
