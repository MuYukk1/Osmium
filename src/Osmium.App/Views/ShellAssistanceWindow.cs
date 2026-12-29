using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Osmium.App.Helpers;
using Osmium.App.Services;
using Osmium.Core.Models;
using Osmium.Core.Network;
using Windows.ApplicationModel.DataTransfer;

namespace Osmium.App.Views;

internal sealed partial class ShellAssistanceWindow : Window
{
    private readonly string _deviceId;
    private readonly ITerminalControl _mapping;
    private readonly CancellationTokenSource _stop = new();
    private readonly Grid _root = new();
    private readonly TextBlock _status = new() { TextWrapping = TextWrapping.Wrap, Margin = new Thickness(16, 6, 16, 9) };
    private readonly StackPanel _list = new() { Spacing = 8, Margin = new Thickness(16) };
    private readonly StackPanel _commands = new() { Orientation = Orientation.Horizontal, Spacing = 6 };
    private readonly StackPanel _keys = new() { Orientation = Orientation.Horizontal, Spacing = 5 };
    private readonly ScrollViewer _listScroll = new();
    private readonly DispatcherTimer _poll = new() { Interval = TimeSpan.FromSeconds(8) };
    private RemoteShellSession? _shell;
    private TerminalCatalog? _catalog;
    private bool _busy;
    private bool _legacy;
    private int _fontSize = 17;
    private int _binding;
    private bool Local => _mapping is not PortMappingClient;
    private static string Label(string key) => LocalizationService.GetString("Term_" + key);

    private uint _resumeId;
    internal uint ActiveTerminal => _shell?.TerminalId ?? _resumeId;
    internal event Action? SystemTerminalOpened;

    internal ShellAssistanceWindow(ITerminalControl mapping, string deviceId, uint resume = 0)
    {
        _mapping = mapping;
        _resumeId = resume;
        _deviceId = Local ? Label("Local") : DeviceIdentity.FormatDeviceId(deviceId);
        Title = Local ? Label("Local") : LocalizationService.Format("Shell_WindowTitleFmt", _deviceId);
        _status.Text = Label("Loading");

        var caption = new Grid { Height = 38, Padding = new Thickness(16, 0, 140, 0) };
        caption.Children.Add(new TextBlock
        {
            Text = Title, VerticalAlignment = VerticalAlignment.Center, FontSize = 12,
            FontWeight = FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis
        });
        _listScroll.Content = _list;
        foreach (var child in new FrameworkElement[] { caption, Strip(_commands), _listScroll, Strip(_keys), _status })
        {
            var row = _root.RowDefinitions.Count;
            _root.RowDefinitions.Add(new RowDefinition { Height = row == 2 ? new GridLength(1, GridUnitType.Star) : GridLength.Auto });
            Grid.SetRow(child, row);
            _root.Children.Add(child);
        }
        Grid.SetRow(_web, 2);
        _root.Children.Add(_web);
        _root.RequestedTheme = App.Engine.SettingsService.Settings.UiTheme switch
        {
            AppThemePreference.Light => ElementTheme.Light,
            AppThemePreference.Dark => ElementTheme.Dark,
            _ => ElementTheme.Default
        };
        Content = _root;
        try { SystemBackdrop = new MicaBackdrop(); }
        catch { _root.Background = (Brush)Application.Current.Resources["ApplicationPageBackgroundThemeBrush"]; }
        ImmersiveWindowHelper.SetCustomTitleBar(this, caption);
        if (!ExtendsContentIntoTitleBar) caption.Visibility = Visibility.Collapsed;
        ImmersiveWindowHelper.ApplyImmersiveFrame(this, _root.ActualTheme == ElementTheme.Dark);
        _root.ActualThemeChanged += (_, _) =>
            ImmersiveWindowHelper.ApplyImmersiveFrame(this, _root.ActualTheme == ElementTheme.Dark);
        Activated += (_, _) => ImmersiveWindowHelper.SyncContentBridges(this);
        SizeChanged += (_, _) => ImmersiveWindowHelper.SyncContentBridges(this);
        WindowManagerHelper.ResizeWithDpi(AppWindow, this, 980, 700);
        WindowManagerHelper.CenterWindowOnScreen(AppWindow);
        _poll.Tick += (_, _) => { if (_shell == null && !_busy && !_legacy) _ = RefreshAsync(silent: true); };
        _root.Loaded += StartWhenLoaded;
        Closed += (_, _) =>
        {
            _poll.Stop();
            _stop.Cancel();
            StopSession();
            _web.Close();
        };
    }

    private static ScrollViewer Strip(StackPanel panel) => new()
    {
        Content = panel,
        Padding = new Thickness(12, 5, 12, 5),
        HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
        HorizontalScrollMode = ScrollMode.Enabled,
        VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
        VerticalScrollMode = ScrollMode.Disabled
    };

    private static Button ActionButton(string text, Action click, bool accent = false)
    {
        var button = new Button
        {
            Content = text, CornerRadius = new CornerRadius(8), Padding = new Thickness(12, 6, 12, 6)
        };
        if (accent) button.Style = (Style)Application.Current.Resources["AccentButtonStyle"];
        button.Click += (_, _) => click();
        return button;
    }

    private static string Duration(uint seconds) => seconds >= 3600 ? seconds / 3600 + Label("Hours") +
        (seconds % 3600 >= 60 ? " " + seconds % 3600 / 60 + Label("Minutes") : "") :
        seconds >= 60 ? seconds / 60 + Label("Minutes") : seconds + Label("Seconds");

    private async void StartWhenLoaded(object sender, RoutedEventArgs args)
    {
        _root.Loaded -= StartWhenLoaded;
        await RefreshAsync();
        if (!_stop.IsCancellationRequested) _poll.Start();
    }

    private async Task RefreshAsync(bool silent = false)
    {
        if (_busy || _shell != null || _stop.IsCancellationRequested) return;
        _busy = true;
        if (!silent) _status.Text = Label("Loading");
        try
        {
            var catalog = await _mapping.ListTerminalsAsync(_stop.Token);
            if (_stop.IsCancellationRequested) return;
            if (catalog == null && (_catalog != null || _resumeId != 0))
            {
                _status.Text = Label("Unavailable");
                return;
            }
            _catalog = catalog;
            _legacy = _catalog == null && !Local;
            ShowList();
        }
        catch (OperationCanceledException) { }
        catch { _status.Text = Label("Unavailable"); }
        finally { _busy = false; }
        if (_stop.IsCancellationRequested || _resumeId == 0 || _catalog == null) return;
        var previous = _catalog.Entries.FirstOrDefault(item => item.Id == _resumeId);
        if (previous?.Attached == true) return;
        _resumeId = 0;
        if (previous != null) await OpenAsync(TerminalKind.Default, previous.Id);
        else _status.Text = Label("Expired");
    }

    private void ShowList()
    {
        _web.Visibility = Visibility.Collapsed;
        _listScroll.Visibility = Visibility.Visible;
        _list.Children.Clear();
        _keys.Children.Clear();
        _list.Children.Add(new TextBlock { Text = Label("List"), FontSize = 22, FontWeight = FontWeights.SemiBold });
        BuildActions();
        if (_catalog == null)
        {
            _status.Text = Label(_legacy ? "Old" : "LocalOnly");
            return;
        }
        _status.Text = Label("Retained") + "  " + Duration((uint)_catalog.TimeoutMinutes * 60);
        if (_catalog.Entries.Length == 0)
            _list.Children.Add(new TextBlock { Text = Label("Empty"), Opacity = .75, Margin = new Thickness(0, 24, 0, 12) });
        foreach (var entry in _catalog.Entries)
        {
            var card = new Grid { Padding = new Thickness(16), ColumnSpacing = 8, CornerRadius = new CornerRadius(12) };
            card.Background = (Brush)Application.Current.Resources["CardBackgroundFillColorDefaultBrush"];
            card.ColumnDefinitions.Add(new ColumnDefinition());
            card.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            card.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var info = new StackPanel { Spacing = 4 };
            info.Children.Add(new TextBlock { Text = Label(entry.Kind.ToString()) + "  #" + entry.Id, FontSize = 15, FontWeight = FontWeights.SemiBold });
            var description = Label(entry.Attached ? "Attached" : "Idle") + "   " + Label("Elapsed") + " " + Duration(entry.AgeSeconds);
            if (!entry.Attached)
                description += "   " + Label("Left") + " " + Duration((uint)Math.Max(0L, _catalog.TimeoutMinutes * 60L - entry.IdleSeconds));
            info.Children.Add(new TextBlock { Text = description, FontSize = 12, Opacity = .78, TextWrapping = TextWrapping.Wrap });
            card.Children.Add(info);
            var open = ActionButton(Label("Open"), () => _ = OpenAsync(TerminalKind.Default, entry.Id));
            open.IsEnabled = !entry.Attached;
            Grid.SetColumn(open, 1);
            card.Children.Add(open);
            var end = ActionButton(Label("Terminate"), () => _ = EndAsync(entry.Id));
            Grid.SetColumn(end, 2);
            card.Children.Add(end);
            _list.Children.Add(card);
        }
    }

    private void BuildActions()
    {
        _commands.Children.Clear();
        if (_shell != null)
            _commands.Children.Add(ActionButton(Label(_legacy ? "Back" : "Detach"), () => _ = BackAsync()));
        else _commands.Children.Add(ActionButton(Label("Refresh"), () => _ = RefreshAsync()));
        if (_catalog == null && !_legacy) return;
        if (_legacy && _shell != null) return;
        _commands.Children.Add(ActionButton(Label("New"), () => _ = OpenAsync(TerminalKind.Default), true));
        if (_catalog == null) return;
        foreach (var kind in new[] { TerminalKind.PowerShell, TerminalKind.Cmd, TerminalKind.Git })
        {
            if (!_catalog.Supports(kind)) continue;
            var text = Label(kind == TerminalKind.Git && _catalog.Supports(TerminalKind.Cmd) ? "GitBash" : kind.ToString());
            _commands.Children.Add(ActionButton(text, () => _ = OpenAsync(kind)));
        }
        if (_shell is { TerminalId: > 0 } current)
        {
            _commands.Children.Add(ActionButton(Label(Local ? "AdminHost" : "Admin"), () => _ = RequestAdminAsync(current)));
            _commands.Children.Add(ActionButton(Label("Terminate"), () => _ = EndAsync(current.TerminalId)));
        }
    }

    internal static bool OpenSystemTerminal()
    {
        string path = System.IO.Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe");
        bool powershell = System.IO.File.Exists(path);
        if (!powershell) path = System.IO.Path.Combine(Environment.SystemDirectory, "cmd.exe");
        using var process = System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo
        {
            FileName = path,
            UseShellExecute = true,
            Verb = "runas",
            Arguments = powershell ? "-NoLogo -NoProfile" : "/D",
            WorkingDirectory = Environment.SystemDirectory,
            WindowStyle = System.Diagnostics.ProcessWindowStyle.Normal
        });
        return process != null;
    }

    private async Task RequestAdminAsync(RemoteShellSession current)
    {
        if (_busy || current != _shell) return;
        _busy = true;
        try
        {
            if (!await ConfirmAsync(Local ? "AdminHost" : "Admin", "AdminInfo") || current != _shell) return;
            _status.Text = Label("Wait");
            bool accepted = _mapping is PortMappingClient remote
                ? await remote.RequestAdminAsync(current.TerminalId, _stop.Token)
                : !App.Engine.Coordinator.IsHostSettingsLocked && OpenSystemTerminal();
            if (_stop.IsCancellationRequested || current != _shell) return;
            if (accepted && !Local)
            {
                SystemTerminalOpened?.Invoke();
                return;
            }
            _status.Text = Label(accepted ? "AdminRequested" : "AdminDenied");
        }
        catch { if (!_stop.IsCancellationRequested) _status.Text = Label("AdminDenied"); }
        finally { _busy = false; }
    }

    private async Task BackAsync()
    {
        if (_busy) return;
        StopSession();
        ShowList();
        await RefreshAsync();
    }

    private async Task<bool> ConfirmAsync(string key, string message)
    {
        var dialog = new ContentDialog
        {
            XamlRoot = _root.XamlRoot, RequestedTheme = _root.ActualTheme,
            Title = Label(key), Content = Label(message),
            PrimaryButtonText = Label(key), CloseButtonText = Label("Cancel"),
            DefaultButton = ContentDialogButton.Close
        };
        return await dialog.ShowAsync() == ContentDialogResult.Primary && !_stop.IsCancellationRequested;
    }

    private async Task EndAsync(uint id)
    {
        if (_busy || _stop.IsCancellationRequested) return;
        _busy = true;
        bool refresh = false;
        try
        {
            if (!await ConfirmAsync("Terminate", "EndConfirm")) return;
            if (await _mapping.TerminateTerminalAsync(id, _stop.Token))
            {
                if (_shell?.TerminalId == id) StopSession();
                ShowList();
                refresh = true;
            }
            else _status.Text = Label("Unavailable");
        }
        catch (OperationCanceledException) { }
        catch { _status.Text = Label("Unavailable"); }
        finally { _busy = false; }
        if (refresh) await RefreshAsync();
    }

    private async Task OpenAsync(TerminalKind kind, uint id = 0)
    {
        if (_busy || _stop.IsCancellationRequested) return;
        _busy = true;
        _resumeId = id;
        StopSession();
        _status.Text = Label(Local ? "Loading" : "Wait");
        try
        {
            await PrepareTerminalAsync();
            _web.Visibility = Visibility.Collapsed;
            var (shell, error) = _legacy && _mapping is PortMappingClient client
                ? await client.StartTerminalAsync(_stop.Token)
                : await _mapping.AcquireTerminalAsync(kind, id, _stop.Token);
            if (_stop.IsCancellationRequested)
            {
                shell?.Dispose();
                return;
            }
            if (shell == null)
            {
                ShowList();
                _status.Text = PortMappingMessages.GetError(error);
                return;
            }
            var input = _input = CreateInput();
            _shell = shell;
            _listScroll.Visibility = Visibility.Collapsed;
            _web.Visibility = Visibility.Visible;
            Send(new { type = "open", binding = ++_binding });
            _web.Focus(FocusState.Programmatic);
            _status.Text = _legacy ? Label("Old") : _deviceId + "   " + Label(shell.Kind.ToString()) + "  #" + shell.TerminalId;
            BuildActions();
            BuildKeys();
            Enqueue((null, _columns, _rows));
            _ = Task.Run(() => ReadOutputAsync(shell));
            _ = Task.Run(() => WriteInputAsync(shell, input.Reader));
        }
        catch (OperationCanceledException) { }
        catch
        {
            StopSession();
            ShowList();
            _status.Text = Label("Unavailable");
        }
        finally
        {
            _busy = false;
            if (_mapping is not PortMappingClient { IsDisconnected: true }) _resumeId = 0;
        }
    }

    private void StopSession()
    {
        var current = Interlocked.Exchange(ref _shell, null);
        if (current == null) return;
        current.Dispose();
        _input.Writer.TryComplete();
        _rendered?.TrySetCanceled();
        if (!_stop.IsCancellationRequested) Send(new { type = "stop" });
    }
}
