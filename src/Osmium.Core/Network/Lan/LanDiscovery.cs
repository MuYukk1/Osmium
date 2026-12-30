using System.Buffers.Binary;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using Osmium.Core.Models;

namespace Osmium.Core.Network;

internal sealed class LanRequestLimit(int maxRequests, int maxPerAddress, int intervalMs)
{
    private readonly Dictionary<IPAddress, int> _perAddress = new();
    private long _nextWindow;
    private int _count;

    public bool TryAccept(IPAddress address)
    {
        long now = Environment.TickCount64;
        if (now >= _nextWindow)
        {
            _perAddress.Clear();
            _count = 0;
            _nextWindow = now + intervalMs;
        }

        if (_count >= maxRequests || _perAddress.GetValueOrDefault(address) >= maxPerAddress) return false;
        _perAddress[address] = _perAddress.GetValueOrDefault(address) + 1;
        _count++;
        return true;
    }
}

internal static class LanDiscovery
{
    public const int Port = OsmiumSettings.DefaultLanPort;
    public const int MaxResults = 32;
    private const int MaxPacketsPerSearch = 128;
    private const int ScanTimeoutMs = 1800;
    private const int KindOffset = 8;
    private const int NonceOffset = 9;
    private const int NonceBytes = 16;
    private const int FingerprintOffset = NonceOffset + NonceBytes;
    private const int PortOffset = FingerprintOffset + 32;
    private const int NameLengthOffset = PortOffset + 2;
    private const int NameOffset = NameLengthOffset + 1;
    private const int PacketBytes = NameOffset + LanNames.MaxBytes;
    private const byte Query = 1;
    private const byte Reply = 2;

    public static async Task<List<LanPeer>> SearchAsync(CancellationToken cancellation, string? untilFingerprint = null)
    {
        var networks = LanNetwork.GetInterfaces();
        var peers = new Dictionary<string, (LanPeer Peer, bool IsVirtual, bool IsPreferred)>(StringComparer.Ordinal);
        if (networks.Length == 0) return [];
        bool anyPreferred = networks.Any(n => n.IsPreferred);

        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
        deadline.CancelAfter(ScanTimeoutMs);
        int remaining = MaxPacketsPerSearch;
        async Task SearchOnAsync(LanNetwork.Interface network)
        {
            if (network.Broadcast.Equals(IPAddress.None)) return;
            try
            {
                using var socket = new Socket(AddressFamily.InterNetwork, SocketType.Dgram, ProtocolType.Udp)
                {
                    EnableBroadcast = true
                };
                network.Bind(socket);
                var request = new byte[PacketBytes];
                "OSMLAN01"u8.CopyTo(request);
                request[KindOffset] = Query;
                RandomNumberGenerator.Fill(request.AsSpan(NonceOffset, NonceBytes));
                await socket.SendToAsync(request.AsMemory(), SocketFlags.None,
                    new IPEndPoint(network.Broadcast, Port), deadline.Token).ConfigureAwait(false);
                var buffer = new byte[PacketBytes + 1];
                var any = new IPEndPoint(IPAddress.Any, 0);
                while (!deadline.IsCancellationRequested && Volatile.Read(ref remaining) > 0)
                {
                    var result = await ReceiveAsync(socket, buffer, any, deadline.Token).ConfigureAwait(false);
                    int left = Interlocked.Decrement(ref remaining);
                    if (left <= 0) deadline.Cancel();
                    if (left < 0) return;
                    if (result.ReceivedBytes != PacketBytes || result.RemoteEndPoint is not IPEndPoint source ||
                        source.Port != Port || !network.Reaches(source.Address) ||
                        networks.Any(n => n.Address.Equals(source.Address)) || !IsPacket(buffer, Reply) ||
                        !buffer.AsSpan(NonceOffset, NonceBytes).SequenceEqual(request.AsSpan(NonceOffset, NonceBytes))) continue;

                    var peer = ParseReply(buffer, source.Address);
                    if (peer == null) continue;
                    bool stopNow = false;
                    bool shortenForHigherPriorityTarget = false;
                    lock (peers)
                    {
                        if (peers.TryGetValue(peer.Fingerprint, out var existing))
                        {
                            // Prefer explicitly preferred adapter first, then physical LAN over virtual LAN.
                            bool better = (!existing.IsPreferred && network.IsPreferred) ||
                                          (existing.IsPreferred == network.IsPreferred && existing.IsVirtual && !network.IsVirtual);
                            if (better)
                            {
                                peers[peer.Fingerprint] = (peer, network.IsVirtual, network.IsPreferred);
                                if (peer.Fingerprint == untilFingerprint &&
                                    (network.IsPreferred || (!anyPreferred && !network.IsVirtual)))
                                {
                                    stopNow = true;
                                }
                            }
                        }
                        else
                        {
                            if (peers.Count >= MaxResults) return;
                            peers[peer.Fingerprint] = (peer, network.IsVirtual, network.IsPreferred);
                            if (peers.Count >= MaxResults)
                            {
                                stopNow = true;
                            }
                            else if (peer.Fingerprint == untilFingerprint)
                            {
                                if (network.IsPreferred || (!anyPreferred && !network.IsVirtual)) stopNow = true;
                                else shortenForHigherPriorityTarget = true;
                            }
                        }
                    }
                    if (stopNow)
                    {
                        deadline.Cancel();
                        break;
                    }
                    if (shortenForHigherPriorityTarget)
                    {
                        // Give higher-priority adapter at most 120ms to reply instead of waiting the full 1.8s scan timeout.
                        try { deadline.CancelAfter(120); } catch (ObjectDisposedException) { }
                    }
                }
            }
            catch (SocketException) { }
            catch (OperationCanceledException) when (!cancellation.IsCancellationRequested) { }
        }

        await Task.WhenAll(networks.Distinct().Select(SearchOnAsync)).ConfigureAwait(false);
        cancellation.ThrowIfCancellationRequested();
        return peers.Values.Select(v => v.Peer).ToList();
    }

    public static async Task RespondAsync(Socket socket, int tcpPort, byte[] fingerprint, Func<string?> getName,
        CancellationToken cancellation)
    {
        var limit = new LanRequestLimit(32, 4, 2000);
        var request = new byte[PacketBytes + 1];
        var response = new byte[PacketBytes];
        var any = new IPEndPoint(IPAddress.Any, 0);
        long nextRefresh = 0;
        LanNetwork.Interface[] networks = [];
        while (!cancellation.IsCancellationRequested)
        {
            var received = await ReceiveAsync(socket, request, any, cancellation).ConfigureAwait(false);
            if (received.ReceivedBytes != PacketBytes || received.RemoteEndPoint is not IPEndPoint peer ||
                peer.Port < 1024 || !IsPacket(request, Query)) continue;

            long now = Environment.TickCount64;
            if (now >= nextRefresh)
            {
                networks = LanNetwork.GetInterfaces();
                nextRefresh = now + 2000;
            }

            if (!networks.Any(network => network.Reaches(peer.Address)) || !limit.TryAccept(peer.Address)) continue;
            string? name = getName();
            if (name == null) continue;
            FillReply(request, response, fingerprint, tcpPort, name);
            try
            {
                await socket.SendToAsync(response.AsMemory(), SocketFlags.None, peer, cancellation).ConfigureAwait(false);
            }
            catch (SocketException) when (!cancellation.IsCancellationRequested)
            {
            }
        }
    }

    private static async ValueTask<SocketReceiveFromResult> ReceiveAsync(Socket socket, byte[] buffer, IPEndPoint source,
        CancellationToken cancellation)
    {
        try
        {
            return await socket.ReceiveFromAsync(buffer.AsMemory(), SocketFlags.None, source, cancellation).ConfigureAwait(false);
        }
        catch (SocketException ex) when (ex.SocketErrorCode is SocketError.MessageSize or SocketError.ConnectionReset)
        {
            return default;
        }
    }

    private static bool IsPacket(byte[] packet, byte kind) =>
        packet[KindOffset] == kind && packet.AsSpan(0, KindOffset).SequenceEqual("OSMLAN01"u8);

    private static LanPeer? ParseReply(byte[] packet, IPAddress address)
    {
        int len = packet[NameLengthOffset];
        int port = BinaryPrimitives.ReadUInt16BigEndian(packet.AsSpan(PortOffset));
        if (len is <= 0 or > LanNames.MaxBytes || port == 0) return null;
        try
        {
            return new LanPeer(Convert.ToHexString(packet.AsSpan(FingerprintOffset, 32)),
                LanNames.Decode(packet.AsSpan(NameOffset, len)), address.ToString(), port, IsPaired: false, IsOnline: true);
        }
        catch (DecoderFallbackException)
        {
            return null;
        }
    }

    private static void FillReply(byte[] request, byte[] response, byte[] fingerprint, int port, string name)
    {
        Array.Clear(response);
        request.AsSpan(0, FingerprintOffset).CopyTo(response);
        response[KindOffset] = Reply;
        fingerprint.CopyTo(response, FingerprintOffset);
        BinaryPrimitives.WriteUInt16BigEndian(response.AsSpan(PortOffset), checked((ushort)port));
        var nameBytes = LanNames.Encode(name);
        response[NameLengthOffset] = (byte)nameBytes.Length;
        nameBytes.CopyTo(response, NameOffset);
    }
}
