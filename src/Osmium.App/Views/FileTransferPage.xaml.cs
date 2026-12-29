using System.Collections.ObjectModel;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Navigation;
using Osmium.App.Services;
using Osmium.Core.Network;
using Windows.ApplicationModel.DataTransfer;

namespace Osmium.App.Views;

internal sealed record FileTransferLaunch(Window Window, string DeviceId);

public sealed partial class FileTransferPage : Page
{
    private readonly DispatcherQueueTimer _timer;
    private readonly ObservableCollection<FileTransferJobRow> _rows = [];
    private readonly Dictionary<long, FileTransferJobRow> _jobRows = new();
    private CancellationTokenSource? _pageLifetime;
    private Task _connection = Task.CompletedTask;
    private CancellationToken _disconnected;
    private readonly HashSet<Task> _requests = [];
    private Window? _window;
    private bool _connecting;
    private string? _connectionStatus;
    private FileWorkspace? _workspace;
    private FileWorkspaceQueue? _queue;
    private WorkspaceFolder? _remote;
    private string _deviceId = "";
    private string _deviceName = "";
    private string _localPath = "";
    private int _offset;
    private bool _loadingRemote;
    private bool _attemptedInitial;
    private bool _readingFiles;
    private bool _readingLocal;
    private int _localReadVersion;
    private string? _remoteError;
    private string? _notice;
    private bool _refreshLocalPending;
    private bool _refreshRemotePending;

    public FileTransferPage()
    {
        InitializeComponent();
        PageTitle.Text = LocalizationService.GetString("FileTransfer_Title");
        LocalTitle.Text = LocalizationService.GetString("FileTransfer_LocalComputer");
        EnableButton.Content = LocalizationService.GetString("FileTransfer_Connect");
        ChooseFiles.Content = LocalizationService.GetString("FileTransfer_ChooseFiles");
        QueueTitle.Text = LocalizationService.GetString("FileTransfer_Queue");
        ParallelismLabel.Text = LocalizationService.GetString("FileTransfer_Concurrency");
        Label(CancelAll, LocalizationService.GetString("FileTransfer_CancelAll"));
        Label(ClearFinished, LocalizationService.GetString("FileTransfer_ClearFinished"));
        EmptyQueue.Text = LocalizationService.GetString("FileTransfer_EmptyQueue");
        Label(LocalPath, LocalizationService.GetString("FileTransfer_EditPath"));
        Label(RemotePath, LocalizationService.GetString("FileTransfer_EditPath"));
        Label(LocalUp, LocalizationService.GetString("FileTransfer_LocalParent"));
        Label(LocalFolder, LocalizationService.GetString("FileTransfer_ChooseLocalFolder"));
        Label(RemoteUp, LocalizationService.GetString("FileTransfer_RemoteParent"));
        Label(RemoteRefresh, LocalizationService.GetString("FileTransfer_RefreshRemoteFolder"));
        Label(RemoteFolder, LocalizationService.GetString("FileTransfer_NewRemoteFolder"));
        Label(PreviousButton, LocalizationService.GetString("FileTransfer_PreviousPage"));
        Label(NextButton, LocalizationService.GetString("FileTransfer_NextPage"));
        Label(Parallelism, LocalizationService.GetString("FileTransfer_ConcurrentFiles"));
        Parallelism.ItemsSource = Enumerable.Range(1, FileWorkspace.MaxParallelFiles).ToArray();
        Parallelism.SelectedItem = Math.Clamp(App.Engine.SettingsService.Settings.ParallelFileTransfers,
            1, FileWorkspace.MaxParallelFiles);
        BrowserTabs.ItemsSource = new[] { LocalizationService.GetString("FileTransfer_LocalTab"), LocalizationService.GetString("FileTransfer_RemoteTab") };
        BrowserTabs.SelectedIndex = 0;
        FileJobs.ItemsSource = _rows;
        LocalPath.TextChanged += (_, _) => RefreshControls();
        RemotePath.TextChanged += (_, _) => RefreshControls();

        _timer = DispatcherQueue.CreateTimer();
        _timer.Interval = TimeSpan.FromMilliseconds(300);
        _timer.Tick += (_, _) =>
        {
            if (App.MainWindowInstance?.PresentationPaused != true) Refresh();
        };
    }

    protected override void OnNavigatedTo(NavigationEventArgs e)
    {
        base.OnNavigatedTo(e);
        var launch = (FileTransferLaunch)e.Parameter;
        _window = launch.Window;
        _deviceId = launch.DeviceId;
        _deviceName = App.Engine.AccountService.FindPeerDevice(_deviceId)?.DeviceName ?? _deviceId;
        _window.Title = $"{PageTitle.Text} · {_deviceName}";
        RemoteTitle.Text = LocalizationService.Format("FileTransfer_RemoteTitleFmt", _deviceName);
        ToolTipService.SetToolTip(RemoteTitle, _deviceName);
        _pageLifetime = new CancellationTokenSource();
        _ = ReadLocalAsync(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile));
        _ = LoadLocalVolumesAsync(_pageLifetime.Token);
        Refresh();
        _timer.Start();
        StartConnection();
    }

    protected override void OnNavigatedFrom(NavigationEventArgs e)
    {
        base.OnNavigatedFrom(e);
        _ = StopAsync();
    }

    internal async Task StopAsync()
    {
        var lifetime = _pageLifetime;
        _pageLifetime = null;
        _timer.Stop();
        lifetime?.Cancel();
        try { await _connection; }
        catch (Exception ex) { App.Engine.Logging.Warn($"File session ended with {ex.GetType().Name}"); }
        finally { lifetime?.Dispose(); }
    }

    private static void Label(FrameworkElement control, string name)
    {
        AutomationProperties.SetName(control, name);
        ToolTipService.SetToolTip(control, name);
    }

    private void FolderPanes_SizeChanged(object sender, SizeChangedEventArgs e) => SetBrowserLayout();

    private void BrowserTab_Changed(object sender, SelectionChangedEventArgs e) => SetBrowserLayout();

    private void SetBrowserLayout()
    {
        if (RemotePane == null || FolderPanes.ActualWidth <= 0) return;
        bool compact = FolderPanes.ActualWidth < 620;
        bool showRemote = BrowserTabs.SelectedIndex == 1;
        BrowserTabs.Visibility = compact ? Visibility.Visible : Visibility.Collapsed;
        RemotePaneColumn.Width = compact ? new GridLength(0) : new GridLength(1, GridUnitType.Star);
        Grid.SetColumn(RemotePane, compact ? 0 : 1);
        LocalPane.Visibility = compact && showRemote ? Visibility.Collapsed : Visibility.Visible;
        RemotePane.Visibility = compact && !showRemote ? Visibility.Collapsed : Visibility.Visible;
    }

    private void Refresh()
    {
        if (_pageLifetime == null) return;
        if (CanUseWorkspace && !_attemptedInitial && !_loadingRemote)
        {
            _attemptedInitial = true;
            _ = ReadRemoteAsync("", 0);
        }
        if (!CanUseWorkspace) _attemptedInitial = false;

        RefreshQueue();
        RefreshControls();
    }

    private bool CanUseWorkspace => _workspace != null && !_disconnected.IsCancellationRequested;

    private bool LocalPathConfirmed => !_readingLocal && LocalPath.Text == _localPath;
    private bool RemotePathConfirmed => !_loadingRemote && RemotePath.Text == _remote?.Path;
    private bool PathsConfirmed => LocalPathConfirmed && RemotePathConfirmed;
    private bool CanUpload => CanUseWorkspace && PathsConfirmed && _remote?.CanUpload == true;
    private bool CanDownload => CanUseWorkspace && PathsConfirmed && _localPath.Length > 0 && _remote?.CanDownload == true;

    private void RefreshControls()
    {
        if (ConnectionText == null || _pageLifetime == null) return;
        string status = _remoteError ?? (_workspace != null
            ? (_loadingRemote ? LocalizationService.GetString("FileTransfer_ReadingRemoteFolder")
                : LocalizationService.Format("FileTransfer_ConnectedFmt", _deviceName))
            : _connectionStatus ?? LocalizationService.GetString("FileTransfer_Connect"));
        ConnectionText.Text = _notice ?? status;
        EnableButton.Visibility = !_connecting && _workspace == null ? Visibility.Visible : Visibility.Collapsed;
        int localSelected = LocalFiles.SelectedItems.Count;
        int remoteSelected = RemoteFiles.SelectedItems.OfType<FileTransferEntryRow>().Count(row => !row.Entry.Directory);
        UploadSelected.Content = localSelected == 0 ? LocalizationService.GetString("FileTransfer_UploadSelected")
            : LocalizationService.Format("FileTransfer_UploadSelectedCountFmt", localSelected);
        DownloadSelected.Content = remoteSelected == 0 ? LocalizationService.GetString("FileTransfer_DownloadSelected")
            : LocalizationService.Format("FileTransfer_DownloadSelectedCountFmt", remoteSelected);
        UploadSelected.IsEnabled = CanUpload && !_readingFiles && localSelected > 0;
        DownloadSelected.IsEnabled = CanDownload && remoteSelected > 0;
        ChooseFiles.IsEnabled = CanUpload && !_readingFiles;
        LocalPath.IsEnabled = !_readingLocal;
        LocalUp.IsEnabled = !_readingLocal && Path.GetDirectoryName(_localPath) != null;
        RemoteUp.IsEnabled = CanUseWorkspace && !_loadingRemote && _remote?.Parent != null;
        RemotePath.IsEnabled = CanUseWorkspace && !_loadingRemote;
        foreach (var tab in RemoteVolumes.Children.OfType<Button>())
            tab.IsEnabled = RemotePath.IsEnabled;
        RemoteRefresh.IsEnabled = CanUseWorkspace && !_loadingRemote;
        RemoteFolder.IsEnabled = CanUpload;
        PreviousButton.IsEnabled = CanUseWorkspace && !_loadingRemote && _offset > 0;
        NextButton.IsEnabled = CanUseWorkspace && !_loadingRemote && _remote?.Next != null;
        RemotePaging.Visibility = _offset > 0 || _remote?.Next != null ? Visibility.Visible : Visibility.Collapsed;
        DropLabel.Text = _readingFiles ? LocalizationService.GetString("FileTransfer_ReadingUploadFiles")
            : LocalizationService.GetString("FileTransfer_DropFiles");
        DropPath.Text = _remote is { } folder ? LocalizationService.Format("FileTransfer_SaveToFmt", folder.Path)
            : LocalizationService.GetString("FileTransfer_ChooseDestination");
        ToolTipService.SetToolTip(DropPath, _remote?.Path);
        LocalEmpty.Text = _readingLocal ? LocalizationService.GetString("FileTransfer_ReadingLocalFolder")
            : LocalizationService.GetString("FileTransfer_EmptyFolder");
        LocalEmpty.Visibility = _readingLocal || LocalFiles.Items.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        RemoteEmpty.Text = _loadingRemote ? LocalizationService.GetString("FileTransfer_ReadingRemote")
            : _remote == null ? LocalizationService.GetString("FileTransfer_WaitingForDevice")
            : LocalizationService.GetString("FileTransfer_EmptyFolder");
        RemoteEmpty.Visibility = _loadingRemote || RemoteFiles.Items.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private async Task ReadLocalAsync(string path)
    {
        if (_pageLifetime is not { } lifetime) return;
        var token = lifetime.Token;
        var version = ++_localReadVersion;
        bool pending = _refreshLocalPending;
        _refreshLocalPending = false;
        _readingLocal = true;
        RefreshControls();
        try
        {
            if (!Path.IsPathFullyQualified(path)) throw new ArgumentException(nameof(path));
            path = Path.GetFullPath(path);
            var entries = await Task.Run(() => new DirectoryInfo(path).EnumerateFileSystemInfos()
                .Where(item => FileWorkspace.IsPortableName(item.Name) &&
                    (item.Attributes & (FileAttributes.ReparsePoint | FileAttributes.Device)) == 0)
                .Select(item =>
                {
                    token.ThrowIfCancellationRequested();
                    return new WorkspaceEntry(item.Name, item is DirectoryInfo, item is FileInfo file ? file.Length : 0,
                        new DateTimeOffset(item.LastWriteTimeUtc).ToUnixTimeMilliseconds());
                })
                .OrderByDescending(item => item.Directory).ThenBy(item => item.Name, StringComparer.CurrentCultureIgnoreCase)
                .Select(item => new FileTransferEntryRow(item)).ToArray(), token);
            if (token.IsCancellationRequested || version != _localReadVersion) return;
            if (!pending || path != _localPath) _notice = null;
            _localPath = path;
            ToolTipService.SetToolTip(LocalPath, path);
            LocalFiles.ItemsSource = entries;
        }
        catch (OperationCanceledException) { }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ArgumentException)
        {
            if (!token.IsCancellationRequested && version == _localReadVersion)
            {
                if (pending && path != _localPath) _refreshLocalPending = true;
                _notice = LocalizationService.GetString("FileTransfer_LocalReadFailed");
            }
        }
        finally
        {
            if (version == _localReadVersion)
            {
                _readingLocal = false;
                if (!token.IsCancellationRequested)
                {
                    LocalPath.Text = _localPath;
                    RefreshControls();
                }
            }
        }
    }

    private async Task TrackRequestAsync(Task request)
    {
        _requests.Add(request);
        try { await request; }
        finally { _requests.Remove(request); }
    }

    private Task ReadRemoteAsync(string path, int offset) =>
        TrackRequestAsync(LoadRemoteAsync(path, offset));

    private async Task LoadRemoteAsync(string path, int offset)
    {
        if (_workspace is not { } workspace || _loadingRemote || !CanUseWorkspace) return;
        var token = _disconnected;
        bool pending = _refreshRemotePending;
        _refreshRemotePending = false;
        _loadingRemote = true;
        if (!pending || path != _remote?.Path) _notice = _remoteError = null;
        RefreshControls();
        try
        {
            var folder = await workspace.ListRemoteAsync(path, offset, token);
            if (token.IsCancellationRequested || !ReferenceEquals(workspace, _workspace)) return;
            _remote = folder;
            if (folder.Limited) _remoteError ??= LocalizationService.GetString("FileTransfer_DirectoryLimited");
            _offset = offset;
            PresentRemote();
        }
        catch (OperationCanceledException) { }
        catch (FileWorkspaceException ex)
        {
            if (!token.IsCancellationRequested)
            {
                _remoteError = ErrorText(ex.Code);
                if (ex.Code is "denied" or "unsupported")
                {
                    _remote = null;
                    _offset = 0;
                    PresentRemote();
                }
                else if (pending && path != _remote?.Path) _refreshRemotePending = true;
            }
        }
        finally
        {
            _loadingRemote = false;
            if (!token.IsCancellationRequested)
            {
                RemotePath.Text = _remote?.Path ?? "";
                RefreshControls();
            }
        }
    }

    private void PresentRemote()
    {
        RemotePath.Text = _remote?.Path ?? "";
        ToolTipService.SetToolTip(RemotePath, _remote?.Path);
        RemoteFiles.ItemsSource = _remote?.Entries.Select(entry => new FileTransferEntryRow(entry)).ToArray();
    }

    private void Enable_Click(object sender, RoutedEventArgs e) => StartConnection();

    private void StartConnection()
    {
        if (!_connecting && _pageLifetime is { } lifetime)
            _connection = ConnectAsync(lifetime.Token);
    }

    private async Task ConnectAsync(CancellationToken cancellation)
    {
        _connecting = true;
        _notice = _remoteError = null;
        _connectionStatus = LocalizationService.GetString("Assist_Connecting");
        RefreshControls();
        try
        {
            using var recovery = new SessionRecovery();
            var account = App.Engine.AccountService;
            var owner = (account.CurrentUserId, App.Engine.SettingsService.Settings.SignalingServerUrl);
            int attempt = 0;
            while (!cancellation.IsCancellationRequested && account.IsLoggedIn &&
                   owner == (account.CurrentUserId, App.Engine.SettingsService.Settings.SignalingServerUrl))
            {
                var sink = new ClientConnectUiSink
                {
                    Recovery = recovery,
                    Recovering = recovery.Active,
                    NetworkRevision = recovery.Revision,
                    Stage = (stage, _) => DispatcherQueue.TryEnqueue(() =>
                    {
                        if (!cancellation.IsCancellationRequested) { _connectionStatus = stage; RefreshControls(); }
                    }),
                    OpenFileWorkspaceAsync = (workspace, disconnected) =>
                    {
                        var attached = new TaskCompletionSource<Task>(TaskCreationOptions.RunContinuationsAsynchronously);
                        return DispatcherQueue.TryEnqueue(() => attached.SetResult(RunWorkspaceAsync(workspace, disconnected)))
                            ? attached.Task.Unwrap() : Task.CompletedTask;
                    },
                };
                var result = await App.Engine.Coordinator.ConnectToRemoteAsync(_deviceId, string.Empty,
                    cancellation, sameAccountConnect: true, uiSink: sink);
                if (cancellation.IsCancellationRequested) break;
                if (sink.RetryDelayMs is not int cooldown || cooldown >= 180000)
                {
                    _connectionStatus = result.message;
                    break;
                }
                if (!recovery.Active) attempt = 0;
                recovery.Begin();
                _connectionStatus = LocalizationService.GetString("Conn_ReconnectingNetwork");
                RefreshControls();
                if (!await recovery.WaitAsync(attempt++, cooldown, false, cancellation))
                {
                    _connectionStatus = LocalizationService.GetString("Conn_Timeout");
                    break;
                }
            }
        }
        catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { }
        finally
        {
            if (_queue is { } queue) await queue.DisposeAsync();
            _queue = null;
            _remote = null;
            _offset = 0;
            _connecting = false;
            if (!cancellation.IsCancellationRequested)
            {
                RemoteVolumes.Children.Clear();
                PresentRemote();
                Refresh();
            }
        }
    }

    private async Task RunWorkspaceAsync(FileWorkspace workspace, CancellationToken disconnected)
    {
        if (_pageLifetime == null || disconnected.IsCancellationRequested) return;
        _disconnected = disconnected;
        _workspace = workspace;
        if (_queue == null)
        {
            _queue = new FileWorkspaceQueue(workspace, App.Engine.SettingsService.Settings.ParallelFileTransfers);
            _jobRows.Clear();
            _rows.Clear();
        }
        else _queue.Resume(workspace);
        _refreshLocalPending = _refreshRemotePending = false;
        _attemptedInitial = false;
        try
        {
            _ = TrackRequestAsync(LoadRemoteVolumesAsync(workspace, disconnected));
            Refresh();
            await Task.Delay(Timeout.InfiniteTimeSpan, disconnected);
        }
        catch (OperationCanceledException) when (disconnected.IsCancellationRequested) { }
        finally
        {
            // The coordinator owns the workspace and transport until this callback returns.
            var queue = _queue;
            _workspace = null;
            await Task.WhenAll(Task.WhenAll(_requests), queue.PauseAsync());
        }
    }

    private async void LocalUp_Click(object sender, RoutedEventArgs e)
    {
        if (Path.GetDirectoryName(_localPath) is { } parent) await ReadLocalAsync(parent);
    }

    private async void LocalFolder_Click(object sender, RoutedEventArgs e)
    {
        if (_window is not { } window) return;
        var picker = new Microsoft.Windows.Storage.Pickers.FolderPicker(window.AppWindow.Id);
        try
        {
            var folder = await picker.PickSingleFolderAsync();
            if (folder != null && _pageLifetime != null) await ReadLocalAsync(folder.Path);
        }
        catch (Exception)
        {
            _notice = LocalizationService.GetString("FileTransfer_FolderPickerFailed");
            RefreshControls();
        }
    }

    private async void LocalFiles_DoubleTapped(object sender, DoubleTappedRoutedEventArgs e)
    {
        if (!_readingLocal && LocalFiles.SelectedItem is FileTransferEntryRow { Entry.Directory: true } row)
            await ReadLocalAsync(Path.Combine(_localPath, row.Name));
    }

    private async void RemoteFiles_DoubleTapped(object sender, DoubleTappedRoutedEventArgs e)
    {
        if (RemoteFiles.SelectedItem is FileTransferEntryRow { Entry.Directory: true } row)
            await ReadRemoteAsync(WithinRemote(row.Name), 0);
    }

    private async void RemoteUp_Click(object sender, RoutedEventArgs e)
    {
        if (_remote?.Parent is { } parent) await ReadRemoteAsync(parent, 0);
    }

    private async void RemoteRefresh_Click(object sender, RoutedEventArgs e) =>
        await ReadRemoteAsync(_remote?.Path ?? "", 0);

    private async void Previous_Click(object sender, RoutedEventArgs e) =>
        await ReadRemoteAsync(_remote?.Path ?? "", Math.Max(0, _offset - 24));

    private async void Next_Click(object sender, RoutedEventArgs e)
    {
        if (_remote?.Next is { } next) await ReadRemoteAsync(_remote?.Path ?? "", next);
    }

    private async void RemoteFolder_Click(object sender, RoutedEventArgs e)
    {
        if (!CanUpload || _workspace is not { } workspace || XamlRoot == null || _pageLifetime == null) return;
        var token = _disconnected;
        string parent = _remote!.Path;
        var name = new TextBox { Header = LocalizationService.GetString("FileTransfer_FolderName"), MaxLength = 255 };
        var dialog = new ContentDialog
        {
            Title = LocalizationService.GetString("FileTransfer_NewRemoteFolder"),
            Content = name,
            XamlRoot = XamlRoot,
            PrimaryButtonText = LocalizationService.GetString("FileTransfer_CreateFolder"),
            CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
            IsPrimaryButtonEnabled = false
        };
        name.TextChanged += (_, _) => dialog.IsPrimaryButtonEnabled = FileWorkspace.IsPortableName(name.Text.Trim());
        if (await dialog.ShowAsync() != ContentDialogResult.Primary || token.IsCancellationRequested) return;
        await TrackRequestAsync(CreateFolderAsync(workspace, parent, name.Text.Trim(), token));
    }

    private async Task CreateFolderAsync(FileWorkspace workspace, string parent, string name, CancellationToken token)
    {
        try
        {
            await workspace.CreateRemoteFolderAsync(JoinRemote(parent, name), token);
            if (!token.IsCancellationRequested) await ReadRemoteAsync(parent, 0);
        }
        catch (OperationCanceledException) { }
        catch (FileWorkspaceException ex) { _notice = ErrorText(ex.Code); RefreshControls(); }
    }

    private void Selection_Changed(object sender, SelectionChangedEventArgs e) => RefreshControls();

    private async void UploadSelected_Click(object sender, RoutedEventArgs e) =>
        await EnqueueUploadsAsync(LocalFiles.SelectedItems.OfType<FileTransferEntryRow>()
            .Select(row => Path.Combine(_localPath, row.Name)).ToArray());

    private void DownloadSelected_Click(object sender, RoutedEventArgs e)
    {
        if (!CanDownload || _queue == null || _remote == null) return;
        var files = RemoteFiles.SelectedItems.OfType<FileTransferEntryRow>().Where(row => !row.Entry.Directory)
            .Select(row => (row.Name, WithinRemote(row.Name), _localPath, Path.Combine(_localPath, row.Name),
                row.Entry.Size)).ToArray();
        _queue.Enqueue(false, files);
        RefreshQueue();
    }

    private void Remote_DragOver(object sender, DragEventArgs e)
    {
        bool allowed = CanUpload && !_readingFiles && e.DataView.Contains(StandardDataFormats.StorageItems);
        e.AcceptedOperation = allowed ? DataPackageOperation.Copy : DataPackageOperation.None;
        DropHighlight.Visibility = allowed ? Visibility.Visible : Visibility.Collapsed;
        if (allowed && _remote != null)
            e.DragUIOverride.Caption = LocalizationService.Format("FileTransfer_UploadToFmt", _remote.Path);
        e.Handled = true;
    }

    private void Remote_DragLeave(object sender, DragEventArgs e) => DropHighlight.Visibility = Visibility.Collapsed;

    private async void Remote_Drop(object sender, DragEventArgs e)
    {
        DropHighlight.Visibility = Visibility.Collapsed;
        if (!CanUpload || !e.DataView.Contains(StandardDataFormats.StorageItems)) return;
        e.Handled = true;
        var deferral = e.GetDeferral();
        string path = _remote!.Path;
        try
        {
            var items = await e.DataView.GetStorageItemsAsync();
            await EnqueueUploadsAsync(items.Select(item => item.Path).ToArray(), path);
        }
        catch (Exception)
        {
            _notice = LocalizationService.GetString("FileTransfer_DroppedFilesReadFailed");
            RefreshControls();
        }
        finally { deferral.Complete(); }
    }

    private async void ChooseFiles_Click(object sender, RoutedEventArgs e)
    {
        if (!CanUpload || _window is not { } window) return;
        string path = _remote!.Path;
        try
        {
            var picker = new Microsoft.Windows.Storage.Pickers.FileOpenPicker(window.AppWindow.Id);
            picker.FileTypeFilter.Add("*");
            var files = await picker.PickMultipleFilesAsync();
            if (files != null) await EnqueueUploadsAsync(files.Select(file => file.Path).ToArray(), path);
        }
        catch (Exception)
        {
            _notice = LocalizationService.GetString("FileTransfer_FilePickerFailed");
            RefreshControls();
        }
    }

    private async Task EnqueueUploadsAsync(string[] paths, string? destination = null)
    {
        if (!CanUpload || _readingFiles || paths.Length == 0 || _queue is not { } queue || _pageLifetime == null) return;
        var token = _pageLifetime.Token;
        destination ??= _remote!.Path;
        _readingFiles = true;
        _notice = null;
        RefreshControls();
        try
        {
            var skipped = new List<(string Source, string Reason)>();
            var files = await Task.Run(() => CollectFiles(paths, destination, token, skipped), token);
            if (token.IsCancellationRequested || !ReferenceEquals(queue, _queue)) return;
            if (files.Count == 0 && skipped.Count == 0)
                _notice = LocalizationService.GetString("FileTransfer_NoTransferableFiles");
            else
                queue.Enqueue(true, files, skipped);
            RefreshQueue();
        }
        catch (OperationCanceledException) { }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ArgumentException)
        {
            _notice = LocalizationService.GetString("FileTransfer_SelectedFilesReadFailed");
        }
        finally
        {
            _readingFiles = false;
            if (!token.IsCancellationRequested) RefreshControls();
        }
    }

    private static List<(string Name, string Source, string Target, string DisplayTarget, long Size)> CollectFiles(
        string[] paths, string destination, CancellationToken token, List<(string Source, string Reason)> skipped)
    {
        var result = new List<(string, string, string, string, long)>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var pending = new Stack<(string Source, string Parent)>();
        foreach (var path in paths.Reverse())
            if (!string.IsNullOrWhiteSpace(path)) pending.Push((path, destination));

        while (pending.TryPop(out var item))
        {
            token.ThrowIfCancellationRequested();
            var source = Path.GetFullPath(item.Source);
            var name = Path.GetFileName(source.TrimEnd(Path.DirectorySeparatorChar));
            if (!seen.Add(source)) continue;
            if (!FileWorkspace.IsPortableName(name))
            {
                skipped.Add((source, "invalidName"));
                continue;
            }
            var attributes = File.GetAttributes(source);
            if ((attributes & (FileAttributes.ReparsePoint | FileAttributes.Device)) != 0)
            {
                skipped.Add((source, "unsupportedItem"));
                continue;
            }
            string target = JoinRemote(item.Parent, name);
            if ((attributes & FileAttributes.Directory) != 0)
            {
                int before = pending.Count;
                foreach (var child in Directory.EnumerateFileSystemEntries(source))
                    pending.Push((child, target));
                if (pending.Count == before) skipped.Add((source, "emptyFolder"));
                continue;
            }
            result.Add((name, source, target, target, new FileInfo(source).Length));
        }
        return result;
    }

    private string WithinRemote(string name) => JoinRemote(_remote!.Path, name);
    private static string JoinRemote(string directory, string name) => $"{directory.TrimEnd('/')}/{name}";

    private async Task LoadLocalVolumesAsync(CancellationToken cancellation)
    {
        try
        {
            var volumes = await Task.Run(FileWorkspace.GetLocalVolumes, cancellation);
            if (!cancellation.IsCancellationRequested) PresentVolumes(LocalVolumes, volumes, ReadLocalAsync);
        }
        catch (OperationCanceledException) { }
        catch (IOException) { }
    }

    private async Task LoadRemoteVolumesAsync(FileWorkspace workspace, CancellationToken cancellation)
    {
        try
        {
            var volumes = await workspace.ListRemoteVolumesAsync(cancellation);
            if (!cancellation.IsCancellationRequested && ReferenceEquals(workspace, _workspace))
            {
                PresentVolumes(RemoteVolumes, volumes, path => ReadRemoteAsync(path, 0));
                RefreshControls();
            }
        }
        catch (OperationCanceledException) { }
        catch (FileWorkspaceException) { }
    }

    private static void PresentVolumes(StackPanel strip, IReadOnlyList<WorkspaceVolume> volumes,
        Func<string, Task> open)
    {
        strip.Children.Clear();
        foreach (var volume in volumes)
        {
            var tab = new Button { Content = volume.Label, Padding = new Thickness(9, 4, 9, 4) };
            ToolTipService.SetToolTip(tab, volume.Path);
            tab.Click += async (_, _) => await open(volume.Path);
            strip.Children.Add(tab);
        }
    }

    private async void Path_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (sender is not TextBox field) return;
        bool local = ReferenceEquals(field, LocalPath);
        if (e.Key == Windows.System.VirtualKey.Escape ||
            (e.Key == Windows.System.VirtualKey.Enter && string.IsNullOrWhiteSpace(field.Text)))
        {
            field.Text = local ? _localPath : _remote?.Path ?? "";
            e.Handled = true;
            return;
        }
        if (e.Key != Windows.System.VirtualKey.Enter) return;
        e.Handled = true;
        string path = field.Text.Trim();
        if (local) await ReadLocalAsync(path);
        else await ReadRemoteAsync(path, 0);
    }
}
