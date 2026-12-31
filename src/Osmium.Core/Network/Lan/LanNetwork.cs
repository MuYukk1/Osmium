using System.Buffers.Binary;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using Osmium.Core.Models;

namespace Osmium.Core.Network;

public sealed record LanNetworkRouteInfo(
    string AdapterName,
    string LocalAddress,
    bool IsVirtual,
    bool IsBuiltInVirtualLan,
    bool IsEasyTier = false);

public sealed record SelectableNetworkAdapter(
    string Id,
    string Name,
    string Ipv4,
    bool IsVirtual);

public static class LanNetwork
{
    private const int MaxAddresses = 16;
    private static volatile int _adapterPolicy;
    private static volatile string _preferredAdapterId = string.Empty;

    public static void ConfigureAdapterPreference(NetworkAdapterPolicy policy, string? preferredAdapterId)
    {
        _adapterPolicy = (int)policy;
        _preferredAdapterId = preferredAdapterId?.Trim() ?? string.Empty;
    }

    internal readonly record struct Interface(
        IPAddress Address,
        IPAddress Broadcast,
        uint Network,
        uint Mask,
        int Index,
        string AdapterName = "",
        bool IsVirtual = false,
        bool IsBuiltInVirtualLan = false,
        bool IsPreferred = false,
        bool IsEasyTier = false)
    {
        public void Bind(Socket socket)
        {
            const SocketOptionName unicastInterface = (SocketOptionName)31;
            if (Index > 0 && OperatingSystem.IsWindows())
                socket.SetSocketOption(SocketOptionLevel.IP, unicastInterface, IPAddress.HostToNetworkOrder(Index));
            socket.Bind(new IPEndPoint(Address, 0));
        }

        public bool Reaches(IPAddress peer)
        {
            if ((!IsPrivate(peer) && !IsCgnat(peer)) || peer.Equals(Address) || peer.Equals(Broadcast)) return false;
            uint value = ToNumber(peer);
            return (value & Mask) == Network && (value != Network || Mask == 0xFFFFFFFE);
        }
    }

    public static bool TryParseAddress(string text, out IPAddress address)
    {
        string value = text.Trim();
        if (value.Length <= 15 && IPAddress.TryParse(value, out var parsed) &&
            (IsPrivate(parsed) || IsCgnat(parsed)) && value == parsed.ToString())
        {
            address = parsed;
            return true;
        }

        address = IPAddress.None;
        return false;
    }

    public static IReadOnlyList<SelectableNetworkAdapter> GetSelectableAdapters()
    {
        NetworkInterface[] adapters;
        try { adapters = NetworkInterface.GetAllNetworkInterfaces(); }
        catch (NetworkInformationException) { return []; }

        var result = new List<SelectableNetworkAdapter>();
        foreach (var adapter in adapters)
        {
            if (adapter.OperationalStatus != OperationalStatus.Up ||
                adapter.NetworkInterfaceType == NetworkInterfaceType.Loopback ||
                IsLocalProxyAdapter(adapter))
                continue;

            bool isVirtual = IsBuiltInVirtualLanAdapter(adapter) || IsVirtualMeshAdapter(adapter);
            if (!isVirtual && IsHypervisorAdapter(adapter))
                continue;

            string? ipv4 = null;
            try
            {
                foreach (var ua in adapter.GetIPProperties().UnicastAddresses)
                {
                    if (ua.Address.AddressFamily == AddressFamily.InterNetwork)
                    {
                        ipv4 = ua.Address.ToString();
                        break;
                    }
                }
            }
            catch (NetworkInformationException)
            {
                continue;
            }

            if (string.IsNullOrEmpty(ipv4)) continue;
            string name = string.IsNullOrWhiteSpace(adapter.Name) ? adapter.Description : adapter.Name;
            result.Add(new SelectableNetworkAdapter(adapter.Id, name, ipv4, isVirtual));
        }

        return result
            .OrderBy(a => a.IsVirtual)
            .ThenBy(a => a.Name, StringComparer.CurrentCultureIgnoreCase)
            .ToArray();
    }

    public static IReadOnlyList<LanNetworkRouteInfo> GetActiveNetworks()
    {
        var list = GetInterfaces();
        var result = new List<LanNetworkRouteInfo>(list.Length);
        foreach (var iface in list)
        {
            result.Add(new LanNetworkRouteInfo(
                string.IsNullOrWhiteSpace(iface.AdapterName) ? iface.Address.ToString() : iface.AdapterName,
                iface.Address.ToString(),
                iface.IsVirtual,
                iface.IsBuiltInVirtualLan,
                iface.IsEasyTier));
        }
        return result;
    }

    public static bool IsVirtualInterfaceAddress(IPAddress localAddress)
    {
        if (localAddress.AddressFamily != AddressFamily.InterNetwork) return false;
        if (IsCgnat(localAddress)) return true;
        foreach (var iface in GetInterfaces())
        {
            if (iface.Address.Equals(localAddress)) return iface.IsVirtual;
        }
        return false;
    }

    public static LanNetworkRouteInfo? DescribePeerNetwork(string? ipAddress)
    {
        if (string.IsNullOrWhiteSpace(ipAddress) || !IPAddress.TryParse(ipAddress.Trim(), out var peerIp) ||
            peerIp.AddressFamily != AddressFamily.InterNetwork)
        {
            return null;
        }

        uint peerVal = ToNumber(peerIp);
        Interface? best = null;
        uint bestMask = 0;
        foreach (var iface in GetInterfaces())
        {
            if ((peerVal & iface.Mask) != iface.Network) continue;
            if (best == null || iface.Mask > bestMask)
            {
                best = iface;
                bestMask = iface.Mask;
            }
        }

        if (best is { } matched)
        {
            return new LanNetworkRouteInfo(
                string.IsNullOrWhiteSpace(matched.AdapterName) ? matched.Address.ToString() : matched.AdapterName,
                matched.Address.ToString(),
                matched.IsVirtual,
                matched.IsBuiltInVirtualLan,
                matched.IsEasyTier);
        }

        if (IsCgnat(peerIp))
        {
            return new LanNetworkRouteInfo("CGNAT", string.Empty, IsVirtual: true, IsBuiltInVirtualLan: false);
        }

        return null;
    }

    public static LanNetworkRouteInfo? DescribeEndpointNetwork(string? peerIpText, string? localIpText)
    {
        IPAddress? peerIp = TryParseIpv4(peerIpText);
        var peerRoute = peerIp != null ? DescribePeerNetwork(peerIp.ToString()) : null;
        if (peerRoute != null && !string.Equals(peerRoute.AdapterName, "CGNAT", StringComparison.OrdinalIgnoreCase))
            return peerRoute;

        bool peerIsPublic = peerIp != null && !IsPrivate(peerIp) && !IsCgnat(peerIp) && !IPAddress.IsLoopback(peerIp);
        IPAddress? localIp = TryParseIpv4(localIpText);
        if (localIp != null && (localIp.Equals(IPAddress.Any) || localIp.Equals(IPAddress.None)))
            localIp = null;

        bool needCgnatFallback = peerIp != null && IsCgnat(peerIp);
        if (localIp == null && !needCgnatFallback)
            return peerRoute;

        NetworkInterface[] adapters;
        try { adapters = NetworkInterface.GetAllNetworkInterfaces(); }
        catch (NetworkInformationException) { return peerRoute; }

        LanNetworkRouteInfo? uniqueCgnat = null;
        int cgnatMatchCount = 0;

        foreach (var adapter in adapters)
        {
            if (adapter.OperationalStatus != OperationalStatus.Up ||
                adapter.NetworkInterfaceType == NetworkInterfaceType.Loopback)
                continue;

            UnicastIPAddressInformationCollection unicast;
            try { unicast = adapter.GetIPProperties().UnicastAddresses; }
            catch (NetworkInformationException) { continue; }

            bool isBuiltIn = IsBuiltInVirtualLanAdapter(adapter);
            bool isVirtualMesh = isBuiltIn || IsVirtualMeshAdapter(adapter);
            string adapterName = string.IsNullOrWhiteSpace(adapter.Name) ? adapter.Description : adapter.Name;

            if (localIp != null)
            {
                foreach (var entry in unicast)
                {
                    if (entry.Address.AddressFamily != AddressFamily.InterNetwork || !entry.Address.Equals(localIp))
                        continue;

                    bool isVirtual = isVirtualMesh || IsCgnat(localIp);
                    if (peerIsPublic && !isVirtual)
                        return null;

                    bool isEasyTier = isBuiltIn || (isVirtual && IsEasyTierAdapter(adapter.Name, adapter.Description));
                    return new LanNetworkRouteInfo(adapterName, localIp.ToString(), isVirtual, isBuiltIn, isEasyTier);
                }
            }

            if (needCgnatFallback && isVirtualMesh)
            {
                IPAddress? cgnatAddr = null;
                foreach (var entry in unicast)
                {
                    if (entry.Address.AddressFamily == AddressFamily.InterNetwork && IsCgnat(entry.Address))
                    {
                        cgnatAddr = entry.Address;
                        break;
                    }
                }

                if (cgnatAddr != null)
                {
                    cgnatMatchCount++;
                    if (cgnatMatchCount == 1)
                    {
                        bool isEasyTier = isBuiltIn || IsEasyTierAdapter(adapter.Name, adapter.Description);
                        uniqueCgnat = new LanNetworkRouteInfo(adapterName, cgnatAddr.ToString(), IsVirtual: true, isBuiltIn, isEasyTier);
                    }
                }
            }
        }

        if (needCgnatFallback && cgnatMatchCount == 1 && uniqueCgnat != null)
            return uniqueCgnat;

        return peerRoute;
    }

    private static IPAddress? TryParseIpv4(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        if (!IPAddress.TryParse(text.Trim(), out var ip)) return null;
        if (ip.IsIPv4MappedToIPv6) ip = ip.MapToIPv4();
        if (ip.AddressFamily != AddressFamily.InterNetwork || ip.Equals(IPAddress.Any) || ip.Equals(IPAddress.None))
            return null;
        return ip;
    }

    internal static Interface[] GetInterfaces()
    {
        NetworkInterface[] adapters;
        try { adapters = NetworkInterface.GetAllNetworkInterfaces(); }
        catch (NetworkInformationException) { return []; }

        var addresses = new List<Interface>();
        var preferredAddresses = new List<Interface>();
        var policy = (NetworkAdapterPolicy)_adapterPolicy;
        string preferredId = _preferredAdapterId;
        bool hasPref = policy != NetworkAdapterPolicy.Auto && !string.IsNullOrEmpty(preferredId);

        foreach (var adapter in adapters)
        {
            if (adapter.OperationalStatus != OperationalStatus.Up ||
                adapter.NetworkInterfaceType == NetworkInterfaceType.Loopback)
                continue;

            bool isPreferred = hasPref && string.Equals(adapter.Id, preferredId, StringComparison.OrdinalIgnoreCase);
            if (hasPref && policy == NetworkAdapterPolicy.OnlySelected && !isPreferred)
                continue;

            if (!isPreferred && IsLocalProxyAdapter(adapter))
                continue;

            bool isBuiltIn = IsBuiltInVirtualLanAdapter(adapter);
            bool isVirtualMesh = isBuiltIn || IsVirtualMeshAdapter(adapter);
            bool isEasyTier = isBuiltIn || (isVirtualMesh && IsEasyTierAdapter(adapter.Name, adapter.Description));
            if (!isPreferred && !isVirtualMesh &&
                (adapter.NetworkInterfaceType == NetworkInterfaceType.Tunnel || IsHypervisorAdapter(adapter)))
                continue;

            UnicastIPAddressInformationCollection unicast;
            int index;
            try
            {
                var properties = adapter.GetIPProperties();
                unicast = properties.UnicastAddresses;
                index = adapter.Supports(NetworkInterfaceComponent.IPv4) ? properties.GetIPv4Properties()?.Index ?? 0 : 0;
            }
            catch (NetworkInformationException) { continue; }

            string adapterName = string.IsNullOrWhiteSpace(adapter.Name) ? adapter.Description : adapter.Name;
            foreach (var entry in unicast)
            {
                bool allowedAddress = IsPrivate(entry.Address) || ((isVirtualMesh || isPreferred) && IsCgnat(entry.Address));
                if (!allowedAddress || entry.PrefixLength is < 1 or > 31) continue;
                uint mask = uint.MaxValue << (32 - entry.PrefixLength);
                uint network = ToNumber(entry.Address) & mask;
                var broadcast = entry.PrefixLength == 31 ? IPAddress.None : FromNumber(network | ~mask);
                var iface = new Interface(entry.Address, broadcast, network, mask, index, adapterName, isVirtualMesh, isBuiltIn, isPreferred, isEasyTier);
                if (isPreferred) preferredAddresses.Add(iface);
                else addresses.Add(iface);
                if (preferredAddresses.Count + addresses.Count == MaxAddresses) break;
            }
            if (preferredAddresses.Count + addresses.Count >= MaxAddresses) break;
        }

        if (hasPref && policy == NetworkAdapterPolicy.OnlySelected)
            return preferredAddresses.ToArray();
        if (preferredAddresses.Count > 0)
        {
            preferredAddresses.AddRange(addresses);
            return preferredAddresses.ToArray();
        }
        return addresses.ToArray();
    }

    private static bool IsBuiltInVirtualLanAdapter(NetworkInterface adapter) =>
        string.Equals(adapter.Name, "OsmiumLAN", StringComparison.OrdinalIgnoreCase);

    private static bool IsEasyTierAdapter(string? name, string? description)
    {
        if (string.Equals(name?.Trim(), "OsmiumLAN", StringComparison.OrdinalIgnoreCase))
            return true;
        if (name != null && name.Contains("easytier", StringComparison.OrdinalIgnoreCase))
            return true;
        if (description != null && description.Contains("easytier", StringComparison.OrdinalIgnoreCase))
            return true;

        string trimmed = name?.Trim() ?? string.Empty;
        if (trimmed.Length < 3 || !trimmed.StartsWith("et", StringComparison.OrdinalIgnoreCase))
            return false;

        int idx = 2;
        if (trimmed[idx] is '_' or '-') idx++;
        if (idx >= trimmed.Length) return false;
        for (int i = idx; i < trimmed.Length; i++)
        {
            if (!char.IsAsciiDigit(trimmed[i]))
                return false;
        }
        return true;
    }

    private static bool IsLocalProxyAdapter(NetworkInterface adapter)
    {
        string text = $"{adapter.Name} {adapter.Description}".ToLowerInvariant();
        return text.Contains("clash") || text.Contains("mihomo") || text.Contains("metacubex") ||
               text.Contains("sing-box") || text.Contains("singbox") || text.Contains("v2ray") ||
               text.Contains("xray") || text.Contains("nekoray") || text.Contains("flclash") ||
               text.Contains("verge") || text.Contains("shadowsocks") || text.Contains("proxifier");
    }

    private static bool IsHypervisorAdapter(NetworkInterface adapter)
    {
        string text = $"{adapter.Name} {adapter.Description}".ToLowerInvariant();
        return text.Contains("hyper-v") || text.Contains("vethernet") || text.Contains("wsl") ||
               text.Contains("docker") || text.Contains("vmware") || text.Contains("virtualbox") ||
               text.Contains("vbox") || text.Contains("teredo") || text.Contains("isatap") ||
               text.Contains("6to4");
    }

    private const NetworkInterfaceType PropVirtualInterfaceType = (NetworkInterfaceType)53; // IF_TYPE_PROP_VIRTUAL (Wintun / EasyTier / WireGuard)

    private static bool IsVirtualMeshAdapter(NetworkInterface adapter)
    {
        if (IsLocalProxyAdapter(adapter) || IsHypervisorAdapter(adapter)) return false;
        if (adapter.NetworkInterfaceType is NetworkInterfaceType.Tunnel or PropVirtualInterfaceType)
        {
            return true;
        }
        string text = $"{adapter.Name} {adapter.Description}".ToLowerInvariant();
        return text.Contains("osmiumlan") || text.Contains("easytier") || text.Contains("tailscale") ||
               text.Contains("zerotier") || text.Contains("wireguard") || text.Contains("wintun") ||
               text.Contains("radmin") || text.Contains("hamachi") || text.Contains("nebula") ||
               text.Contains("netbird") || text.Contains("headscale") || text.Contains("openvpn") ||
               text.Contains("tap-windows") || text.Contains("n2n") || text.Contains("tinc") ||
               text.Contains("p2p") || text.Contains("mesh") || text.Contains("tunnel");
    }

    public static bool IsPrivate(IPAddress address)
    {
        if (address.AddressFamily != AddressFamily.InterNetwork) return false;
        uint ip = ToNumber(address);
        return (ip >> 24) == 10 || (ip >> 20) == 0xAC1 || (ip >> 16) == 0xC0A8;
    }

    public static bool IsCgnat(IPAddress address)
    {
        if (address.AddressFamily != AddressFamily.InterNetwork) return false;
        uint ip = ToNumber(address);
        return (ip >> 22) == 0x191; // 100.64.0.0/10 (Tailscale / EasyTier / CGNAT virtual mesh)
    }

    public static uint ToNumber(IPAddress address)
    {
        Span<byte> bytes = stackalloc byte[4];
        address.TryWriteBytes(bytes, out _);
        return BinaryPrimitives.ReadUInt32BigEndian(bytes);
    }

    private static IPAddress FromNumber(uint value)
    {
        Span<byte> bytes = stackalloc byte[4];
        BinaryPrimitives.WriteUInt32BigEndian(bytes, value);
        return new IPAddress(bytes);
    }
}
