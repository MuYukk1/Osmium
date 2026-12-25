using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Navigation;
using Osmium.App.Services;
using Osmium.Core.Services;
using Windows.ApplicationModel.DataTransfer;
using Windows.UI;

namespace Osmium.App.Views;

public sealed class VirtualLanPeerCard
{
    private static readonly SolidColorBrush DirectBg = new(Color.FromArgb(32, 16, 185, 129));
    private static readonly SolidColorBrush DirectFg = new(Color.FromArgb(255, 16, 163, 117));
    private static readonly SolidColorBrush RelayBg = new(Color.FromArgb(32, 245, 158, 11));
    private static readonly SolidColorBrush RelayFg = new(Color.FromArgb(255, 217, 119, 6));
    private static readonly SolidColorBrush LocalBg = new(Color.FromArgb(32, 59, 130, 246));
    private static readonly SolidColorBrush LocalFg = new(Color.FromArgb(255, 59, 130, 246));

    public VirtualLanPeerCard(VirtualLanPeerInfo peer, bool busy)
    {
        Hostname = peer.Hostname;
        Ipv4 = peer.Ipv4;
        Icon = peer.IsLocal ? "\uE7F4" : "\uE968";
        HasIpVisibility = string.IsNullOrWhiteSpace(peer.Ipv4) ? Visibility.Collapsed : Visibility.Visible;
        CanRemoteVisibility = !peer.IsLocal && !string.IsNullOrWhiteSpace(peer.Ipv4)
            ? Visibility.Visible
            : Visibility.Collapsed;
        CanRemote = !busy && !peer.IsLocal && !string.IsNullOrWhiteSpace(peer.Ipv4);
        CopyIpLabel = LocalizationService.GetString("VLan_CopyIp");
        RemoteControlLabel = LocalizationService.GetString("VLan_RemoteControl");

        if (peer.IsLocal)
        {
            BadgeText = LocalizationService.GetString("VLan_BadgeLocal");
            BadgeBackground = LocalBg;
            BadgeForeground = LocalFg;
            Details = string.IsNullOrWhiteSpace(peer.Ipv4)
                ? LocalizationService.GetString("VLan_AssigningIp")
                : $"{peer.Ipv4} · NAT: {(string.IsNullOrWhiteSpace(peer.NatType) ? "-" : peer.NatType)}";
        }
        else if (peer.IsDirectP2p)
        {
            BadgeText = LocalizationService.GetString("VLan_BadgeP2p");
            BadgeBackground = DirectBg;
            BadgeForeground = DirectFg;
            string lat = peer.LatencyMs.HasValue ? $"{peer.LatencyMs.Value:0.0} ms" : "-";
            string proto = string.IsNullOrWhiteSpace(peer.TunnelProto) ? "udp" : peer.TunnelProto.ToUpperInvariant();
            Details = $"{peer.Ipv4} · {lat} · {LocalizationService.GetString("VLan_Loss")}: {peer.LossRate} · {proto}";
        }
        else
        {
            BadgeText = string.IsNullOrWhiteSpace(peer.Cost)
                ? LocalizationService.GetString("VLan_BadgeConnecting")
                : peer.Cost;
            BadgeBackground = RelayBg;
            BadgeForeground = RelayFg;
            string lat = peer.LatencyMs.HasValue ? $"{peer.LatencyMs.Value:0.0} ms" : "-";
            Details = $"{peer.Ipv4} · {lat} · {LocalizationService.GetString("VLan_Loss")}: {peer.LossRate}";
        }
    }

    public string Hostname { get; }
    public string Ipv4 { get; }
    public string Icon { get; }
    public string BadgeText { get; }
    public Brush BadgeBackground { get; }
    public Brush BadgeForeground { get; }
    public string Details { get; }
    public string CopyIpLabel { get; }
    public string RemoteControlLabel { get; }
    public Visibility HasIpVisibility { get; }
    public Visibility CanRemoteVisibility { get; }
    public bool CanRemote { get; }
}

public sealed partial class VirtualLanPage : Page
{
    private EasyTierService EasyTier => App.Engine.EasyTier;
    private bool _active;
    private bool _loading;
    private bool _probingPeer;
    private CancellationTokenSource? _opCts;

    public VirtualLanPage()
    {
        InitializeComponent();
    }

    protected override void OnNavigatedTo(NavigationEventArgs e)
    {
        base.OnNavigatedTo(e);
        _active = true;
        _loading = true;
        var s = App.Engine.SettingsService.Settings;
        P2pOnlySwitch.IsOn = s.VirtualLanP2pOnly;
        UdpBroadcastSwitch.IsOn = s.VirtualLanUdpBroadcast;
        BootstrapNodesBox.Text = s.VirtualLanBootstrapNodes;
        var snap = EasyTier.GetSnapshot();
        if (!string.IsNullOrWhiteSpace(snap.RoomCode))
        {
            RoomCodeBox.Text = snap.RoomCode;
        }
        else if (s.RecentVirtualLanRooms.Count > 0 && string.IsNullOrWhiteSpace(RoomCodeBox.Text))
        {
            RoomCodeBox.Text = s.RecentVirtualLanRooms[0].RoomCode;
        }
        _loading = false;

        EasyTier.StateChanged += OnEasyTierStateChanged;
        LocalizationService.LanguageChanged += OnLanguageChanged;
        ApplyLocalization();
        RenderSnapshot(snap);
    }

    protected override void OnNavigatedFrom(NavigationEventArgs e)
    {
        _active = false;
        _opCts?.Cancel();
        _opCts?.Dispose();
        _opCts = null;
        EasyTier.StateChanged -= OnEasyTierStateChanged;
        LocalizationService.LanguageChanged -= OnLanguageChanged;
        base.OnNavigatedFrom(e);
    }

    private void OnLanguageChanged() => DispatcherQueue.TryEnqueue(() =>
    {
        if (!_active) return;
        ApplyLocalization();
        RenderSnapshot(EasyTier.GetSnapshot());
    });

    private void OnEasyTierStateChanged(VirtualLanSnapshot snap) => DispatcherQueue.TryEnqueue(() =>
    {
        if (!_active) return;
        RenderSnapshot(snap);
    });

    private void ApplyLocalization()
    {
        PageTitle.Text = LocalizationService.GetString("VLan_Title");
        PageSubtitle.Text = LocalizationService.GetString("VLan_Subtitle");
        RoomCodeBox.Header = LocalizationService.GetString("VLan_RoomCodeHeader");
        RoomCodeBox.PlaceholderText = LocalizationService.GetString("VLan_RoomCodePlaceholder");
        GenerateCodeButton.Content = LocalizationService.GetString("VLan_GenerateCode");
        CopyCodeButton.Content = LocalizationService.GetString("VLan_CopyCode");
        LocalIpLabel.Text = LocalizationService.GetString("VLan_LocalIpLabel");
        CopyLocalIpButton.Content = LocalizationService.GetString("VLan_CopyIp");
        P2pOnlySwitch.Header = LocalizationService.GetString("VLan_P2pOnlyHeader");
        P2pOnlySwitch.OnContent = LocalizationService.GetString("VLan_P2pOnlyOn");
        P2pOnlySwitch.OffContent = LocalizationService.GetString("VLan_P2pOnlyOff");
        UdpBroadcastSwitch.Header = LocalizationService.GetString("VLan_UdpBroadcastHeader");
        UdpBroadcastSwitch.OnContent = LocalizationService.GetString("VLan_Enabled");
        UdpBroadcastSwitch.OffContent = LocalizationService.GetString("VLan_Disabled");
        AdvancedNodesExpander.Header = LocalizationService.GetString("VLan_AdvancedNodesHeader");
        BootstrapNodesHint.Text = LocalizationService.GetString("VLan_BootstrapNodesHint");
        BootstrapNodesBox.PlaceholderText = string.Join("\n", EasyTierService.DefaultPublicBootstrapNodes);
        RecentRoomsTitle.Text = LocalizationService.GetString("VLan_RecentRooms");
        PeersSectionTitle.Text = LocalizationService.GetString("VLan_PeersTitle");
        PeersEmptyText.Text = LocalizationService.GetString("VLan_PeersEmpty");
    }

    private void RenderSnapshot(VirtualLanSnapshot snap)
    {
        bool busy = snap.State is EasyTierRoomState.Downloading or EasyTierRoomState.Starting;
        bool running = snap.State == EasyTierRoomState.Running;

        RoomProgressRing.IsActive = busy;
        RoomProgressRing.Visibility = busy ? Visibility.Visible : Visibility.Collapsed;
        RoomCodeBox.IsEnabled = !busy && !running;
        GenerateCodeButton.IsEnabled = !busy && !running;
        P2pOnlySwitch.IsEnabled = !busy && !running;
        UdpBroadcastSwitch.IsEnabled = !busy && !running;
        BootstrapNodesBox.IsEnabled = !busy && !running;

        JoinLeaveButton.IsEnabled = !busy;
        JoinLeaveButton.Content = LocalizationService.GetString(running ? "VLan_LeaveRoom" : "VLan_JoinRoom");

        RoomStatusText.Text = snap.State switch
        {
            EasyTierRoomState.Downloading => LocalizationService.GetString("VLan_StatusDownloading"),
            EasyTierRoomState.Starting => LocalizationService.GetString("VLan_StatusStarting"),
            EasyTierRoomState.Running => LocalizationService.Format("VLan_StatusRunningFmt",
                snap.Peers.Count(p => !p.IsLocal)),
            EasyTierRoomState.Error => snap.ErrorMessage,
            _ => snap.HasBinaries
                ? LocalizationService.GetString("VLan_StatusReady")
                : LocalizationService.GetString("VLan_StatusNeedDownload")
        };

        if (!string.IsNullOrWhiteSpace(snap.ErrorMessage))
        {
            StatusInfoBar.Severity = InfoBarSeverity.Error;
            StatusInfoBar.Message = snap.ErrorMessage;
            StatusInfoBar.IsOpen = true;
        }

        if (running && !string.IsNullOrWhiteSpace(snap.LocalIpv4))
        {
            LocalIpBanner.Visibility = Visibility.Visible;
            LocalIpValue.Text = snap.LocalIpv4;
        }
        else
        {
            LocalIpBanner.Visibility = Visibility.Collapsed;
        }

        var cards = snap.Peers.Select(p => new VirtualLanPeerCard(p, _probingPeer)).ToArray();
        PeersList.ItemsSource = cards;
        PeersEmptyText.Visibility = cards.Length == 0 ? Visibility.Visible : Visibility.Collapsed;

        RenderRecentRooms(!busy && !running);
    }

    private void RenderRecentRooms(bool enabled)
    {
        RecentRoomsButtons.Children.Clear();
        var recent = App.Engine.SettingsService.Settings.RecentVirtualLanRooms;
        if (recent == null || recent.Count == 0)
        {
            RecentRoomsPanel.Visibility = Visibility.Collapsed;
            return;
        }

        RecentRoomsPanel.Visibility = Visibility.Visible;
        foreach (var room in recent.Take(5))
        {
            var btn = new Button
            {
                Content = room.RoomCode,
                Tag = room.RoomCode,
                IsEnabled = enabled
            };
            btn.Click += (_, _) => RoomCodeBox.Text = room.RoomCode;
            RecentRoomsButtons.Children.Add(btn);
        }
    }

    private void GenerateCodeButton_Click(object sender, RoutedEventArgs e)
    {
        RoomCodeBox.Text = EasyTierService.GenerateRoomCode();
    }

    private void CopyCodeButton_Click(object sender, RoutedEventArgs e)
    {
        string code = EasyTierService.NormalizeRoomCode(RoomCodeBox.Text);
        if (string.IsNullOrEmpty(code)) return;
        CopyToClipboard(code);
        ShowNotice(InfoBarSeverity.Success, LocalizationService.Format("VLan_CopiedFmt", code));
    }

    private void CopyLocalIpButton_Click(object sender, RoutedEventArgs e)
    {
        string ip = LocalIpValue.Text;
        if (string.IsNullOrWhiteSpace(ip)) return;
        CopyToClipboard(ip);
        ShowNotice(InfoBarSeverity.Success, LocalizationService.Format("VLan_CopiedFmt", ip));
    }

    private void CopyPeerIp_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button { Tag: string ip } && !string.IsNullOrWhiteSpace(ip))
        {
            CopyToClipboard(ip);
            ShowNotice(InfoBarSeverity.Success, LocalizationService.Format("VLan_CopiedFmt", ip));
        }
    }

    private void RoomOptionSwitch_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading || !_active) return;
        var s = App.Engine.SettingsService.Settings;
        s.VirtualLanP2pOnly = P2pOnlySwitch.IsOn;
        s.VirtualLanUdpBroadcast = UdpBroadcastSwitch.IsOn;
        App.Engine.SettingsService.SaveSettings();
    }

    private void BootstrapNodesBox_LostFocus(object sender, RoutedEventArgs e)
    {
        if (_loading || !_active) return;
        var s = App.Engine.SettingsService.Settings;
        s.VirtualLanBootstrapNodes = BootstrapNodesBox.Text.Trim();
        App.Engine.SettingsService.SaveSettings();
    }

    private async void JoinLeaveButton_Click(object sender, RoutedEventArgs e)
    {
        var snap = EasyTier.GetSnapshot();
        if (snap.State == EasyTierRoomState.Running)
        {
            StatusInfoBar.IsOpen = false;
            await EasyTier.LeaveRoomAsync();
            return;
        }

        string code = EasyTierService.NormalizeRoomCode(RoomCodeBox.Text);
        if (code.Length < 4)
        {
            code = EasyTierService.GenerateRoomCode();
        }
        RoomCodeBox.Text = code;

        var s = App.Engine.SettingsService.Settings;
        s.VirtualLanP2pOnly = P2pOnlySwitch.IsOn;
        s.VirtualLanUdpBroadcast = UdpBroadcastSwitch.IsOn;
        s.VirtualLanBootstrapNodes = BootstrapNodesBox.Text.Trim();
        App.Engine.SettingsService.SaveSettings();

        // Automatically enable LAN hosting so room members can initiate account-free remote control.
        if (!App.Engine.LanRemote.IsHosting)
        {
            try
            {
                App.Engine.LanRemote.SetHosting(true, s.LanListenPort);
                s.AllowLanRemoteControl = true;
                App.Engine.SettingsService.SaveSettings();
            }
            catch (Exception ex)
            {
                App.Engine.Logging.Warn($"Auto-enabling LAN hosting for Virtual LAN failed: {ex.Message}");
            }
        }

        StatusInfoBar.IsOpen = false;
        _opCts?.Cancel();
        _opCts = new CancellationTokenSource();
        var (ok, err) = await EasyTier.JoinRoomAsync(
            code,
            s.VirtualLanP2pOnly,
            s.VirtualLanUdpBroadcast,
            s.VirtualLanBootstrapNodes,
            _opCts.Token);
        if (!ok && _active && !string.IsNullOrWhiteSpace(err))
        {
            ShowNotice(InfoBarSeverity.Error, err);
        }
    }

    private async void RemoteControlPeer_Click(object sender, RoutedEventArgs e)
    {
        if (_probingPeer || sender is not Button { Tag: string ip } || string.IsNullOrWhiteSpace(ip))
            return;

        _probingPeer = true;
        RenderSnapshot(EasyTier.GetSnapshot());
        try
        {
            int lanPort = App.Engine.SettingsService.Settings.LanListenPort;
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            var peer = await App.Engine.LanRemote.ProbeAsync(ip, lanPort, cts.Token);
            if (!_active) return;

            if (peer.IsPaired)
            {
                ShowNotice(InfoBarSeverity.Informational,
                    LocalizationService.Format("VLan_ConnectingPeerFmt", peer.Name, ip));
                await App.Engine.LanRemote.ConnectAsync(peer, openingWindow: null, CancellationToken.None);
            }
            else
            {
                App.MainWindowInstance?.NavigateToLanPeer(peer);
            }
        }
        catch (Exception ex)
        {
            if (_active)
            {
                ShowNotice(InfoBarSeverity.Warning,
                    LocalizationService.Format("VLan_ProbeFailedFmt", ip, ex.Message));
            }
        }
        finally
        {
            _probingPeer = false;
            if (_active) RenderSnapshot(EasyTier.GetSnapshot());
        }
    }

    private void ShowNotice(InfoBarSeverity severity, string message)
    {
        StatusInfoBar.Severity = severity;
        StatusInfoBar.Message = message;
        StatusInfoBar.IsOpen = true;
    }

    private static void CopyToClipboard(string text)
    {
        try
        {
            var dp = new DataPackage();
            dp.SetText(text);
            Clipboard.SetContent(dp);
        }
        catch { }
    }
}
