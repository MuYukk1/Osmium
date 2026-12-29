using System.Threading.Channels;
using Osmium.Core.Interop;
using Osmium.Core.Services;

namespace Osmium.Core.Network;

internal sealed class DirectRelayRecovery : IDisposable
{
    private readonly SignalingClient _signaling;
    private readonly string _sessionId;
    private readonly IntPtr _transport;
    private readonly CancellationTokenSource _stop = new();
    private readonly Channel<RelayFallbackEventArgs> _offers =
        Channel.CreateBounded<RelayFallbackEventArgs>(new BoundedChannelOptions(4)
        {
            SingleReader = true,
            FullMode = BoundedChannelFullMode.DropOldest
        });
    private readonly Task _task;
    private CloudRelayTransport? _relay;
    private sealed record ManualRequest(TaskCompletionSource<bool> Completion, CancellationToken Deadline);
    private ManualRequest? _manualRequest;

    public RelayConnectionInfo? ConnectionInfo => Volatile.Read(ref _relay)?.ConnectionInfo;

    public DirectRelayRecovery(SignalingClient signaling, LoggingService log, string sessionId,
        byte[] sessionToken, IntPtr transport, int role, int timeout, bool automatic = true,
        Func<bool>? hasExistingRelay = null, Func<bool>? automaticEnabled = null,
        Task<RelayFallbackEventArgs>? pendingOffer = null)
    {
        _signaling = signaling;
        _sessionId = sessionId;
        _transport = transport;
        _signaling.RelayFallbackReceived += OnOffer;
        if (role == 2 && pendingOffer is { IsCompletedSuccessfully: true }) OnOffer(pendingOffer.Result);
        _task = Task.Run(async () =>
        {
            long nextRequest = 0;
            var token = _stop.Token;
            try
            {
                using var timer = new PeriodicTimer(TimeSpan.FromMilliseconds(100));
                while (await timer.WaitForNextTickAsync(token))
                {
                    int route = NativeMethods.Osmium_GetTransportRoute(transport);
                    if (route is 1 or 4)
                    {
                        nextRequest = 0;
                        Volatile.Read(ref _manualRequest)?.Completion.TrySetResult(route == 4);
                        while (_offers.Reader.TryRead(out _)) { }
                        continue;
                    }
                    int state = NativeMethods.Osmium_GetDirectRecoveryState(transport);
                    if (state == 0)
                    {
                        if (NativeMethods.Osmium_GetTransportRoute(transport) == 4) continue;
                        return;
                    }
                    var manual = Volatile.Read(ref _manualRequest);
                    bool requested = manual != null && !manual.Deadline.IsCancellationRequested &&
                        !manual.Completion.Task.IsCompleted;
                    bool recover = automatic && (automaticEnabled?.Invoke() ?? true) && state == 2;
                    if (!recover && !requested) nextRequest = 0;
                    if (ConnectionInfo != null || hasExistingRelay?.Invoke() == true)
                    {
                        while (_offers.Reader.TryRead(out _)) { }
                        continue;
                    }
                    if (_offers.Reader.TryRead(out var offer) && (role == 2 || recover || requested) &&
                        !offer.Unavailable && offer.RelayToken.Length != 0 && offer.RouteId.Length != 0)
                    {
                        bool withdrawn = false;
                        bool CanBindRelay() => !token.IsCancellationRequested &&
                            NativeMethods.Osmium_GetTransportRoute(transport) is 2 or 3 &&
                            NativeMethods.Osmium_GetDirectRecoveryState(transport) != 0;
                        bool StillNeeded()
                        {
                            if (withdrawn) return false;
                            if (role == 2 || (manual != null && !manual.Deadline.IsCancellationRequested &&
                                              !manual.Completion.Task.IsCompleted)) return true;
                            if (automatic && (automaticEnabled?.Invoke() ?? true) &&
                                NativeMethods.Osmium_GetTransportRoute(transport) == route &&
                                NativeMethods.Osmium_GetDirectRecoveryState(transport) == 2) return true;
                            withdrawn = true;
                            return false;
                        }
                        var relay = new CloudRelayTransport(transport, "Relay", log) { RecoveryRequired = StillNeeded };
                        bool connected = false;
                        try
                        {
                            using var manualLifetime = role == 1 && !recover && manual != null
                                ? CancellationTokenSource.CreateLinkedTokenSource(token, manual.Deadline)
                                : null;
                            connected = await relay.ConnectAndBindAsync(sessionToken, role, timeout,
                                manualLifetime?.Token ?? token,
                                signaling, offer, canOpen: CanBindRelay);
                            if (connected)
                            {
                                Interlocked.Exchange(ref _relay, relay)?.Dispose();
                                manual?.Completion.TrySetResult(true);
                                log.Info("Session video recovered over cloud relay");
                                continue;
                            }
                        }
                        finally
                        {
                            if (!connected) relay.Dispose();
                        }
                        if (withdrawn) nextRequest = 0;
                        continue;
                    }
                    else if (offer?.Unavailable == true && manual != null && !recover)
                    {
                        manual.Completion.TrySetResult(false);
                    }
                    long now = Environment.TickCount64;
                    if (role == 1 && (recover || requested && !manual!.Completion.Task.IsCompleted) &&
                        now >= nextRequest && signaling.IsTransportRegistered)
                    {
                        nextRequest = now + 4000;
                        await signaling.SendRelayFallbackAsync(sessionId, "video", recover && route == 3, token);
                    }
                }
            }
            catch (OperationCanceledException) when (token.IsCancellationRequested) { }
            catch (Exception ex)
            {
                log.Warn($"Session relay recovery failed ({ex.GetType().Name})");
            }
            finally
            {
                Volatile.Read(ref _manualRequest)?.Completion.TrySetResult(ConnectionInfo != null);
            }
        });
    }

    public async Task<bool> RequestRelayAsync()
    {
        if (_task.IsCompleted) return ConnectionInfo != null;
        if (NativeMethods.Osmium_GetTransportRoute(_transport) == 1) return false;
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(45));
        var request = new ManualRequest(new(TaskCreationOptions.RunContinuationsAsynchronously), timeout.Token);
        if (Interlocked.CompareExchange(ref _manualRequest, request, null) is { } current)
            return await current.Completion.Task;
        try
        {
            if (_task.IsCompleted) request.Completion.TrySetResult(ConnectionInfo != null);
            return await request.Completion.Task.WaitAsync(timeout.Token);
        }
        catch (OperationCanceledException) when (timeout.IsCancellationRequested)
        {
            request.Completion.TrySetResult(false);
            return false;
        }
        finally
        {
            Interlocked.CompareExchange(ref _manualRequest, null, request);
        }
    }

    private void OnOffer(RelayFallbackEventArgs offer)
    {
        if (offer.Channel == "video" && offer.SessionId.Equals(_sessionId, StringComparison.OrdinalIgnoreCase))
            _offers.Writer.TryWrite(offer);
    }

    public void Dispose()
    {
        _signaling.RelayFallbackReceived -= OnOffer;
        _stop.Cancel();
        _task.GetAwaiter().GetResult();
        _relay?.Dispose();
        _stop.Dispose();
    }
}
