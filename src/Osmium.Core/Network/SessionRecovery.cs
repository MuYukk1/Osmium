using System.Diagnostics;
using System.Net.NetworkInformation;
using System.Net.Sockets;

namespace Osmium.Core.Network;

public enum SessionRouteSelection { Automatic, Direct, Relay }

public sealed class SessionRecovery : IDisposable
{
    private readonly SemaphoreSlim _changed = new(0, 1);
    private readonly Timer _timer;
    private readonly Stopwatch _online = new();
    private readonly Stopwatch _offline = new();
    private long _started;
    private long _lastChange;
    private int _revision;
    private int _lanFailures;
    private string? _lanSignature;
    private int _sampling;
    private string? _signature;
    private volatile bool _connected = true;
    private volatile bool _disposed;

    public SessionRecovery()
    {
        _timer = new Timer(Inspect, null, 0, 3000);
        NetworkChange.NetworkAddressChanged += AddressChanged;
        NetworkChange.NetworkAvailabilityChanged += AvailabilityChanged;
    }

    public int Revision => Volatile.Read(ref _revision);
    public bool RecentlyChanged => Revision != 0 && Environment.TickCount64 - Volatile.Read(ref _lastChange) < 15000;
    public bool Active => _started != 0;
    public int ElapsedSeconds => Active ? (int)((Environment.TickCount64 - _started) / 1000) : 0;
    public bool Expired => _online.Elapsed.TotalMinutes >= 3 ||
        (Active && Environment.TickCount64 - _started - _offline.ElapsedMilliseconds >= 900_000);
    public SessionRouteSelection RouteSelection { get; set; }
    public bool RelayPinned => RouteSelection == SessionRouteSelection.Relay;
    public bool RecoveringLan
    {
        get
        {
            var lan = Volatile.Read(ref _lanSignature);
            var current = Volatile.Read(ref _signature);
            return Active && lan != null && (lan.Length == 0 || string.IsNullOrEmpty(current) || lan == current);
        }
    }

    public void ObserveVideoRoute(int route)
    {
        if (route == 1) Volatile.Write(ref _lanSignature, Volatile.Read(ref _signature) ?? string.Empty);
        else if (route is 2 or 3 or 4) Volatile.Write(ref _lanSignature, null);
    }

    public void Begin()
    {
        if (!Active) _started = Environment.TickCount64;
    }

    public bool RetryLanConnection(Exception error)
    {
        if (!Active) return false;
        return error switch
        {
            LanRemoteException { ResourceKey: "Lan_ErrorAddress" } => true,
            LanRemoteException { ResourceKey: "Lan_ErrorBusy" or "Lan_ErrorMedia" } => ++_lanFailures <= 3,
            LanRemoteException or SocketException { SocketErrorCode: SocketError.ConnectionRefused } => false,
            SocketException or IOException or OperationCanceledException => ++_lanFailures <= 3,
            _ => false
        };
    }

    public void Stable()
    {
        _started = 0;
        _lanFailures = 0;
        _online.Reset();
        _offline.Reset();
    }

    private void AvailabilityChanged(object? sender, NetworkAvailabilityEventArgs args) => AddressChanged(sender, args);

    private void AddressChanged(object? sender, EventArgs args)
    {
        if (!_disposed) ThreadPool.QueueUserWorkItem(Inspect);
    }

    private void Inspect(object? state)
    {
        if (_disposed || Interlocked.Exchange(ref _sampling, 1) != 0) return;
        try
        {
            var adapters = new List<string>();
            foreach (var adapter in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (adapter.OperationalStatus != OperationalStatus.Up ||
                    adapter.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
                try
                {
                    var properties = adapter.GetIPProperties();
                    var ips = properties.UnicastAddresses
                        .Where(ip => !ip.Address.IsIPv6LinkLocal && !System.Net.IPAddress.IsLoopback(ip.Address))
                        .Select(ip => $"{ip.Address}/{ip.PrefixLength}").Order().ToArray();
                    if (ips.Length == 0) continue;
                    int index = adapter.Supports(NetworkInterfaceComponent.IPv4)
                        ? properties.GetIPv4Properties()?.Index ?? 0 : 0;
                    var gateways = properties.GatewayAddresses.Select(g => g.Address.ToString()).Order();
                    adapters.Add($"{adapter.Id}/{index}/{string.Join(",", ips)}/{string.Join(",", gateways)}");
                }
                catch (NetworkInformationException) { }
            }

            string next = string.Join("|", adapters.Order());
            _connected = adapters.Count > 0;
            var previous = Interlocked.Exchange(ref _signature, next);
            if (_disposed || previous == null || next == previous) return;
            Volatile.Write(ref _lastChange, Environment.TickCount64);
            Interlocked.Increment(ref _revision);
            if (_changed.CurrentCount == 0) _changed.Release();
        }
        catch (Exception ex) when (ex is NetworkInformationException or InvalidOperationException or NotSupportedException)
        {
            _connected = true;
        }
        finally { Volatile.Write(ref _sampling, 0); }
    }

    public async Task<bool> WaitAsync(int attempt, int cooldownMs, bool paired, CancellationToken token,
        Func<bool>? signalingReady = null)
    {
        _online.Stop();
        var wait = attempt switch { 0 => 450, 1 => 1100, 2 => 2200, _ => 4400 };
        var earliest = Environment.TickCount64 + cooldownMs;
        wait += Random.Shared.Next(wait / 4);
        while (true)
        {
            if (!paired && Expired) return false;
            // An adapter can stay up for hours while the signaling service is unreachable.
            // Keep showing wall time, but charge only registered time to the retry budget.
            if (signalingReady != null && !signalingReady()) _offline.Start();
            await _changed.WaitAsync(wait, token);
            var left = earliest - Environment.TickCount64;
            if (left > 0) await Task.Delay(TimeSpan.FromMilliseconds(left), token);
            token.ThrowIfCancellationRequested();
            if (paired || (signalingReady?.Invoke() ?? _connected)) break;
            wait = 3000;
        }
        _offline.Stop();
        if (!paired) _online.Start();
        return paired || !Expired;
    }

    public void Dispose()
    {
        _disposed = true;
        NetworkChange.NetworkAddressChanged -= AddressChanged;
        NetworkChange.NetworkAvailabilityChanged -= AvailabilityChanged;
        _timer.Dispose();
    }
}
