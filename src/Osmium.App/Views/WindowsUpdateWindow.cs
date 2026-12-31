using Microsoft.UI.Dispatching;
using Microsoft.UI.Text;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Osmium.App.Controls;
using Osmium.App.Helpers;
using Osmium.App.Services;
using Osmium.Core.Network;
using Osmium.Update;

namespace Osmium.App.Views;

internal enum UpdateDecision { HandedOff, Skip, Cancel }

internal sealed class WindowsUpdateWindow : Window
{
    private readonly TextBlock _stage = new() { FontSize = 21, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap };
    private readonly ProgressBar _bar = new() { Maximum = 100, IsIndeterminate = true, Margin = new Thickness(0, 12, 0, 0) };
    private readonly TextBlock _percentage = new() { HorizontalAlignment = HorizontalAlignment.Right };
    private readonly Button _start = new() { Visibility = Visibility.Collapsed };
    private readonly Button _cancel = new();
    private readonly Button _skip = new();
    private readonly TaskCompletionSource<UpdateDecision> _completion = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly Func<IProgress<UpdateProgress>, CancellationToken, Task<RemoteUpdateStatus>> _run;
    private readonly bool _startup;
    private readonly CancellationToken _lifetime;
    private CancellationTokenSource? _operation;
    private UpdateDecision _cancelAction = UpdateDecision.Cancel;
    private bool _installingFullPackage;

    public WindowsUpdateWindow(string version, ElementTheme theme, bool startup, CancellationToken lifetime,
        Func<IProgress<UpdateProgress>, CancellationToken, Task<RemoteUpdateStatus>> run)
    {
        _run = run;
        _startup = startup;
        _lifetime = lifetime;
        Title = LocalizationService.GetString("FastUpdate_Title");
        var font = (FontFamily)Application.Current.Resources["AppGlobalFont"];
        var caption = new Grid
        {
            Height = 40,
            Padding = new Thickness(16, 0, 140, 0),
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
            Children =
            {
                new StackPanel
                {
                    Orientation = Orientation.Horizontal, Spacing = 10, VerticalAlignment = VerticalAlignment.Center,
                    Children =
                    {
                        new OsmiumLogoControl { Width = 16, Height = 16 },
                        new TextBlock { Text = Title, FontFamily = font, FontSize = 12, VerticalAlignment = VerticalAlignment.Center }
                    }
                }
            }
        };
        _stage.FontFamily = _percentage.FontFamily = font;
        var versionLabel = new TextBlock
        {
            Style = (Style)Application.Current.Resources["OsmiumSecondaryTextStyle"],
            Text = LocalizationService.Format("FastUpdate_Version", version)
        };
        var details = new StackPanel
        {
            Margin = new Thickness(24, 12, 24, 0),
            Spacing = 8,
            Children = { _stage, versionLabel, _bar, _percentage }
        };
        _start.Style = (Style)Application.Current.Resources["AccentButtonStyle"];
        _start.Click += (_, _) => _ = RunAsync();
        _cancel.Content = LocalizationService.GetString(startup ? "FastUpdate_Cancel" : "Dialog_Cancel");
        _cancel.Click += (_, _) => Cancel(UpdateDecision.Cancel);
        _skip.Visibility = startup ? Visibility.Visible : Visibility.Collapsed;
        _skip.Content = LocalizationService.GetString("FastUpdate_Skip");
        _skip.Click += (_, _) => Cancel(UpdateDecision.Skip);
        var buttons = new StackPanel
        {
            Margin = new Thickness(24, 10, 24, 20),
            HorizontalAlignment = HorizontalAlignment.Right,
            Orientation = Orientation.Horizontal,
            Spacing = 10,
            Children = { _start, _skip, _cancel }
        };
        var layout = new Grid
        {
            RequestedTheme = theme,
            RowDefinitions =
            {
                new RowDefinition { Height = GridLength.Auto },
                new RowDefinition { Height = new GridLength(1, GridUnitType.Star) },
                new RowDefinition { Height = GridLength.Auto }
            },
            Children = { caption, details, buttons }
        };
        Grid.SetRow(details, 1);
        Grid.SetRow(buttons, 2);
        Content = layout;
        try { SystemBackdrop = new MicaBackdrop(); }
        catch { layout.Background = (Brush)Application.Current.Resources["ApplicationPageBackgroundThemeBrush"]; }
        ImmersiveWindowHelper.SetCustomTitleBar(this, caption);
        if (!ExtendsContentIntoTitleBar) caption.Visibility = Visibility.Collapsed;
        ImmersiveWindowHelper.ApplyImmersiveFrame(this, layout.ActualTheme == ElementTheme.Dark);
        layout.ActualThemeChanged += (_, _) => ImmersiveWindowHelper.ApplyImmersiveFrame(this, layout.ActualTheme == ElementTheme.Dark);
        Activated += (_, _) => ImmersiveWindowHelper.SyncContentBridges(this);
        SizeChanged += (_, _) => ImmersiveWindowHelper.SyncContentBridges(this);
        if (AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.IsMaximizable = false;
            presenter.IsResizable = false;
        }
        WindowManagerHelper.ResizeWithDpi(AppWindow, this, 500, 276);
        WindowManagerHelper.CenterWindowOnScreen(AppWindow, 500, 276);
        AppWindow.Closing += (_, args) =>
        {
            if (_completion.Task.IsCompleted) return;
            args.Cancel = true;
            Cancel(UpdateDecision.Cancel);
        };
    }

    internal async Task<UpdateDecision> ShowAsync(bool retryRequired, bool autoStart = false)
    {
        using var registration = _lifetime.Register(() => DispatcherQueue.TryEnqueue(() => Cancel(UpdateDecision.Cancel)));
        Activate();
        if (retryRequired) ShowFailure(LocalizationService.Format("FastUpdate_Failed", "UP-001"));
        else if (!_startup && !autoStart)
        {
            _bar.Visibility = Visibility.Collapsed;
            _stage.Text = LocalizationService.GetString("About_UpdateFound");
            _start.Content = LocalizationService.GetString("FastUpdate_InstallNow");
            _start.Visibility = Visibility.Visible;
        }
        else _ = RunAsync();
        return await _completion.Task;
    }

    private void Cancel(UpdateDecision action)
    {
        if (_completion.Task.IsCompleted || _operation?.IsCancellationRequested == true) return;
        _cancelAction = action;
        if (_operation == null)
        {
            _completion.TrySetResult(action);
            return;
        }
        _cancel.IsEnabled = _skip.IsEnabled = false;
        _stage.Text = LocalizationService.GetString("FastUpdate_Cancelling");
        _operation.Cancel();
    }

    private async Task RunAsync()
    {
        if (_operation != null || _completion.Task.IsCompleted) return;
        using var operation = CancellationTokenSource.CreateLinkedTokenSource(_lifetime);
        _operation = operation;
        _start.Visibility = Visibility.Collapsed;
        _stage.Text = LocalizationService.GetString("FastUpdate_Starting");
        _percentage.Text = "";
        _bar.Visibility = Visibility.Visible;
        _bar.IsIndeterminate = true;
        try
        {
            var progress = new WindowProgress(this, operation);
            var result = await _run(progress, operation.Token);
            if (result == RemoteUpdateStatus.Started)
            {
                _completion.TrySetResult(UpdateDecision.HandedOff);
            }
            else if (operation.IsCancellationRequested)
                _completion.TrySetResult(_cancelAction);
            else ShowFailure(result == RemoteUpdateStatus.Busy ? LocalizationService.GetString("FastUpdate_Busy") :
                LocalizationService.Format("FastUpdate_Failed", "UP-001"));
        }
        catch (Exception error)
        {
            if (operation.IsCancellationRequested) _completion.TrySetResult(_cancelAction);
            else if (_installingFullPackage && error is InvalidDataException or System.Security.Cryptography.CryptographicException)
                ShowFailure(LocalizationService.GetString("FastUpdate_InstallerInvalid"));
            else if (error is System.ComponentModel.Win32Exception { NativeErrorCode: 1223 })
                ShowFailure(LocalizationService.GetString("FastUpdate_InstallerPermission"));
            else ShowFailure(LocalizationService.Format("FastUpdate_Failed", $"0x{error.HResult:X8}"));
        }
        finally { _operation = null; }
    }

    private void ShowFailure(string message)
    {
        _stage.Text = message;
        _bar.IsIndeterminate = false;
        _bar.Value = 0;
        _percentage.Text = "";
        _start.Content = LocalizationService.GetString("FastUpdate_Retry");
        _start.Visibility = Visibility.Visible;
    }

    private sealed class WindowProgress(WindowsUpdateWindow window, CancellationTokenSource operation) : IProgress<UpdateProgress>
    {
        private readonly Lock _sync = new();
        private readonly DispatcherQueue _dispatcher = window.DispatcherQueue;
        private UpdateStage? _stage;
        private long _lastReport;

        public void Report(UpdateProgress value)
        {
            lock (_sync)
            {
                long now = Environment.TickCount64;
                if (_stage == value.Stage && value.Current < value.Total && now - _lastReport < 100) return;
                _stage = value.Stage;
                _lastReport = now;
                _dispatcher.TryEnqueue(() =>
                {
                    if (!ReferenceEquals(window._operation, operation) || operation.IsCancellationRequested) return;
                    window._installingFullPackage = value.Stage is UpdateStage.DownloadInstaller or UpdateStage.CheckInstaller
                        or UpdateStage.LaunchInstaller;
                    window._stage.Text = LocalizationService.GetString("FastUpdate_" + value.Stage);
                    window._bar.IsIndeterminate = value.Total <= 0;
                    window._bar.Value = value.Total > 0 ? Math.Clamp(100d * value.Current / value.Total, 0, 100) : 0;
                    window._percentage.Text = value.Total > 0 ? $"{window._bar.Value / 100:P0}" : "";
                });
            }
        }
    }
}
