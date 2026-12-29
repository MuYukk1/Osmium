using System.Buffers;
using System.Buffers.Binary;
using System.Collections.Concurrent;
using System.Net;
using System.Net.Http;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Threading.Channels;
using Osmium.Core.Interop;
using Osmium.Core.Services;

namespace Osmium.Core.Network;

public sealed record RelayConnectionInfo(string Endpoint, string Location, string NodeLabel, string Isp, string Protocol);

internal enum RelayStartupPhase { Allocating, Queued, Connecting, WaitingForPeer }

internal readonly record struct RelayWait(RelayStartupPhase Phase, long DeadlineMs, RelayQueueStatus? Queue)
{
    internal static void Report(Action<RelayWait>? progress, RelayStartupPhase phase, long deadlineMs,
        RelayQueueStatus? queue = null) => progress?.Invoke(new(phase, deadlineMs, queue));
}

public sealed class CloudRelayTransport : IDisposable
{
    public const int RecoveryTimeoutSeconds = 30;

    private const int MaxPacketBytes = 32768;
    private const int MaxBatchPayloadBytes = 36864;
    private const int DefaultMaxQueuedVideoBytes = 512 * 1024;
    private const int DefaultMaxSendWindowBytes = 1024 * 1024;
    private const int DefaultSilenceTimeoutMs = 4000;
    private const int MaxQueuedAudioPackets = 8;
    private const int MaxIncomingFrameBytes = 131072;
    private const int SocketBufferBytes = 1024 * 1024;

    private static int s_maxQueuedVideoBytes = DefaultMaxQueuedVideoBytes;
    private static int s_maxSendWindowBytes = DefaultMaxSendWindowBytes;
    private static int s_silenceTimeoutMs = DefaultSilenceTimeoutMs;

    public static void ConfigureAdvancedTuning(int maxQueuedVideoKb, int maxSendWindowKb, int silenceTimeoutMs)
    {
        Volatile.Write(ref s_maxQueuedVideoBytes, Math.Clamp(maxQueuedVideoKb, 128, 2048) * 1024);
        Volatile.Write(ref s_maxSendWindowBytes, Math.Clamp(maxSendWindowKb, 256, 4096) * 1024);
        Volatile.Write(ref s_silenceTimeoutMs, Math.Clamp(silenceTimeoutMs, 2000, 15000));
    }

    private readonly IntPtr _nativeTransport;
    private readonly LoggingService _log;
    private readonly string _relayLabel;
    private HttpsRelayChannel _ws = CreateSocket();
    private readonly CancellationTokenSource _cts = new();
    private TaskCompletionSource<bool> _peerReadyTcs = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private string? _authenticatedRouteId;

    private readonly ConcurrentQueue<(byte[] Buf, int Len)> _ctrlQueue = new();
    private readonly object _audioQueueLock = new();
    private readonly Queue<(byte[] Buf, int Len)> _audioQueue = new();
    private int _queuedAudioCount;
    private readonly RelayVideoQueue _videoQueue = new();
    private RelaySendWindow _sendWindow = new(Volatile.Read(ref s_maxSendWindowBytes));
    private bool _flowControl;
    private bool _isHost;
    private long _lastAckBytes;
    private long _lastAckMs;
    private long _pendingAckBytes;
    private long _receivedAtRouteStart;
    private readonly SemaphoreSlim _sendSignal = new(0, 1);
    private int _signalPending;
    private int _disposed;

    private long _diagTxBytes;
    private long _diagRxBatches;
    private long _diagRxBytes;
    private long _diagRxOverflows;
    private long _diagPushFails;
    private long _diagMaxSendMs;
    private long _diagLastLogMs;
    private long _lastRelayReceiveMs;

    private OsmiumRelaySendDelegate? _sendDelegate;
    private Task? _sendTask;
    private Task? _recvTask;
    private Task? _routeTask;

    internal Action<RelayWait>? StartupProgress { get; init; }
    internal Func<bool>? RecoveryRequired { get; init; }
    internal bool StartupTimedOut { get; private set; }

    private RelayConnectionInfo? _connectionInfo;
    public RelayConnectionInfo? ConnectionInfo => Volatile.Read(ref _disposed) == 0
        ? Volatile.Read(ref _connectionInfo)
        : null;
    public string EndpointLabel => ConnectionInfo is { Location.Length: > 0 } info
        ? $"{info.Location} ({_relayLabel})"
        : _relayLabel;

    public CloudRelayTransport(IntPtr nativeTransport, string endpointLabel, LoggingService log)
    {
        _nativeTransport = nativeTransport;
        _relayLabel = string.IsNullOrWhiteSpace(endpointLabel) ? "Relay" : endpointLabel;
        _log = log;
    }

    private static HttpsRelayChannel CreateSocket() => new();

    internal static bool HasVideoEndpoint(RelayFallbackEventArgs route) =>
        route.Channel == "video" && !route.Unavailable && route.RelayToken.Length == 64 &&
        route.RelayToken.All(char.IsAsciiHexDigit) && RelayEndpoint(route, 2) != null;

    private static Uri? RelayEndpoint(RelayFallbackEventArgs route, int localRole)
    {
        bool audio = route.Channel == "audio";
        string path = audio ? route.AudioRelayPath : route.RelayPath;
        if (!Uri.TryCreate(path, UriKind.Absolute, out var endpoint) ||
            endpoint.Scheme is not ("https" or "wss") || endpoint.UserInfo.Length != 0 ||
            endpoint.Query.Length != 0 || endpoint.Fragment.Length != 0 ||
            endpoint.AbsolutePath != (audio ? "/relay-audio" : "/relay") ||
            string.IsNullOrWhiteSpace(route.RouteId)) return null;
        string role = localRole == 2 ? "host" : "client";
        return new UriBuilder(endpoint)
        {
            Query = $"sessionId={Uri.EscapeDataString(route.SessionId)}&role={role}&routeId={Uri.EscapeDataString(route.RouteId)}&flow=1"
        }.Uri;
    }

    public Task<bool> ConnectAndBindAsync(
        byte[] sessionToken16,
        int localRole,
        int peerReadyTimeoutMs,
        CancellationToken ct,
        SignalingClient signaling,
        RelayFallbackEventArgs allocation,
        Func<bool>? canOpen = null)
    {
        var ready = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        _routeTask = FollowAllocationsAsync(signaling, allocation, sessionToken16, localRole, peerReadyTimeoutMs,
            ready, ct, canOpen);
        return ready.Task;
    }

    private async Task FollowAllocationsAsync(SignalingClient signaling, RelayFallbackEventArgs first,
        byte[] sessionToken, int localRole, int timeoutMs, TaskCompletionSource<bool> ready, CancellationToken startup,
        Func<bool>? canOpen)
    {
        var updates = Channel.CreateBounded<RelayFallbackEventArgs>(new BoundedChannelOptions(8)
        {
            FullMode = BoundedChannelFullMode.DropOldest, SingleReader = true
        });

        void OnRoute(RelayFallbackEventArgs update)
        {
            if (update.SessionId.Equals(first.SessionId, StringComparison.OrdinalIgnoreCase) &&
                update.Channel == first.Channel)
                updates.Writer.TryWrite(update);
        }

        signaling.RelayFallbackReceived += OnRoute;
        using var sessionLifetime = CancellationTokenSource.CreateLinkedTokenSource(_cts.Token);
        void OnSessionEnded(string sessionId, string _, string __)
        {
            if (!sessionId.Equals(first.SessionId, StringComparison.OrdinalIgnoreCase)) return;
            try { sessionLifetime.Cancel(); } catch (ObjectDisposedException) { }
        }
        signaling.SessionEnded += OnSessionEnded;
        bool CanStart() => !startup.IsCancellationRequested && canOpen?.Invoke() != false &&
            RecoveryRequired?.Invoke() != false;
        PreparedRelay? prepared = null;
        try
        {
            using var initialCancellation = startup.Register(() => ready.TrySetResult(false));
            var seen = new HashSet<string>();
            var route = signaling.LatestRelayRoute(first);
            bool wasConnected = false;
            bool? preparedFlow = null;
            while (!sessionLifetime.IsCancellationRequested && !route.Unavailable && seen.Add(route.RouteId))
            {
                if (!wasConnected && !CanStart()) break;
                using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(sessionLifetime.Token);
                var ticket = route.Channel == "audio" ? route.AudioRelayToken : route.RelayToken;
                var next = NextRouteAsync(updates.Reader, seen, lifetime.Token);
                string failureReason = "unknown";
                if (RelayEndpoint(route, localRole) is { } uri && !string.IsNullOrEmpty(ticket))
                {
                    using var initial = wasConnected ? null :
                        CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token, startup);
                    var opening = ConnectPathAsync(uri, sessionToken, localRole, timeoutMs, initial?.Token ?? lifetime.Token,
                        lifetime.Token, signaling, route, ticket, preparedFlow, wasConnected ? null : canOpen,
                        progress: wasConnected ? null : StartupProgress,
                        canVerify: wasConnected || RecoveryRequired == null ? null : CanStart);
                    if (await Task.WhenAny(opening, next) == opening && await opening)
                    {
                        wasConnected = true;
                        ready.TrySetResult(true);
                        if (route.Replacement) signaling.ActivatePreparedRelay(route);
                        await ReportRouteAsync(signaling, route, "ready");
                        Task watchdog = WaitForRelaySilenceAsync(lifetime.Token);
                        Task ended = await Task.WhenAny(_recvTask!, _sendTask!, next, watchdog);
                        while (ended == next && await next is { Replacement: true } replacement)
                        {
                            using var preparation = CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token);
                            var openingReplacement = PrepareReplacementAsync(replacement, signaling, localRole, preparation.Token);
                            var completed = await Task.WhenAny(openingReplacement, _recvTask!, _sendTask!, watchdog);
                            if (completed != openingReplacement) preparation.Cancel();
                            prepared = await openingReplacement;
                            if (prepared != null)
                            {
                                if (await signaling.WaitForRelaySwitchCommitAsync(replacement, lifetime.Token)) break;
                                prepared.Socket.Dispose();
                                prepared = null;
                            }

                            seen.Add(replacement.RouteId);
                            await ReportRouteAsync(signaling, replacement, "failed");
                            next = NextRouteAsync(updates.Reader, seen, lifetime.Token);
                            if (completed != openingReplacement) { ended = completed; break; }
                            ended = await Task.WhenAny(_recvTask!, _sendTask!, next, watchdog);
                        }
                        failureReason = ended == watchdog ? "media_timeout" :
                            _ws.RemoteClosed ? "transport_closed" : "relay_unreachable";
                    }

                    lifetime.Cancel();
                    _ws.Abort();
                    await opening;
                    Volatile.Write(ref _connectionInfo, null);
                    if (_recvTask != null && _sendTask != null)
                        await Task.WhenAll(_recvTask, _sendTask);
                }

                lifetime.Cancel();
                RelayFallbackEventArgs? queued = await next;
                if (!wasConnected && !CanStart()) break;
                if (wasConnected && (queued == null || queued.Unavailable) && !sessionLifetime.IsCancellationRequested)
                {
                    queued = await RecoverRelayAsync(signaling, route, updates.Reader, seen, failureReason, sessionLifetime.Token);
                }
                else if (queued == null && !sessionLifetime.IsCancellationRequested)
                {
                    await ReportRouteAsync(signaling, route, "failed");
                    using var wait = CancellationTokenSource.CreateLinkedTokenSource(sessionLifetime.Token);
                    try
                    {
                        var pending = signaling.WaitForRelayAllocationAsync(
                            NextRouteAsync(updates.Reader, seen, wait.Token), route.SessionId, route.Channel,
                            wait.Token, StartupProgress);
                        while (RecoveryRequired != null && !pending.IsCompleted && !wait.IsCancellationRequested)
                        {
                            if (!CanStart()) wait.Cancel();
                            else await Task.WhenAny(pending, Task.Delay(100, wait.Token));
                        }
                        queued = await pending;
                    }
                    catch (TimeoutException)
                    {
                        StartupTimedOut = true;
                    }
                    finally
                    {
                        wait.Cancel();
                    }
                }

                if (queued == null) break;

                _ws.Dispose();
                // Transfer ownership only after the old send and receive loops have stopped.
                _ws = prepared?.Socket ?? CreateSocket();
                preparedFlow = prepared?.FlowControl;
                prepared = null;
                _recvTask = _sendTask = null;
                _authenticatedRouteId = null;
                _peerReadyTcs = new(TaskCreationOptions.RunContinuationsAsynchronously);
                Volatile.Write(ref _flowControl, false);
                _sendWindow = new(Volatile.Read(ref s_maxSendWindowBytes));
                _lastAckMs = _lastAckBytes = 0;
                _receivedAtRouteStart = Interlocked.Read(ref _diagRxBytes);
                Interlocked.Exchange(ref _pendingAckBytes, 0);
                DrainAndReturnPooledQueues();
                route = queued;
            }
        }
        catch (OperationCanceledException)
        {
        }
        finally
        {
            Volatile.Write(ref _connectionInfo, null);
            prepared?.Socket.Dispose();
            signaling.SessionEnded -= OnSessionEnded;
            signaling.RelayFallbackReceived -= OnRoute;
            ready.TrySetResult(false);
        }
    }

    private async Task WaitForRelaySilenceAsync(CancellationToken ct)
    {
        int silenceTimeoutMs = Volatile.Read(ref s_silenceTimeoutMs);
        while (Environment.TickCount64 - Interlocked.Read(ref _lastRelayReceiveMs) < silenceTimeoutMs)
            await Task.Delay(500, ct);
        _log.Warn($"Cloud relay is no longer receiving data ({_relayLabel}); requesting a replacement.");
    }

    private static async Task<RelayFallbackEventArgs?> RecoverRelayAsync(SignalingClient signaling,
        RelayFallbackEventArgs failed, ChannelReader<RelayFallbackEventArgs> updates, HashSet<string> seen, string reason,
        CancellationToken ct)
    {
        using var recovery = CancellationTokenSource.CreateLinkedTokenSource(ct);
        recovery.CancelAfter(TimeSpan.FromSeconds(RecoveryTimeoutSeconds));
        var next = NextRouteAsync(updates, seen, recovery.Token, ignoreUnavailable: true);
        while (!next.IsCompleted && !recovery.IsCancellationRequested)
        {
            if (signaling.State == SignalingConnectionState.Connected)
            {
                await signaling.SendRelayRouteStatusAsync(failed, "failed", recovery.Token, reason);
                if (!next.IsCompleted)
                    await signaling.SendRelayFallbackAsync(failed.SessionId, failed.Channel, recovery.Token);
            }
            await Task.WhenAny(next, Task.Delay(2500, recovery.Token));
        }
        return await next;
    }

    private static async Task<RelayFallbackEventArgs?> NextRouteAsync(ChannelReader<RelayFallbackEventArgs> updates,
        HashSet<string> seen, CancellationToken ct, bool ignoreUnavailable = false)
    {
        try
        {
            while (await updates.WaitToReadAsync(ct))
                if (updates.TryRead(out var route) && (route.Unavailable ? !ignoreUnavailable :
                                                       (!string.IsNullOrEmpty(route.RouteId) &&
                                                        !seen.Contains(route.RouteId))))
                    return route;
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
        }

        return null;
    }

    private static async Task ReportRouteAsync(SignalingClient signaling, RelayFallbackEventArgs route, string status)
    {
        try
        {
            await signaling.SendRelayRouteStatusAsync(route, status).WaitAsync(TimeSpan.FromSeconds(2));
        }
        catch
        {
        }
    }

    private static void ArmTimeout(CancellationTokenSource timeout, int milliseconds, Action<RelayWait>? progress,
        RelayStartupPhase phase = RelayStartupPhase.Connecting)
    {
        long deadline = Environment.TickCount64 + milliseconds;
        timeout.CancelAfter(milliseconds);
        RelayWait.Report(progress, phase, deadline);
    }

    private async Task<bool> ConnectPathAsync(Uri relayUri, byte[] sessionToken16, int localRole,
        int peerReadyTimeoutMs, CancellationToken ct, CancellationToken connectionLifetime,
        SignalingClient signaling, RelayFallbackEventArgs allocation, string ticket,
        bool? preparedFlow = null, Func<bool>? canOpen = null, Action<RelayWait>? progress = null,
        Func<bool>? canVerify = null)
    {
        if (progress != null) StartupTimedOut = false;
        try
        {
            using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct, _cts.Token);
            _isHost = localRole == 2;
            if (preparedFlow == null)
            {
                if (canOpen?.Invoke() == false) return false;
                await OpenRelaySocketAsync(_ws, relayUri, allocation, ticket, linked.Token, progress);
                using var verification = CancellationTokenSource.CreateLinkedTokenSource(linked.Token);
                ArmTimeout(verification, 15_000, progress);
                try
                {
                    if (!await AuthenticateNodeAsync(_ws, signaling, allocation, verification.Token, canVerify)) return false;
                }
                catch (OperationCanceledException) when (progress != null && verification.IsCancellationRequested &&
                                                           !linked.IsCancellationRequested)
                {
                    StartupTimedOut = true;
                    throw;
                }
            }
            _authenticatedRouteId = allocation.RouteId;

            bool BindNative()
            {
                if (_sendDelegate != null) return true;
                if (linked.IsCancellationRequested || canOpen?.Invoke() == false) return false;
                _sendDelegate = OnNativeSendRelay;
                if (NativeMethods.Osmium_EnableTransportRelay(
                        _nativeTransport,
                        sessionToken16,
                        localRole,
                        _sendDelegate,
                        _relayLabel) == 0)
                {
                    _sendDelegate = null;
                    _log.Warn("Osmium_EnableTransportRelay returned 0");
                    return false;
                }
                return true;
            }

            if (preparedFlow is bool flowControl)
            {
                if (!_ws.Open) return false;
                Volatile.Write(ref _flowControl, flowControl);
                if (!CompletePeerReady(BindNative)) return false;
            }
            _recvTask = Task.Run(() => ReceiveLoopAsync(BindNative, connectionLifetime));
            _sendTask = Task.Run(async () =>
            {
                try
                {
                    if (await _peerReadyTcs.Task.WaitAsync(connectionLifetime))
                        await SendLoopAsync(connectionLifetime);
                }
                catch (OperationCanceledException) when (connectionLifetime.IsCancellationRequested)
                {
                }
            });
            SignalSendLoop();

            using var peerTimeout = new CancellationTokenSource();
            ArmTimeout(peerTimeout, Math.Max(2000, peerReadyTimeoutMs),
                progress, RelayStartupPhase.WaitingForPeer);
            using var waitLinked = CancellationTokenSource.CreateLinkedTokenSource(linked.Token, peerTimeout.Token);
            using var reg = waitLinked.Token.Register(() => _peerReadyTcs.TrySetResult(false));

            bool ready = await _peerReadyTcs.Task;
            if (!ready)
            {
                if (progress != null) StartupTimedOut = peerTimeout.IsCancellationRequested && !linked.IsCancellationRequested;
                _log.Warn(RelayDiagnostics.FormatFailure(relayUri, localRole, "peer_ready_timeout",
                    _ws.HttpStatusCode, _ws.HttpResponseHeaders, null));
                return false;
            }

            var node = allocation.Node;
            var info = new RelayConnectionInfo($"{relayUri.Scheme}://{relayUri.Host}:{relayUri.Port}",
                node?.Location ?? string.Empty, node?.Label ?? string.Empty, node?.Isp ?? string.Empty, _ws.Protocol);
            Volatile.Write(ref _connectionInfo, info);
            _log.Info($"CloudRelayTransport connected ({(localRole == 2 ? "host" : "client")}): " +
                      $"{EndpointLabel}, endpoint={info.Endpoint}, node={info.NodeLabel}, isp={info.Isp}");
            return true;
        }
        catch (Exception ex)
        {
            if (progress != null && ex is TimeoutException) StartupTimedOut = true;
            _log.Warn(RelayDiagnostics.FormatFailure(relayUri, localRole, "connect",
                _ws.HttpStatusCode, _ws.HttpResponseHeaders, ex));
            return false;
        }
    }

    private static async Task OpenRelaySocketAsync(HttpsRelayChannel channel, Uri relayUri,
        RelayFallbackEventArgs? allocation, string? ticket, CancellationToken ct, Action<RelayWait>? progress = null)
    {
        using var connectTimeout = new CancellationTokenSource();
        ArmTimeout(connectTimeout, 8_000, progress);
        using var connectLinked =
            CancellationTokenSource.CreateLinkedTokenSource(ct, connectTimeout.Token);
        var verifiedRelayIp = IPAddress.TryParse(allocation?.Node?.Address, out var address) &&
                              address.AddressFamily == AddressFamily.InterNetwork ? address : null;

        var handler = new SocketsHttpHandler
        {
            Proxy = LocalProxyPolicy.Instance,
            UseProxy = verifiedRelayIp == null,
            AllowAutoRedirect = false,
            UseCookies = false,
            ConnectCallback = async (context, token) =>
            {
                string host = context.DnsEndPoint.Host;
                int port = context.DnsEndPoint.Port;
                if (verifiedRelayIp != null)
                {
                    if (!string.Equals(host, relayUri.IdnHost, StringComparison.OrdinalIgnoreCase) || port != relayUri.Port)
                        throw new InvalidOperationException("Relay endpoint changed");
                    var relaySocket = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp)
                    {
                        NoDelay = true,
                        SendBufferSize = SocketBufferBytes,
                        ReceiveBufferSize = SocketBufferBytes
                    };
                    try
                    {
                        await relaySocket.ConnectAsync(verifiedRelayIp, port, token);
                        return new NetworkStream(relaySocket, ownsSocket: true);
                    }
                    catch
                    {
                        relaySocket.Dispose();
                        throw;
                    }
                }
                Socket socket;
                try
                {
                    IPAddress[] v4Addrs;
                    if (IPAddress.TryParse(host, out var parsed))
                    {
                        v4Addrs = parsed.AddressFamily == AddressFamily.InterNetwork ? [parsed] : [];
                    }
                    else
                    {
                        v4Addrs = await Dns.GetHostAddressesAsync(host, AddressFamily.InterNetwork, token);
                    }

                    if (v4Addrs.Length > 0)
                    {
                        socket = await StaggeredTcpConnect.ConnectAsync(v4Addrs, port,
                            () => new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp)
                            {
                                NoDelay = true,
                                SendBufferSize = SocketBufferBytes,
                                ReceiveBufferSize = SocketBufferBytes
                            }, token);
                        return new NetworkStream(socket, ownsSocket: true);
                    }
                }
                catch when (!token.IsCancellationRequested)
                {
                }

                socket = new Socket(SocketType.Stream, ProtocolType.Tcp)
                {
                    NoDelay = true,
                    SendBufferSize = SocketBufferBytes,
                    ReceiveBufferSize = SocketBufferBytes
                };
                try
                {
                    await socket.ConnectAsync(context.DnsEndPoint, token);
                    return new NetworkStream(socket, ownsSocket: true);
                }
                catch
                {
                    socket.Dispose();
                    throw;
                }
            }
        };
        try
        {
            await channel.ConnectAsync(relayUri, handler, ticket, connectLinked.Token, verifiedRelayIp);
        }
        catch (Exception ex) when (progress != null && connectTimeout.IsCancellationRequested &&
                                   !ct.IsCancellationRequested)
        {
            throw new TimeoutException("Opening the relay socket timed out.", ex);
        }
    }

    private sealed record PreparedRelay(HttpsRelayChannel Socket, bool FlowControl, RelayFallbackEventArgs Route);

    private async Task<PreparedRelay?> PrepareReplacementAsync(RelayFallbackEventArgs route,
        SignalingClient signaling, int localRole, CancellationToken ct)
    {
        var ticket = route.Channel == "audio" ? route.AudioRelayToken : route.RelayToken;
        if (RelayEndpoint(route, localRole) is not { } uri || string.IsNullOrEmpty(ticket)) return null;
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(10));
        var socket = CreateSocket();
        bool prepared = false;
        try
        {
            await OpenRelaySocketAsync(socket, uri, route, ticket, timeout.Token);
            if (!await AuthenticateNodeAsync(socket, signaling, route, timeout.Token)) return null;

            var buffer = new byte[512];
            int size = 0;
            while (size < buffer.Length)
            {
                var part = await socket.ReceiveAsync(buffer.AsMemory(size), timeout.Token);
                if (part.MessageType != RelayMessageType.Text) return null;
                size += part.Count;
                if (!part.EndOfMessage) continue;
                using var json = JsonDocument.Parse(buffer.AsMemory(0, size));
                var message = json.RootElement;
                if (message.GetProperty("type").GetString() != "relay_peer_ready" ||
                    message.GetProperty("routeId").GetString() != route.RouteId) return null;
                prepared = true;
                return new PreparedRelay(socket, message.TryGetProperty("flowControl", out var flow) &&
                    flow.ValueKind == JsonValueKind.True, route);
            }
        }
        catch (Exception ex) when (ex is IOException or OperationCanceledException or
                                   HttpRequestException or JsonException or InvalidOperationException or KeyNotFoundException)
        {
        }
        finally
        {
            if (!prepared) socket.Dispose();
        }
        return null;
    }

    private static async Task<bool> AuthenticateNodeAsync(HttpsRelayChannel socket, SignalingClient signaling, RelayFallbackEventArgs route,
        CancellationToken ct, Func<bool>? canVerify = null)
    {
        var challenge = new byte[512];
        int length = 0;
        while (length < challenge.Length)
        {
            var result = await socket.ReceiveAsync(challenge.AsMemory(length), ct);
            if (result.MessageType != RelayMessageType.Text) return false;
            length += result.Count;
            if (!result.EndOfMessage) continue;
            using var json = JsonDocument.Parse(challenge.AsMemory(0, length));
            var root = json.RootElement;
            if (root.GetProperty("type").GetString() != "relay_auth_challenge" ||
                root.GetProperty("routeId").GetString() != route.RouteId) return false;
            var proof = root.GetProperty("proof").GetString();
            return proof?.Length == 64 && !ct.IsCancellationRequested && canVerify?.Invoke() != false &&
                await signaling.VerifyRelayProofAsync(route, proof, ct);
        }

        return false;
    }

    private int OnNativeSendRelay(IntPtr dataPtr, int length, int dropGroupId)
    {
        if (Volatile.Read(ref _disposed) != 0 || dataPtr == IntPtr.Zero || length <= 0 || length > MaxPacketBytes)
        {
            return 0;
        }

        if (!_ws.Open)
        {
            return 0;
        }


        int result = 1;
        if (dropGroupId == 0)
        {
            byte[] rented = ArrayPool<byte>.Shared.Rent(length);
            Marshal.Copy(dataPtr, rented, 0, length);
            _ctrlQueue.Enqueue((rented, length));
        }
        else if (dropGroupId == -1)
        {
            byte[] rentedAudio = ArrayPool<byte>.Shared.Rent(length);
            Marshal.Copy(dataPtr, rentedAudio, 0, length);
            lock (_audioQueueLock)
            {
                while (_audioQueue.Count >= MaxQueuedAudioPackets)
                {
                    var staleAudio = _audioQueue.Dequeue();
                    ArrayPool<byte>.Shared.Return(staleAudio.Buf);
                }

                _audioQueue.Enqueue((rentedAudio, length));
                Volatile.Write(ref _queuedAudioCount, _audioQueue.Count);
            }
        }
        else
        {
            result = _videoQueue.Enqueue(dataPtr, length, dropGroupId, Environment.TickCount64,
                Volatile.Read(ref s_maxQueuedVideoBytes), _sendWindow.QueueBudgetMs);
            if (result == 0) return 0;
        }

        SignalSendLoop();
        return result;
    }

    private void SignalSendLoop()
    {
        if (Interlocked.Exchange(ref _signalPending, 1) == 0)
        {
            try
            {
                _sendSignal.Release();
            }
            catch (ObjectDisposedException)
            {
            }
        }
    }

    private bool TryDequeueAudioPacket(out (byte[] Buf, int Len) item)
    {
        if (Volatile.Read(ref _queuedAudioCount) == 0)
        {
            item = default;
            return false;
        }

        lock (_audioQueueLock)
        {
            if (_audioQueue.Count > 0)
            {
                item = _audioQueue.Dequeue();
                Volatile.Write(ref _queuedAudioCount, _audioQueue.Count);
                return true;
            }

            Volatile.Write(ref _queuedAudioCount, 0);
        }

        item = default;
        return false;
    }

    private bool TryDequeueVideoChunk(int offset, out (byte[] Buf, int Len) item)
    {
        bool flow = _isHost && Volatile.Read(ref _flowControl);
        int available = flow ? Math.Min(MaxBatchPayloadBytes, _sendWindow.Available) - offset : int.MaxValue;
        return _videoQueue.TryDequeue(available, Environment.TickCount64, flow ? _sendWindow.QueueBudgetMs : 0,
            out item);
    }

    private async Task SendLoopAsync(CancellationToken ct)
    {
        byte[] batchBuf = new byte[MaxBatchPayloadBytes + MaxPacketBytes + 16];

        async Task SendBatchAsync(int length)
        {
            long start = Environment.TickCount64;
            if (_isHost) _sendWindow.Sent(length, start);
            await _ws.SendAsync(new ArraySegment<byte>(batchBuf, 0, length), RelayMessageType.Binary, ct);
            Interlocked.Add(ref _diagTxBytes, length);
            Volatile.Write(ref _diagMaxSendMs,
                Math.Max(Volatile.Read(ref _diagMaxSendMs), Environment.TickCount64 - start));
            MaybeLogRelayDiag(start);
        }

        try
        {
            while (!ct.IsCancellationRequested && _ws.Open)
            {
                await _sendSignal.WaitAsync(ct);
                Interlocked.Exchange(ref _signalPending, 0);

                while (!ct.IsCancellationRequested && _ws.Open)
                {
                    long ack = Interlocked.Exchange(ref _pendingAckBytes, 0);
                    if (ack != 0)
                    {
                        byte[] text =
                            Encoding.UTF8.GetBytes(
                                FormattableString.Invariant($"{{\"type\":\"relay_ack\",\"bytes\":{ack}}}"));
                        await _ws.SendAsync(new ArraySegment<byte>(text), RelayMessageType.Text, ct);
                    }

                    int offset = 0;


                    while (_ctrlQueue.TryDequeue(out var ctrl))
                    {
                        try
                        {
                            int needed = 2 + ctrl.Len;
                            if (offset > 0 && offset + needed > MaxBatchPayloadBytes)
                            {
                                await SendBatchAsync(offset);
                                offset = 0;
                            }

                            BinaryPrimitives.WriteUInt16LittleEndian(batchBuf.AsSpan(offset, 2), (ushort)ctrl.Len);
                            Buffer.BlockCopy(ctrl.Buf, 0, batchBuf, offset + 2, ctrl.Len);
                            offset += needed;
                        }
                        finally
                        {
                            ArrayPool<byte>.Shared.Return(ctrl.Buf);
                        }

                        if (offset >= MaxBatchPayloadBytes)
                        {
                            break;
                        }
                    }


                    while (offset < MaxBatchPayloadBytes && TryDequeueAudioPacket(out var aud))
                    {
                        try
                        {
                            int needed = 2 + aud.Len;
                            if (offset > 0 && offset + needed > MaxBatchPayloadBytes)
                            {
                                await SendBatchAsync(offset);
                                offset = 0;
                            }

                            BinaryPrimitives.WriteUInt16LittleEndian(batchBuf.AsSpan(offset, 2), (ushort)aud.Len);
                            Buffer.BlockCopy(aud.Buf, 0, batchBuf, offset + 2, aud.Len);
                            offset += needed;
                        }
                        finally
                        {
                            ArrayPool<byte>.Shared.Return(aud.Buf);
                        }
                    }


                    while (offset < MaxBatchPayloadBytes &&
                           _ctrlQueue.IsEmpty &&
                           Volatile.Read(ref _queuedAudioCount) == 0 &&
                           TryDequeueVideoChunk(offset, out var vid))
                    {
                        try
                        {
                            int needed = 2 + vid.Len;
                            if (offset > 0 && offset + needed > MaxBatchPayloadBytes)
                            {
                                await SendBatchAsync(offset);
                                offset = 0;
                            }

                            BinaryPrimitives.WriteUInt16LittleEndian(batchBuf.AsSpan(offset, 2), (ushort)vid.Len);
                            Buffer.BlockCopy(vid.Buf, 0, batchBuf, offset + 2, vid.Len);
                            offset += needed;
                        }
                        finally
                        {
                            ArrayPool<byte>.Shared.Return(vid.Buf);
                        }

                        if (!_ctrlQueue.IsEmpty || Volatile.Read(ref _queuedAudioCount) > 0)
                        {
                            break;
                        }
                    }

                    if (offset == 0)
                    {
                        break;
                    }

                    await SendBatchAsync(offset);
                }
            }
        }
        catch (OperationCanceledException)
        {
        }
        catch (Exception ex)
        {
            if (Volatile.Read(ref _disposed) == 0)
            {
                _log.Warn($"CloudRelayTransport send loop ended: {ex.Message}");
            }
        }
    }

    private async Task ReceiveLoopAsync(Func<bool> bindNative, CancellationToken ct)
    {
        byte[] recvBuf = new byte[65536];
        using var frameMs = new MemoryStream(65536);
        Interlocked.Exchange(ref _lastRelayReceiveMs, Environment.TickCount64);
        try
        {
            while (!ct.IsCancellationRequested && _ws.Open)
            {
                RelayRead result = await _ws.ReceiveAsync(new ArraySegment<byte>(recvBuf), ct);
                Interlocked.Exchange(ref _lastRelayReceiveMs, Environment.TickCount64);
                if (result.MessageType == RelayMessageType.Close)
                {
                    _peerReadyTcs.TrySetResult(false);
                    return;
                }

                if (result.EndOfMessage)
                {
                    if (result.MessageType == RelayMessageType.Binary && result.Count >= 10)
                    {
                        if (_authenticatedRouteId != null &&
                            (!_peerReadyTcs.Task.IsCompletedSuccessfully || !_peerReadyTcs.Task.Result)) return;
                        if (!CompletePeerReady(bindNative)) return;
                        Interlocked.Increment(ref _diagRxBatches);
                        RecordReceivedBatch(result.Count);
                        if (Volatile.Read(ref _disposed) == 0)
                        {
                            if (NativeMethods.Osmium_PushTransportRelayBatch(_nativeTransport, recvBuf, result.Count) ==
                                0)
                            {
                                Interlocked.Increment(ref _diagPushFails);
                            }
                        }

                        MaybeLogRelayDiag(Environment.TickCount64);
                    }
                    else if (result.MessageType == RelayMessageType.Text && result.Count > 0)
                    {
                        string text = Encoding.UTF8.GetString(recvBuf, 0, result.Count);
                        HandleControlText(text, bindNative);
                    }

                    continue;
                }

                frameMs.SetLength(0);
                bool overflowed = false;
                if (result.Count > 0)
                {
                    frameMs.Write(recvBuf, 0, result.Count);
                }

                while (!result.EndOfMessage)
                {
                    result = await _ws.ReceiveAsync(new ArraySegment<byte>(recvBuf), ct);
                    Interlocked.Exchange(ref _lastRelayReceiveMs, Environment.TickCount64);
                    if (result.MessageType == RelayMessageType.Close)
                    {
                        _peerReadyTcs.TrySetResult(false);
                        return;
                    }

                    if (!overflowed)
                    {
                        if (frameMs.Length + result.Count > MaxIncomingFrameBytes)
                        {
                            overflowed = true;
                            frameMs.SetLength(0);
                        }
                        else if (result.Count > 0)
                        {
                            frameMs.Write(recvBuf, 0, result.Count);
                        }
                    }
                }

                if (overflowed)
                {
                    long ov = Interlocked.Increment(ref _diagRxOverflows);
                    if (ov <= 5 || (ov % 20) == 0)
                    {
                        _log.Warn(
                            $"CloudRelayTransport incoming WS frame exceeded {MaxIncomingFrameBytes} bytes (overflows={ov})");
                    }

                    continue;
                }

                if (result.MessageType == RelayMessageType.Text)
                {
                    if (frameMs.Length > 0)
                    {
                        string text = Encoding.UTF8.GetString(frameMs.GetBuffer(), 0, (int)frameMs.Length);
                        HandleControlText(text, bindNative);
                    }

                    continue;
                }

                if (result.MessageType == RelayMessageType.Binary && frameMs.Length >= 10)
                {
                    if (_authenticatedRouteId != null &&
                        (!_peerReadyTcs.Task.IsCompletedSuccessfully || !_peerReadyTcs.Task.Result)) return;
                    if (!CompletePeerReady(bindNative)) return;
                    Interlocked.Increment(ref _diagRxBatches);
                    RecordReceivedBatch((int)frameMs.Length);
                    if (Volatile.Read(ref _disposed) == 0)
                    {
                        if (NativeMethods.Osmium_PushTransportRelayBatch(_nativeTransport, frameMs.GetBuffer(),
                                (int)frameMs.Length) == 0)
                        {
                            Interlocked.Increment(ref _diagPushFails);
                        }
                    }

                    MaybeLogRelayDiag(Environment.TickCount64);
                }
            }
        }
        catch (OperationCanceledException)
        {
        }
        catch (Exception ex)
        {
            if (Volatile.Read(ref _disposed) == 0)
            {
                _log.Warn($"CloudRelayTransport receive loop ended: {ex.Message}");
            }
        }
        finally
        {
            _peerReadyTcs.TrySetResult(false);
        }
    }

    private void RecordReceivedBatch(int bytes)
    {
        long received = Interlocked.Add(ref _diagRxBytes, bytes) - _receivedAtRouteStart;
        if (_isHost || !Volatile.Read(ref _flowControl)) return;
        long now = Environment.TickCount64;
        if (now - _lastAckMs < 12 && received - _lastAckBytes < 16 * 1024) return;
        _lastAckMs = now;
        _lastAckBytes = received;
        Interlocked.Exchange(ref _pendingAckBytes, received);
        SignalSendLoop();
    }

    private void MaybeLogRelayDiag(long nowMs)
    {
        long prev = Volatile.Read(ref _diagLastLogMs);
        if (prev != 0 && nowMs - prev < 2000) return;
        if (Interlocked.CompareExchange(ref _diagLastLogMs, nowMs, prev) != prev) return;

        long txBytes = Interlocked.Read(ref _diagTxBytes);
        long rxBytes = Interlocked.Read(ref _diagRxBytes);
        long rxBatches = Interlocked.Read(ref _diagRxBatches);
        var video = _videoQueue.TakeStats();
        long ov = Interlocked.Read(ref _diagRxOverflows);
        long pushFails = Interlocked.Read(ref _diagPushFails);
        long maxSendMs = Interlocked.Exchange(ref _diagMaxSendMs, 0);
        _log.Info(
            $"CloudRelay diag ({EndpointLabel}): txBytes={txBytes}, rxBytes={rxBytes} (batches={rxBatches}), qVidB={video.Bytes}, flow={Volatile.Read(ref _flowControl)}, inFlight={(_isHost && Volatile.Read(ref _flowControl) ? _sendWindow.InFlight : 0)}, maxSendMs={maxSendMs}, dropP={video.Dropped}, evictKey={video.EvictedKeys}, rxOverflow={ov}, pushFail={pushFails}, windowB={_sendWindow.Limit}, ackMs={_sendWindow.AckMs}, maxQueueMs={video.PeakAgeMs}, budgetMs={_sendWindow.QueueBudgetMs}, expired={video.Expired}, needKey={video.NeedsKey}");
    }

    private bool CompletePeerReady(Func<bool> bindNative)
    {
        if (_peerReadyTcs.Task.IsCompletedSuccessfully) return _peerReadyTcs.Task.Result;
        _peerReadyTcs.TrySetResult(Volatile.Read(ref _disposed) == 0 && bindNative());
        return _peerReadyTcs.Task.Result;
    }

    private void HandleControlText(string text, Func<bool> bindNative)
    {
        try
        {
            using var doc = JsonDocument.Parse(text);
            var root = doc.RootElement;
            if (!root.TryGetProperty("type", out var type)) return;
            if (type.GetString() == "relay_peer_ready")
            {
                if (_authenticatedRouteId != null && (!root.TryGetProperty("routeId", out var readyRoute) ||
                                                      readyRoute.GetString() != _authenticatedRouteId)) return;
                Volatile.Write(ref _flowControl,
                    root.TryGetProperty("flowControl", out var flow) && flow.ValueKind == JsonValueKind.True);
                CompletePeerReady(bindNative);
            }
            else if (_isHost && Volatile.Read(ref _flowControl) && type.GetString() == "relay_ack" &&
                     root.TryGetProperty("bytes", out var bytes) && bytes.TryGetInt64(out long received) &&
                     _sendWindow.Acknowledge(received, Environment.TickCount64))
            {
                SignalSendLoop();
            }
        }
        catch
        {
        }
    }

    private void DrainAndReturnPooledQueues()
    {
        while (_ctrlQueue.TryDequeue(out var hi))
        {
            ArrayPool<byte>.Shared.Return(hi.Buf);
        }

        lock (_audioQueueLock)
        {
            while (_audioQueue.Count > 0)
            {
                var aud = _audioQueue.Dequeue();
                ArrayPool<byte>.Shared.Return(aud.Buf);
            }

            Volatile.Write(ref _queuedAudioCount, 0);
        }

        _videoQueue.Reset();
    }

    public void Dispose()
    {
        if (Interlocked.Exchange(ref _disposed, 1) != 0) return;
        Volatile.Write(ref _connectionInfo, null);
        _peerReadyTcs.TrySetResult(false);

        try
        {
            _cts.Cancel();
        }
        catch
        {
        }

        try
        {
            if (_ws.Open)
            {
                _ws.Abort();
            }
        }
        catch
        {
        }

        try
        {
            _routeTask?.Wait(3500);
        }
        catch
        {
        }

        try
        {
            _recvTask?.Wait(300);
        }
        catch
        {
        }

        try
        {
            _sendTask?.Wait(300);
        }
        catch
        {
        }

        DrainAndReturnPooledQueues();
        _ws.Dispose();
        _sendSignal.Dispose();
        _cts.Dispose();
        _sendDelegate = null;
    }
}
