using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Osmium.App.Services;
using Osmium.App.Views;
using Osmium.Core.Network;

namespace Osmium.App;

public sealed partial class MainWindow
{
    private readonly Dictionary<string, NavigationViewItem> _lanNavItems = new(StringComparer.Ordinal);
    private readonly CancellationTokenSource _lanNavigationLifetime = new();
    private DispatcherQueueTimer? _lanScanTimer;
    private int _lanApprovalPending;

    private void InitializeLanNavigation()
    {
        var engine = App.Engine;
        engine.LanRemote.DevicesChanged += OnLanDevicesChanged;
        engine.Coordinator.RemoteSessionStateChanged += OnLanDevicesChanged;
        engine.LanRemote.ApprovePairingAsync = ConfirmLanPairingOnUiAsync;
        engine.Coordinator.ConfirmLanConnectionAsync = ConfirmLanAccessOnUiAsync;
        var settings = engine.SettingsService.Settings;
        if (settings.AllowLanRemoteControl)
        {
            try
            {
                engine.LanRemote.SetHosting(true, settings.LanListenPort);
            }
            catch (Exception ex)
            {
                engine.Logging.Warn($"Could not start LAN hosting ({ex.GetType().Name})");
            }
        }

        _lanScanTimer = DispatcherQueue.CreateTimer();
        _lanScanTimer.Interval = TimeSpan.FromSeconds(5);
        _lanScanTimer.Tick += (_, _) => _ = engine.LanRemote.RefreshDiscoveryAsync(_lanNavigationLifetime.Token);
        _lanScanTimer.Start();
        SyncLanNavigation();
        _ = engine.LanRemote.RefreshDiscoveryAsync(_lanNavigationLifetime.Token);
    }

    private void StopLanNavigation()
    {
        _lanScanTimer?.Stop();
        _lanScanTimer = null;
        _lanNavigationLifetime.Cancel();
        App.Engine.LanRemote.DevicesChanged -= OnLanDevicesChanged;
        App.Engine.Coordinator.RemoteSessionStateChanged -= OnLanDevicesChanged;
        App.Engine.LanRemote.ApprovePairingAsync = null;
        App.Engine.Coordinator.ConfirmLanConnectionAsync = null;
        _lanNavigationLifetime.Dispose();
    }

    private void OnLanDevicesChanged() => DispatcherQueue.TryEnqueue(SyncLanNavigation);

    internal void ApplyLanLayout()
    {
        bool sidebar = App.Engine.SettingsService.Settings.ShowLanPeersInSidebar;
        NavLanText.Text = LocalizationService.GetString(sidebar ? "Lan_Manage" : "Lan_SettingsTitle");
        NavLanLibraryText.Text = LocalizationService.GetString("Lan_Library");
        NavLanItem.Icon = new SymbolIcon(sidebar ? Symbol.Add : Symbol.Setting);
        NavLanLibraryItem.Visibility = sidebar ? Visibility.Collapsed : Visibility.Visible;
        if (sidebar && ReferenceEquals(NavView.SelectedItem, NavLanLibraryItem))
            NavView.SelectedItem = NavLanItem;
        SyncLanNavigation();
    }

    internal void OpenLanLibrary() => NavView.SelectedItem = NavLanLibraryItem;

    private void SyncLanNavigation()
    {
        if (_lanScanTimer == null) return;
        IReadOnlyList<LanPeer> peers;
        try
        {
            peers = App.Engine.SettingsService.Settings.ShowLanPeersInSidebar
                ? App.Engine.LanRemote.GetDevices() : [];
        }
        catch (Exception ex)
        {
            App.Engine.Logging.Warn($"Could not read local paired devices ({ex.GetType().Name})");
            return;
        }

        var shown = peers.Select(peer => peer.Fingerprint).ToHashSet(StringComparer.Ordinal);
        foreach (var key in _lanNavItems.Keys.Where(key => !shown.Contains(key)).ToArray())
        {
            if (ReferenceEquals(NavView.SelectedItem, _lanNavItems[key])) NavView.SelectedItem = NavLanItem;
            NavView.MenuItems.Remove(_lanNavItems[key]);
            _lanNavItems.Remove(key);
        }

        foreach (var peer in peers)
        {
            if (!_lanNavItems.TryGetValue(peer.Fingerprint, out var item))
            {
                var icon = new FontIcon
                {
                    Glyph = "\uF35A",
                    RenderTransformOrigin = new Windows.Foundation.Point(0.5, 0.5),
                    RenderTransform = new ScaleTransform { ScaleX = 1.28, ScaleY = 1.28 }
                };
                if (Application.Current.Resources.TryGetValue("FluentIconsFont", out var fluentFont) && fluentFont is FontFamily font)
                    icon.FontFamily = font;
                var label = new TextBlock { TextTrimming = TextTrimming.CharacterEllipsis, TextWrapping = TextWrapping.NoWrap };
                if (Application.Current.Resources.TryGetValue("AppGlobalFont", out var appFont) && appFont is FontFamily family)
                    label.FontFamily = family;
                item = new NavigationViewItem
                {
                    Tag = "LanDevice:" + peer.Fingerprint,
                    Icon = peer.IsMobile ? new FontIcon { Glyph = "\uE8EA" } : icon,
                    Content = label
                };
                _lanNavItems.Add(peer.Fingerprint, item);
                NavView.MenuItems.Add(item);
            }

            var deviceName = (TextBlock)item.Content;
            deviceName.Text = peer.Name;
            deviceName.Style = LanDeviceCard.GetNameStyle(peer);
            item.Icon.Opacity = peer.IsOnline ? 1 : 0.55;
            string state = LocalizationService.GetString(peer.IsMobile ? "Lan_MobileController" :
                peer.ControllerOnly ? "Lan_ControllerOnly" : peer.IsPaired ? "Lan_Paired" : "Lan_Unpaired");
            string address = peer.ControllerOnly ? peer.Address : $"{peer.Address}:{peer.Port}";
            string netLabel = LanDeviceCard.FormatNetworkBadgeText(LanNetwork.DescribePeerNetwork(peer.Address));
            string tooltip = string.IsNullOrEmpty(netLabel)
                ? $"{peer.Name} - {state} - {address}"
                : $"{peer.Name} - {state} - {address} [{netLabel}]";
            ToolTipService.SetToolTip(item, tooltip);
        }
    }

    internal void NavigateToLanPeer(LanPeer peer)
    {
        SyncLanNavigation();
        if (_lanNavItems.TryGetValue(peer.Fingerprint, out var item) && !ReferenceEquals(NavView.SelectedItem, item))
            NavView.SelectedItem = item;
        else
            NavigateSidebarPage(item ?? NavLanItem, typeof(LanDevicesPage), peer);
    }

    private Task<bool> ConfirmLanPairingOnUiAsync(LanPairingPrompt pairing, CancellationToken cancellation) =>
        ConfirmLanOnUiAsync("Lan_PairTitle", LocalizationService.Format("Lan_PairIncomingFmt",
            pairing.PeerName, pairing.PeerAddress, pairing.Code), cancellation, pairing: true);

    private Task<bool> ConfirmLanAccessOnUiAsync(string name, string address, bool viewOnly, CancellationToken cancellation) =>
        ConfirmLanOnUiAsync(viewOnly ? "Dialog_IncomingViewTitle" : "Dialog_IncomingTitle",
            LocalizationService.Format(viewOnly ? "Lan_ViewPromptFmt" : "Lan_AccessPromptFmt", name, address),
            cancellation, pairing: false);

    private Task<bool> ConfirmLanOnUiAsync(string titleKey, string message, CancellationToken cancellation, bool pairing)
    {
        if (Interlocked.CompareExchange(ref _lanApprovalPending, 1, 0) != 0) return Task.FromResult(false);
        var result = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        if (!DispatcherQueue.TryEnqueue(async () =>
        {
            bool approved = false;
            try
            {
                cancellation.ThrowIfCancellationRequested();
                if (pairing && App.Engine.Coordinator.HasActiveHostPipeline) return;
                bool accepted = await ConfirmIncomingInSeparateWindowAsync(LocalizationService.GetString(titleKey), message,
                    cancellation, pairing ? LocalizationService.GetString("Lan_MatchingCodes") : null);
                approved = accepted && !cancellation.IsCancellationRequested && (!pairing || !App.Engine.Coordinator.HasActiveHostPipeline);
            }
            catch
            {
                approved = false;
            }
            finally
            {
                Volatile.Write(ref _lanApprovalPending, 0);
                result.TrySetResult(approved);
            }
        }))
        {
            Volatile.Write(ref _lanApprovalPending, 0);
            result.TrySetResult(false);
        }

        return result.Task;
    }
}
