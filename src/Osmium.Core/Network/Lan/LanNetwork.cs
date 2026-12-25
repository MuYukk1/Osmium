using System.Buffers.Binary;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using Osmium.Core.Models;

namespace Osmium.Core.Network;

internal static class LanNetwork
{
    private const int MaxAddresses = 16;
    private static volatile int _adapterPolicy;
    private static volatile string _preferredAdapterId = string.Empty;

    public static void ConfigureAdapterPreference(NetworkAdapterPolicy policy, string? preferredAdapterId)
    {
        _adapterPolicy = (int)policy;
        _preferredAdapterId = preferredAdapterId?.Trim() ?? string.Empty;
    }

    internal readonly record struct Interface(IPAddress Address, IPAddress Broadcast, uint Network, uint Mask, int Index)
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
            IsPrivate(parsed) && value == parsed.ToString())
        {
            address = parsed;
            return true;
        }

        address = IPAddress.None;
        return false;
    }

    public static Interface[] GetInterfaces()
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
            if (!isPreferred && adapter.NetworkInterfaceType == NetworkInterfaceType.Tunnel)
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

            foreach (var entry in unicast)
            {
                bool allowedAddress = IsPrivate(entry.Address) || (isPreferred && IsCgnat(entry.Address));
                if (!allowedAddress || entry.PrefixLength is < 1 or > 31) continue;
                uint mask = uint.MaxValue << (32 - entry.PrefixLength);
                uint network = ToNumber(entry.Address) & mask;
                var broadcast = entry.PrefixLength == 31 ? IPAddress.None : FromNumber(network | ~mask);
                var iface = new Interface(entry.Address, broadcast, network, mask, index);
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
