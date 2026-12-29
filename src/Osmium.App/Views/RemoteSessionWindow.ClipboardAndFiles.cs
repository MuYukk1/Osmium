using System.Runtime.InteropServices;
using Microsoft.UI.Xaml;
using Osmium.App.Services;
using Osmium.Core.Interop;
using Osmium.Core.Models;
using Osmium.Core.Network;
using Osmium.Core.Services;

namespace Osmium.App.Views;

public sealed partial class RemoteSessionWindow : Window
{
    private const uint WmClipboardUpdate = 0x031D;

    private OsmiumAuxDataDelegate? _auxDataDel;
    private AuxTransferChannel? _auxChannel;
    private PortMappingClient? _portMapping;
    private ShellAssistanceWindow? _shellAssistance;
    private int _uploadRoute;
    internal string MappingDeviceId => _launchArgs.TargetDeviceId;
    internal string MappingDeviceName => string.IsNullOrEmpty(_launchArgs.TargetDeviceName)
        ? _launchArgs.HostName
        : _launchArgs.TargetDeviceName;
    internal bool TransferSessionReady => !IsViewOnly && !_isClosed && !_remoteSessionEnded && _clientHandle != IntPtr.Zero;
    internal PortMappingClient? PortMapping => TransferSessionReady && !_launchArgs.IsLan ? _portMapping : null;
    private PortMappingClient? ShellMapping => TransferSessionReady ? _portMapping : null;
    internal bool IsDirectTransferRoute => TransferSessionReady && Volatile.Read(ref _uploadRoute) is >= 1 and <= 3;
    private bool _clipboardListenerRegistered;

    private volatile bool _sharedClipboardEnabled;
    private volatile bool _lanClipboardDenied;
    private volatile bool _fileTransferEnabled;
    private volatile bool _hostAllowsFileTransfer = true;
    private volatile bool _hasHostFilePolicy;

    private WindowsClipboardSync? _clipboardSync;
    private string _latestTransferStatusText = string.Empty;
    private AuxFeatureConfig? _lastSentFeatureConfig;

    private bool SessionClipboardAllowed =>
        !IsViewOnly && !_lanClipboardDenied && App.Engine.SettingsService.SessionClipboardAllowed;

    private bool ShareClipboard => SessionClipboardAllowed && _sharedClipboardEnabled;
    private bool ShareClipboardFiles => SessionClipboardAllowed && _fileTransferEnabled;

    private void InitializeClipboardAndTransferDefaults()
    {
        var s = App.Engine.SettingsService.Settings;
        _sharedClipboardEnabled = _savedProfile?.SharedClipboard ?? s.EnableSharedClipboard;
        _fileTransferEnabled = _savedProfile?.FileTransfer ?? s.EnableFileTransfer;

        App.Engine.SettingsService.SessionClipboardPolicyChanged -= OnSessionClipboardPolicyChanged;
        App.Engine.SettingsService.SessionClipboardPolicyChanged += OnSessionClipboardPolicyChanged;
        RefreshSessionClipboardControls();
    }

    private void RefreshSessionClipboardControls()
    {
        SharedClipboardMenuItem.IsEnabled = FileTransferMenuItem.IsEnabled = SessionClipboardAllowed;
        SharedClipboardMenuItem.IsChecked = ShareClipboard;
        FileTransferMenuItem.IsChecked = ShareClipboardFiles;
        ClipboardStatus.SetSyncEnabled(ShareClipboard, _auxChannel?.HostAllowsClipboard);
        UpdateTransferStatusHintUi();
    }

    private void OnSessionClipboardPolicyChanged()
    {
        if (_isClosed || _remoteSessionEnded) return;
        if (!DispatcherQueue.HasThreadAccess)
        {
            DispatcherQueue.TryEnqueue(OnSessionClipboardPolicyChanged);
            return;
        }
        bool allowed = SessionClipboardAllowed;
        Volatile.Read(ref _auxChannel)?.RefreshClipboardPolicy(allowed);
        SendAuxFeatureConfig();
        if (!allowed) ClearFileTransferStatus();
        RefreshSessionClipboardControls();
    }

    private void AttachClipboardListener()
    {
        if (_hwnd == IntPtr.Zero || _clipboardListenerRegistered) return;
        try
        {
            _clipboardListenerRegistered = AddClipboardFormatListener(_hwnd);
        }
        catch
        {
            _clipboardListenerRegistered = false;
        }
    }

    private void DetachClipboardListener()
    {
        if (_hwnd == IntPtr.Zero || !_clipboardListenerRegistered) return;
        try
        {
            RemoveClipboardFormatListener(_hwnd);
        }
        catch
        {
        }

        _clipboardListenerRegistered = false;
    }

    private void SetupAuxTransferChannel()
    {
        DisposeAuxTransferChannel();
        _hasHostFilePolicy = false;
        _hostAllowsFileTransfer = true;
        _lastSentFeatureConfig = null;
        ClipboardStatus.SetSyncEnabled(ShareClipboard);
        Volatile.Write(ref _uploadRoute, _launchArgs.TransportRoute);
        _ = Task.Run(() => WindowsClipboardHelper.CleanupOldStagingDirs(TimeSpan.FromHours(6)));

        var channel = new AuxTransferChannel(
            isController: true,
            sendRaw: (data, len) =>
            {
                IntPtr h = Volatile.Read(ref _clientHandle);
                if (h == IntPtr.Zero || _isClosed || _remoteSessionEnded) return false;
                return NativeMethods.Osmium_ClientSendAuxData(h, data, len) != 0;
            },
            log: App.Engine.Logging,
            reliableUnderlyingTransport: _launchArgs.TransportRoute == 4 || _launchArgs.KcpEnabled);

        _auxDataDel = (dataPtr, length) =>
        {
            if (dataPtr == IntPtr.Zero || length <= 0 || _isClosed || _remoteSessionEnded) return;
            var ch = Volatile.Read(ref _auxChannel);
            if (ch == null) return;
            byte[] copy = new byte[length];
            Marshal.Copy(dataPtr, copy, 0, length);
            ch.HandleIncomingPacket(copy);
        };
        channel.ValidateIncomingTransfer = (type, totalBytes) =>
        {
            if (_launchArgs.IsLan) return AuxTransferRejectReason.Disabled;
            if (type == AuxTransferType.DesktopWallpaper)
            {
                return totalBytes is > 0 and <= DeviceWallpaperStore.MaxWallpaperBytes
                    ? AuxTransferRejectReason.None
                    : AuxTransferRejectReason.TooLarge;
            }

            var s = App.Engine.SettingsService.Settings;
            if (type != AuxTransferType.FileBatch) return AuxTransferRejectReason.Disabled;
            if (!ShareClipboardFiles) return AuxTransferRejectReason.Disabled;

            if (s.FileTransferDirection != FileTransferDirection.Bidirectional &&
                s.FileTransferDirection != FileTransferDirection.HostToControllerOnly)
            {
                return AuxTransferRejectReason.DirectionNotAllowed;
            }

            long maxBytes = (long)Math.Clamp(s.FileTransferMaxSizeMb, 1, 4096) * 1024 * 1024 + 4L * 1024 * 1024;
            return totalBytes <= maxBytes ? AuxTransferRejectReason.None : AuxTransferRejectReason.TooLarge;
        };

        var clipboard = new WindowsClipboardSync(channel,
            isActive: () => !_isClosed && !_remoteSessionEnded && _clientHandle != IntPtr.Zero &&
                            (!_launchArgs.IsLan || _sessionMutuallyEstablished),
            canShare: () => ShareClipboard && channel.HostAllowsClipboard != false,
            imagesEnabled: () => App.Engine.SettingsService.Settings.SharedClipboardSyncImages,
            maxBytes: () => (long)Math.Clamp(App.Engine.SettingsService.Settings.SharedClipboardMaxSizeMb, 1, 64) * 1024 * 1024);

        channel.ClipboardChanged += update => DispatcherQueue.TryEnqueue(() =>
        {
            if (_isClosed || _remoteSessionEnded || !ShareClipboard ||
                !ReferenceEquals(Volatile.Read(ref _auxChannel), channel)) return;
            if (update is ClipboardUpdate.HostPermissionChanged)
                ClipboardStatus.SetSyncEnabled(ShareClipboard, channel.HostAllowsClipboard);
            else ClipboardStatus.Apply(update);
        });
        clipboard.Bind(action => App.CurrentApp?.DispatchClipboardAsync(action) ?? Task.FromResult(false));

        channel.DesktopWallpaperReceived += wallpaperBytes =>
        {
            if (_isClosed || _remoteSessionEnded) return;
            string targetId = _launchArgs.TargetDeviceId;
            if (string.IsNullOrWhiteSpace(targetId) || wallpaperBytes == null || wallpaperBytes.Length == 0) return;

            _ = Task.Run(() =>
            {
                string? savedPath = App.Engine.DeviceWallpapers.SaveWallpaper(targetId, wallpaperBytes);
                if (!string.IsNullOrEmpty(savedPath))
                {
                    App.Engine.Logging.Info(
                        $"Client cached remote desktop wallpaper for {targetId} ({wallpaperBytes.Length} bytes)");
                }
            });
        };

        channel.HostFileTransferPolicyReceived += hostAllows =>
        {
            bool prev = _hostAllowsFileTransfer;
            bool hadBefore = _hasHostFilePolicy;
            _hostAllowsFileTransfer = hostAllows;
            _hasHostFilePolicy = true;

            DispatcherQueue.TryEnqueue(() =>
            {
                if (_isClosed) return;
                UpdateTransferStatusHintUi();
                if (ShareClipboard && (!hadBefore || hostAllows != prev))
                    clipboard.Check(refreshFiles: true);
                if (!hostAllows && ShareClipboardFiles && (!hadBefore || prev))
                {
                    ShowTopToast(LocalizationService.GetString("Session_ToastHostFileTransferDisabled"));
                }
            });
        };

        channel.TransferProgressChanged += OnAuxTransferProgressChanged;

        if (_launchArgs.Encrypted)
        {
            _portMapping = new PortMappingClient(channel);
        }
        Volatile.Write(ref _clipboardSync, clipboard);
        Volatile.Write(ref _auxChannel, channel);
    }

    private void ApplyLanClipboardPermissions(HostSessionStatusDto status)
    {
        if (!_launchArgs.IsLan || IsViewOnly || _lanClipboardDenied ||
            (status.InputAllowed != false && status.Keyboard?.InputAllowed != false)) return;
        _lanClipboardDenied = true;
        Volatile.Read(ref _auxChannel)?.RefreshClipboardPolicy(false);
        MenuSubClipboardTransfer.Visibility = Visibility.Collapsed;
        ClipboardStatus.SetIndicatorEnabled(false);
        SendAuxFeatureConfig();
        Volatile.Read(ref _clipboardSync)?.Check();
    }

    private void StartAuxTransferAfterSessionReady()
    {
        SendAuxFeatureConfig();

        if (ShareClipboard)
        {
            Volatile.Read(ref _clipboardSync)?.Check();
        }
    }

    private void DisposeAuxTransferChannel()
    {
        var shell = Interlocked.Exchange(ref _shellAssistance, null);
        if (shell != null)
        {
            if (DispatcherQueue.HasThreadAccess) shell.Close();
            else DispatcherQueue.TryEnqueue(shell.Close);
        }
        Interlocked.Exchange(ref _portMapping, null)?.Dispose();
        Interlocked.Exchange(ref _clipboardSync, null)?.Stop();
        var ch = Interlocked.Exchange(ref _auxChannel, null);
        if (ch != null)
        {
            ch.TransferProgressChanged -= OnAuxTransferProgressChanged;
            ch.Dispose();
            if (DispatcherQueue.HasThreadAccess)
            {
                ClipboardStatus.Reset();
            }
            else
            {
                DispatcherQueue.TryEnqueue(() =>
                {
                    if (Volatile.Read(ref _auxChannel) == null) ClipboardStatus.Reset();
                });
            }
        }
    }

    private void OpenShellAssistance_Click(object sender, RoutedEventArgs args) => OpenTerminalManager(0);

    private void OpenTerminalManager(uint resume)
    {
        if (ShellMapping is not { } mapping) return;
        if (_shellAssistance is { } open)
        {
            open.Activate();
            return;
        }
        var window = new ShellAssistanceWindow(mapping, _launchArgs.TargetDeviceId, resume);
        _shellAssistance = window;
        window.SystemTerminalOpened += () =>
        {
            if (_isClosed || _remoteSessionEnded || _shellAssistance != window) return;
            bool focus = !_hiddenByBossKey && IsShellWindowForeground();
            window.Close();
            if (focus && AppWindow.IsVisible) Activate();
        };
        window.Closed += (_, _) => Interlocked.CompareExchange(ref _shellAssistance, null, window);
        window.Activate();
    }

    private void SendAuxFeatureConfig(bool force = true)
    {
        if (_launchArgs.IsLan && !_sessionMutuallyEstablished) return;
        var ch = Volatile.Read(ref _auxChannel);
        if (ch == null || _isClosed || _remoteSessionEnded) return;

        var s = App.Engine.SettingsService.Settings;
        var cfg = new AuxFeatureConfig(
            SharedClipboardEnabled: ShareClipboard,
            FileTransferEnabled: ShareClipboardFiles,
            FileTransferDirection: s.FileTransferDirection,
            MaxFileTransferMb: Math.Clamp(s.FileTransferMaxSizeMb, 1, 4096),
            MaxClipboardMb: Math.Clamp(s.SharedClipboardMaxSizeMb, 1, 64));

        if (!force && Equals(_lastSentFeatureConfig, cfg)) return;
        _lastSentFeatureConfig = cfg;
        ch.SendFeatureConfig(cfg);
    }

    private void ShowClipboardStatusMenuItem_Click(object sender, RoutedEventArgs e) =>
        ClipboardStatus.SetIndicatorEnabled(ShowClipboardStatusMenuItem.IsChecked);

    private void SharedClipboardMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (_isUpdatingUi || !SessionClipboardAllowed) return;
        _sharedClipboardEnabled = SharedClipboardMenuItem.IsChecked;
        ClipboardStatus.SetSyncEnabled(ShareClipboard, _auxChannel?.HostAllowsClipboard);

        UpdateSessionProfileOverride(p => p.SharedClipboard = _sharedClipboardEnabled);

        SendAuxFeatureConfig();
        UpdateTransferStatusHintUi();

        Volatile.Read(ref _clipboardSync)?.Check(refresh: true, refreshFiles: true);
    }

    private void FileTransferMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (_isUpdatingUi || !SessionClipboardAllowed) return;
        _fileTransferEnabled = FileTransferMenuItem.IsChecked;
        UpdateSessionProfileOverride(p => p.FileTransfer = _fileTransferEnabled);

        SendAuxFeatureConfig();
        UpdateTransferStatusHintUi();

        if (_fileTransferEnabled)
        {
            ShowTopToast(LocalizationService.GetString(FilePasteRestriction ?? "Session_ToastFileTransferOn"));
        }
        else
        {
            var channel = Volatile.Read(ref _auxChannel);
            channel?.CancelAllFileTransfers();
            _latestTransferStatusText = string.Empty;
            UpdateTransferStatusHintUi();
            ShowTopToast(LocalizationService.GetString("Session_ToastFileTransferOff"));
        }
    }

    private void OnLocalClipboardUpdated()
    {
        if (_isClosed || _remoteSessionEnded) return;
        if (!ShareClipboard) return;
        Volatile.Read(ref _clipboardSync)?.Check();
    }

    internal bool OwnsClipboardWindow(IntPtr window) => _hwnd != IntPtr.Zero &&
        (window == _hwnd || GetAncestor(window, GaRoot) == _hwnd || GetAncestor(window, GaRootOwner) == _hwnd);

    private void OnSessionWindowActivatedForClipboard()
    {
        if (_isClosed || _remoteSessionEnded || IsViewOnly) return;

        SendAuxFeatureConfig(force: false);

        if (ShareClipboard)
        {
            Volatile.Read(ref _clipboardSync)?.Check();
        }
    }


    private void OnAuxTransferProgressChanged(AuxTransferProgress p)
    {
        if (_isClosed || _remoteSessionEnded || p.TransferType != AuxTransferType.FileBatch) return;

        DispatcherQueue.TryEnqueue(() =>
        {
            if (_isClosed || _remoteSessionEnded || !ShareClipboardFiles) return;

            int pct = p.TotalBytes > 0
                ? Math.Clamp((int)Math.Round(p.TransferredBytes * 100.0 / p.TotalBytes), 0, 100)
                : 100;
            string name = string.IsNullOrWhiteSpace(p.SummaryName) ? $"{p.ItemCount}" : p.SummaryName;

            switch (p.State)
            {
                case AuxTransferState.Started:
                case AuxTransferState.Progress:
                    string status = p.IsOutgoing
                        ? LocalizationService.Format("Session_FileSendingFmt", name, pct)
                        : LocalizationService.Format("Session_FileReceivingFmt", name, pct);
                    if (status == _latestTransferStatusText) return;
                    _latestTransferStatusText = status;
                    ShowTopToast(status, persistent: true);
                    break;

                case AuxTransferState.Completed:
                    _latestTransferStatusText = string.Empty;
                    ShowTopToast(p.IsOutgoing
                        ? LocalizationService.Format("Session_FileSentFmt", p.ItemCount)
                        : LocalizationService.Format(p.ReadyToPaste
                            ? "Session_FileReceivedReadyFmt"
                            : "Session_FileReceivedFmt", p.ItemCount));
                    break;

                case AuxTransferState.Rejected:
                    ClearFileTransferStatus();
                    if (p.RejectReason == AuxTransferRejectReason.TooLarge)
                    {
                        int maxMb = Math.Clamp(App.Engine.SettingsService.Settings.FileTransferMaxSizeMb, 1, 4096);
                        ShowTopToast(LocalizationService.Format("Session_ToastFileTooLargeFmt", maxMb));
                    }
                    else if (p.RejectReason == AuxTransferRejectReason.Disabled)
                    {
                        ShowTopToast(LocalizationService.GetString("Session_ToastHostFileTransferDisabled"));
                    }
                    else if (p.RejectReason == AuxTransferRejectReason.DirectionNotAllowed)
                    {
                        ShowTopToast(LocalizationService.GetString("Session_ToastFileDirectionBlocked"));
                    }

                    break;

                case AuxTransferState.Failed:
                    _latestTransferStatusText = string.Empty;
                    ShowTopToast(LocalizationService.GetString("Session_ToastFileTransferFailed"));
                    break;

                case AuxTransferState.Cancelled:
                    ClearFileTransferStatus();
                    break;
            }

            UpdateTransferStatusHintUi();
        });
    }

    private void ClearFileTransferStatus()
    {
        if (_latestTransferStatusText.Length > 0 && TopToastText.Text == _latestTransferStatusText)
            HideTopToastAnimated();
        _latestTransferStatusText = string.Empty;
    }

    private string? FilePasteRestriction =>
        _hasHostFilePolicy && !_hostAllowsFileTransfer ? "Session_ToastHostFileTransferDisabled" :
        !_sharedClipboardEnabled ? "Session_ClipboardFileNeedsSharing" : null;

    private void UpdateTransferStatusHintUi()
    {
        if (TransferStatusMenuItem == null) return;

        if (!SessionClipboardAllowed)
        {
            TransferStatusMenuItem.Text = LocalizationService.GetString("Session_ClipboardDisabledBySettings");
            TransferStatusMenuItem.Visibility = Visibility.Visible;
        }
        else if (!string.IsNullOrEmpty(_latestTransferStatusText))
        {
            TransferStatusMenuItem.Text = _latestTransferStatusText;
            TransferStatusMenuItem.Visibility = Visibility.Visible;
        }
        else if (_fileTransferEnabled && FilePasteRestriction is { } restriction)
        {
            TransferStatusMenuItem.Text = LocalizationService.GetString(restriction);
            TransferStatusMenuItem.Visibility = Visibility.Visible;
        }
        else
        {
            TransferStatusMenuItem.Text = string.Empty;
            TransferStatusMenuItem.Visibility = Visibility.Collapsed;
        }
    }
}
