using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Osmium.App.Services;
using Osmium.Core.Network;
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

        NetworkBadgeText = LocalizationService.Format("Lan_BadgeVirtualFmt", "OsmiumLAN");
        NetworkBadgeBackground = LanDeviceCard.BuiltInVirtualBadgeBg;
        NetworkBadgeForeground = LanDeviceCard.BuiltInVirtualBadgeFg;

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
    public string NetworkBadgeText { get; }
    public Brush NetworkBadgeBackground { get; }
    public Brush NetworkBadgeForeground { get; }
    public string Details { get; }
    public string CopyIpLabel { get; }
    public string RemoteControlLabel { get; }
    public Visibility HasIpVisibility { get; }
    public Visibility CanRemoteVisibility { get; }
    public bool CanRemote { get; }
}

public sealed class BootstrapNodeProbeCard
{
    private static readonly SolidColorBrush FastBg = new(Color.FromArgb(32, 16, 185, 129));
    private static readonly SolidColorBrush FastFg = new(Color.FromArgb(255, 16, 163, 117));
    private static readonly SolidColorBrush MediumBg = new(Color.FromArgb(32, 245, 158, 11));
    private static readonly SolidColorBrush MediumFg = new(Color.FromArgb(255, 217, 119, 6));
    private static readonly SolidColorBrush FailBg = new(Color.FromArgb(32, 239, 68, 68));
    private static readonly SolidColorBrush FailFg = new(Color.FromArgb(255, 220, 38, 38));

    public BootstrapNodeProbeCard(BootstrapNodeProbeResult result)
    {
        Uri = result.Uri;
        if (result.Reachable && result.LatencyMs.HasValue)
        {
            int ms = result.LatencyMs.Value;
            LatencyText = $"{ms} ms";
            if (ms <= 80)
            {
                BadgeBackground = FastBg;
                BadgeForeground = FastFg;
            }
            else if (ms <= 180)
            {
                BadgeBackground = MediumBg;
                BadgeForeground = MediumFg;
            }
            else
            {
                BadgeBackground = FailBg;
                BadgeForeground = FailFg;
            }
        }
        else
        {
            LatencyText = LocalizationService.GetString("VLan_NodeTimeout");
            BadgeBackground = FailBg;
            BadgeForeground = FailFg;
        }
    }

    public string Uri { get; }
    public string LatencyText { get; }
    public Brush BadgeBackground { get; }
    public Brush BadgeForeground { get; }
}

public sealed partial class LanDevicesPage : Page
{
    private EasyTierService EasyTier => App.Engine.EasyTier;
    private bool _vlanLoading;
    private bool _vlanProbingPeer;
    private bool _vlanProbingNodes;
    private static bool s_autoEnabledLanHostingForRoom;
    private EasyTierRoomState _lastVlanState = EasyTierRoomState.Stopped;
    private IReadOnlyList<BootstrapNodeProbeResult> _lastNodeProbeResults = [];
    private CancellationTokenSource? _vlanOpCts;
    private CancellationTokenSource? _vlanProbeCts;

    private void InitializeVirtualLanUi()
    {
        _vlanLoading = true;
        var s = App.Engine.SettingsService.Settings;
        VlanP2pOnlySwitch.IsOn = s.VirtualLanP2pOnly;
        VlanUdpBroadcastSwitch.IsOn = s.VirtualLanUdpBroadcast;
        VlanBootstrapNodesBox.Text = s.VirtualLanBootstrapNodes;

        var snap = EasyTier.GetSnapshot();
        _lastVlanState = snap.State;
        if (!string.IsNullOrWhiteSpace(snap.RoomCode))
        {
            VlanRoomCodeBox.Text = snap.RoomCode;
        }
        else if (s.RecentVirtualLanRooms.Count > 0 && string.IsNullOrWhiteSpace(VlanRoomCodeBox.Text))
        {
            VlanRoomCodeBox.Text = s.RecentVirtualLanRooms[0].RoomCode;
        }
        _vlanLoading = false;

        EasyTier.StateChanged += OnEasyTierStateChanged;
        RenderVirtualLanSnapshot(snap);
    }

    private void CleanupVirtualLanUi()
    {
        EasyTier.StateChanged -= OnEasyTierStateChanged;
        _vlanOpCts?.Cancel();
        _vlanOpCts?.Dispose();
        _vlanOpCts = null;
        _vlanProbeCts?.Cancel();
        _vlanProbeCts?.Dispose();
        _vlanProbeCts = null;
    }

    private void OnEasyTierStateChanged(VirtualLanSnapshot snap) => DispatcherQueue.TryEnqueue(() =>
    {
        if (!_active) return;
        bool stateTransition = snap.State != _lastVlanState;
        _lastVlanState = snap.State;
        RenderVirtualLanSnapshot(snap);
        if (stateTransition && snap.State is EasyTierRoomState.Running or EasyTierRoomState.Stopped)
        {
            RefreshDevices();
            _ = Service.RefreshDiscoveryAsync();
        }
    });

    private void ApplyVirtualLanLocalization()
    {
        VlanCardTitle.Text = LocalizationService.GetString("VLan_Title");
        VlanCardSubtitle.Text = LocalizationService.GetString("VLan_Subtitle");
        VlanRoomCodeBox.Header = LocalizationService.GetString("VLan_RoomCodeHeader");
        VlanRoomCodeBox.PlaceholderText = LocalizationService.GetString("VLan_RoomCodePlaceholder");
        VlanGenerateCodeButton.Content = LocalizationService.GetString("VLan_GenerateCode");
        VlanCopyCodeButton.Content = LocalizationService.GetString("VLan_CopyCode");
        VlanLocalIpLabel.Text = LocalizationService.GetString("VLan_LocalIpLabel");
        VlanCopyLocalIpButton.Content = LocalizationService.GetString("VLan_CopyIp");
        VlanP2pOnlySwitch.Header = LocalizationService.GetString("VLan_P2pOnlyHeader");
        VlanP2pOnlySwitch.OnContent = LocalizationService.GetString("VLan_P2pOnlyOn");
        VlanP2pOnlySwitch.OffContent = LocalizationService.GetString("VLan_P2pOnlyOff");
        VlanUdpBroadcastSwitch.Header = LocalizationService.GetString("VLan_UdpBroadcastHeader");
        VlanUdpBroadcastSwitch.OnContent = LocalizationService.GetString("VLan_Enabled");
        VlanUdpBroadcastSwitch.OffContent = LocalizationService.GetString("VLan_Disabled");
        VlanAdvancedNodesExpander.Header = LocalizationService.GetString("VLan_AdvancedNodesHeader");
        VlanBootstrapNodesHint.Text = LocalizationService.GetString("VLan_BootstrapNodesHint");
        VlanBootstrapNodesBox.PlaceholderText = string.Join("\n", EasyTierService.DefaultPublicBootstrapNodes);
        VlanTestNodesButton.Content = LocalizationService.GetString(_vlanProbingNodes ? "VLan_TestingNodes" : "VLan_TestNodes");
        VlanApplyFastestNodesButton.Content = LocalizationService.GetString("VLan_ApplyFastestNodes");
        VlanResetDefaultNodesButton.Content = LocalizationService.GetString("VLan_ResetDefaultNodes");
        VlanRecentRoomsTitle.Text = LocalizationService.GetString("VLan_RecentRooms");
        VlanPeersTitle.Text = LocalizationService.GetString("VLan_PeersTitle");
        RenderNodeProbeResults();
    }

    private void RefreshActiveNetworksStrip(bool show)
    {
        if (!show)
        {
            ActiveNetworksPanel.Visibility = Visibility.Collapsed;
            return;
        }

        var networks = LanNetwork.GetActiveNetworks();
        ActiveNetworksStrip.Children.Clear();
        if (networks.Count == 0)
        {
            ActiveNetworksPanel.Visibility = Visibility.Collapsed;
            return;
        }

        ActiveNetworksPanel.Visibility = Visibility.Visible;
        foreach (var net in networks)
        {
            var (bg, fg) = LanDeviceCard.GetNetworkBadgeBrushes(net);
            string label = $"{LanDeviceCard.FormatNetworkBadgeText(net)} ({net.LocalAddress})";
            var chip = new Border
            {
                CornerRadius = new CornerRadius(8),
                Padding = new Thickness(10, 4, 10, 4),
                Background = bg,
                Child = new TextBlock
                {
                    Text = label,
                    FontSize = 12,
                    FontWeight = Microsoft.UI.Text.FontWeights.SemiBold,
                    Foreground = fg
                }
            };
            ActiveNetworksStrip.Children.Add(chip);
        }
    }

    private void RenderVirtualLanSnapshot(VirtualLanSnapshot snap)
    {
        bool busy = snap.State is EasyTierRoomState.Downloading or EasyTierRoomState.Starting;
        bool running = snap.State == EasyTierRoomState.Running;

        VlanProgressRing.IsActive = busy;
        VlanProgressRing.Visibility = busy ? Visibility.Visible : Visibility.Collapsed;
        VlanRoomCodeBox.IsEnabled = !busy && !running;
        VlanGenerateCodeButton.IsEnabled = !busy && !running;
        VlanP2pOnlySwitch.IsEnabled = !busy && !running;
        VlanUdpBroadcastSwitch.IsEnabled = !busy && !running;
        VlanBootstrapNodesBox.IsEnabled = !busy && !running;
        VlanResetDefaultNodesButton.IsEnabled = !busy && !running && !_vlanProbingNodes;
        VlanTestNodesButton.IsEnabled = !_vlanProbingNodes;
        VlanApplyFastestNodesButton.IsEnabled = !busy && !running && !_vlanProbingNodes &&
            _lastNodeProbeResults.Any(r => r.Reachable);

        VlanJoinLeaveButton.IsEnabled = !busy;
        VlanJoinLeaveButton.Content = LocalizationService.GetString(running ? "VLan_LeaveRoom" : "VLan_JoinRoom");

        VlanRoomStatusText.Text = snap.State switch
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
            VlanStatusInfoBar.Severity = InfoBarSeverity.Error;
            VlanStatusInfoBar.Message = snap.ErrorMessage;
            VlanStatusInfoBar.IsOpen = true;
        }

        if (running && !string.IsNullOrWhiteSpace(snap.LocalIpv4))
        {
            VlanLocalIpBanner.Visibility = Visibility.Visible;
            VlanLocalIpValue.Text = snap.LocalIpv4;
        }
        else
        {
            VlanLocalIpBanner.Visibility = Visibility.Collapsed;
        }

        var cards = snap.Peers.Select(p => new VirtualLanPeerCard(p, _vlanProbingPeer)).ToArray();
        VlanPeersList.ItemsSource = cards;
        VlanPeersPanel.Visibility = cards.Length > 0 ? Visibility.Visible : Visibility.Collapsed;

        RenderVlanRecentRooms(!busy && !running);
    }

    private void RenderVlanRecentRooms(bool enabled)
    {
        VlanRecentRoomsButtons.Children.Clear();
        var recent = App.Engine.SettingsService.Settings.RecentVirtualLanRooms;
        if (recent == null || recent.Count == 0)
        {
            VlanRecentRoomsPanel.Visibility = Visibility.Collapsed;
            return;
        }

        VlanRecentRoomsPanel.Visibility = Visibility.Visible;
        foreach (var room in recent.Take(5))
        {
            var btn = new Button
            {
                Content = room.RoomCode,
                Tag = room.RoomCode,
                IsEnabled = enabled
            };
            btn.Click += (_, _) => VlanRoomCodeBox.Text = room.RoomCode;
            VlanRecentRoomsButtons.Children.Add(btn);
        }
    }

    private void RenderNodeProbeResults()
    {
        VlanNodeProbeResultsList.ItemsSource = _lastNodeProbeResults
            .Select(r => new BootstrapNodeProbeCard(r))
            .ToArray();
    }

    private void VlanGenerateCodeButton_Click(object sender, RoutedEventArgs e)
    {
        VlanRoomCodeBox.Text = EasyTierService.GenerateRoomCode();
    }

    private void VlanCopyCodeButton_Click(object sender, RoutedEventArgs e)
    {
        string code = EasyTierService.NormalizeRoomCode(VlanRoomCodeBox.Text);
        if (string.IsNullOrEmpty(code)) return;
        CopyVlanText(code);
        ShowVlanNotice(InfoBarSeverity.Success, LocalizationService.Format("VLan_CopiedFmt", code));
    }

    private void VlanCopyLocalIpButton_Click(object sender, RoutedEventArgs e)
    {
        string ip = VlanLocalIpValue.Text;
        if (string.IsNullOrWhiteSpace(ip)) return;
        CopyVlanText(ip);
        ShowVlanNotice(InfoBarSeverity.Success, LocalizationService.Format("VLan_CopiedFmt", ip));
    }

    private void VlanCopyPeerIp_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button { Tag: string ip } && !string.IsNullOrWhiteSpace(ip))
        {
            CopyVlanText(ip);
            ShowVlanNotice(InfoBarSeverity.Success, LocalizationService.Format("VLan_CopiedFmt", ip));
        }
    }

    private void VlanOptionSwitch_Toggled(object sender, RoutedEventArgs e)
    {
        if (_vlanLoading || !_active) return;
        var s = App.Engine.SettingsService.Settings;
        s.VirtualLanP2pOnly = VlanP2pOnlySwitch.IsOn;
        s.VirtualLanUdpBroadcast = VlanUdpBroadcastSwitch.IsOn;
        App.Engine.SettingsService.SaveSettings();
    }

    private void VlanBootstrapNodesBox_LostFocus(object sender, RoutedEventArgs e)
    {
        if (_vlanLoading || !_active) return;
        var s = App.Engine.SettingsService.Settings;
        s.VirtualLanBootstrapNodes = VlanBootstrapNodesBox.Text.Trim();
        App.Engine.SettingsService.SaveSettings();
    }

    private async void VlanTestNodesButton_Click(object sender, RoutedEventArgs e)
    {
        if (_vlanProbingNodes) return;
        _vlanProbingNodes = true;
        VlanTestNodesButton.Content = LocalizationService.GetString("VLan_TestingNodes");
        VlanProbeProgressRing.IsActive = true;
        VlanProbeProgressRing.Visibility = Visibility.Visible;
        RenderVirtualLanSnapshot(EasyTier.GetSnapshot());

        try
        {
            _vlanProbeCts?.Cancel();
            _vlanProbeCts?.Dispose();
            _vlanProbeCts = new CancellationTokenSource();

            var candidateNodes = EasyTierService.ParseBootstrapNodes(VlanBootstrapNodesBox.Text);
            _lastNodeProbeResults = await EasyTierService.ProbeBootstrapNodesAsync(candidateNodes, _vlanProbeCts.Token);
            if (!_active) return;

            RenderNodeProbeResults();
            if (!_lastNodeProbeResults.Any(r => r.Reachable))
            {
                ShowVlanNotice(InfoBarSeverity.Warning, LocalizationService.GetString("VLan_NoReachableNodes"));
            }
        }
        catch (OperationCanceledException)
        {
        }
        finally
        {
            _vlanProbingNodes = false;
            if (_active)
            {
                VlanTestNodesButton.Content = LocalizationService.GetString("VLan_TestNodes");
                VlanProbeProgressRing.IsActive = false;
                VlanProbeProgressRing.Visibility = Visibility.Collapsed;
                RenderVirtualLanSnapshot(EasyTier.GetSnapshot());
            }
        }
    }

    private void VlanApplyFastestNodesButton_Click(object sender, RoutedEventArgs e)
    {
        var fastest = _lastNodeProbeResults.Where(r => r.Reachable).Select(r => r.Uri).ToList();
        if (fastest.Count == 0)
        {
            ShowVlanNotice(InfoBarSeverity.Warning, LocalizationService.GetString("VLan_NoReachableNodes"));
            return;
        }

        // Preserve any non-TCP/untested fallback nodes at the bottom instead of silently deleting them.
        foreach (var r in _lastNodeProbeResults.Where(r => !r.Reachable))
        {
            if (!fastest.Contains(r.Uri, StringComparer.OrdinalIgnoreCase))
            {
                fastest.Add(r.Uri);
            }
        }

        string formatted = string.Join("\n", fastest);
        VlanBootstrapNodesBox.Text = formatted;
        var s = App.Engine.SettingsService.Settings;
        s.VirtualLanBootstrapNodes = formatted;
        App.Engine.SettingsService.SaveSettings();
        int reachableCount = _lastNodeProbeResults.Count(r => r.Reachable);
        ShowVlanNotice(InfoBarSeverity.Success, LocalizationService.Format("VLan_NodesOptimizedFmt", reachableCount));
    }

    private void VlanResetDefaultNodesButton_Click(object sender, RoutedEventArgs e)
    {
        VlanBootstrapNodesBox.Text = string.Empty;
        _lastNodeProbeResults = [];
        RenderNodeProbeResults();
        var s = App.Engine.SettingsService.Settings;
        s.VirtualLanBootstrapNodes = string.Empty;
        App.Engine.SettingsService.SaveSettings();
        RenderVirtualLanSnapshot(EasyTier.GetSnapshot());
    }

    private async void VlanJoinLeaveButton_Click(object sender, RoutedEventArgs e)
    {
        var snap = EasyTier.GetSnapshot();
        if (snap.State is EasyTierRoomState.Running or EasyTierRoomState.Error &&
            !string.IsNullOrEmpty(snap.RoomCode) && snap.State == EasyTierRoomState.Running)
        {
            VlanStatusInfoBar.IsOpen = false;
            await EasyTier.LeaveRoomAsync();
            if (s_autoEnabledLanHostingForRoom && !App.Engine.SettingsService.Settings.AllowLanRemoteControl)
            {
                s_autoEnabledLanHostingForRoom = false;
                try
                {
                    Service.SetHosting(false, App.Engine.SettingsService.Settings.LanListenPort);
                    if (_active) RefreshHostingControls();
                }
                catch { }
            }
            return;
        }

        string code = EasyTierService.NormalizeRoomCode(VlanRoomCodeBox.Text);
        if (code.Length < 4)
        {
            code = EasyTierService.GenerateRoomCode();
        }
        VlanRoomCodeBox.Text = code;

        var s = App.Engine.SettingsService.Settings;
        s.VirtualLanP2pOnly = VlanP2pOnlySwitch.IsOn;
        s.VirtualLanUdpBroadcast = VlanUdpBroadcastSwitch.IsOn;
        s.VirtualLanBootstrapNodes = VlanBootstrapNodesBox.Text.Trim();
        App.Engine.SettingsService.SaveSettings();

        VlanStatusInfoBar.IsOpen = false;
        _vlanOpCts?.Cancel();
        _vlanOpCts?.Dispose();
        _vlanOpCts = new CancellationTokenSource();
        var (ok, err) = await EasyTier.JoinRoomAsync(
            code,
            s.VirtualLanP2pOnly,
            s.VirtualLanUdpBroadcast,
            s.VirtualLanBootstrapNodes,
            _vlanOpCts.Token);
        if (!ok)
        {
            if (_active && !string.IsNullOrWhiteSpace(err))
                ShowVlanNotice(InfoBarSeverity.Error, err);
            return;
        }

        // Only enable temporary LAN hosting AFTER joining succeeds (and without permanently mutating
        // AllowLanRemoteControl in settings.json), so leaving restores the user's original preference.
        if (!Service.IsHosting)
        {
            try
            {
                Service.SetHosting(true, s.LanListenPort);
                s_autoEnabledLanHostingForRoom = !s.AllowLanRemoteControl;
                if (_active) RefreshHostingControls();
            }
            catch (Exception ex)
            {
                App.Engine.Logging.Warn($"Auto-enabling temporary LAN hosting for Virtual LAN failed: {ex.Message}");
            }
        }
    }

    private async void VlanRemoteControlPeer_Click(object sender, RoutedEventArgs e)
    {
        if (_vlanProbingPeer || sender is not Button { Tag: string ip } || string.IsNullOrWhiteSpace(ip))
            return;

        _vlanProbingPeer = true;
        RenderVirtualLanSnapshot(EasyTier.GetSnapshot());
        try
        {
            int lanPort = App.Engine.SettingsService.Settings.LanListenPort;
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            var peer = await Service.ProbeAsync(ip, lanPort, cts.Token);
            if (!_active) return;

            if (peer.IsPaired)
            {
                ShowVlanNotice(InfoBarSeverity.Informational,
                    LocalizationService.Format("VLan_ConnectingPeerFmt", peer.Name, ip));
                await ActOnPeerAsync(peer);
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
                ShowVlanNotice(InfoBarSeverity.Warning,
                    LocalizationService.Format("VLan_ProbeFailedFmt", ip, ex.Message));
            }
        }
        finally
        {
            _vlanProbingPeer = false;
            if (_active) RenderVirtualLanSnapshot(EasyTier.GetSnapshot());
        }
    }

    private void ShowVlanNotice(InfoBarSeverity severity, string message)
    {
        VlanStatusInfoBar.Severity = severity;
        VlanStatusInfoBar.Message = message;
        VlanStatusInfoBar.IsOpen = true;
    }

    private static void CopyVlanText(string text)
    {
        try
        {
            var pkg = new DataPackage();
            pkg.SetText(text);
            Clipboard.SetContent(pkg);
        }
        catch
        {
        }
    }
}
