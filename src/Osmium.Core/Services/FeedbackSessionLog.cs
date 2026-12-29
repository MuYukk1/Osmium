using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using Osmium.Core.Interop;

namespace Osmium.Core.Services;

public sealed class FeedbackSessionLog : IDisposable
{
    private readonly LoggingService _logging;
    private readonly Stopwatch _timer = Stopwatch.StartNew();
    private readonly string _prefix;
    private readonly Lock _sync = new();
    private int _lastRoute;
    private int _sampleAt;
    private bool _connected;
    private bool _ended;

    internal const string Marker = "SessionMetrics/1 ";

    internal static string Owner(string userId) =>
        Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(userId)))[..24];

    internal FeedbackSessionLog(LoggingService logging, string userId, bool host)
    {
        _logging = logging;
        var role = host ? "host" : "controller";
        _prefix = $"{Marker}{Owner(userId)} {Guid.NewGuid():N} {DateTimeOffset.UtcNow.ToUnixTimeSeconds()} {role} ";
        Write(0, [1, 1]);
    }

    private int Seconds => (int)Math.Min(_timer.Elapsed.TotalSeconds, 604800);

    private void Write(int at, int[] fields)
    {
        var line = _prefix + at + " " + string.Join(" ", fields);
        _logging.RecordSessionMetric(line);
    }

    public void Connected()
    {
        lock (_sync)
        {
            if (_ended || _connected) return;
            _connected = true;
            Write(Seconds, [5, 1]);
        }
    }

    public void Sample(in OsmiumClientStats stats) =>
        Sample(stats.TransportRoute, stats.RttMs, stats.Fps, stats.BitrateMbps, stats.PacketLossPercent);

    internal void Sample(int route, uint rtt, double fps, double mbps, double? loss = null)
    {
        lock (_sync)
        {
            if (_ended) return;
            int now = Seconds;
            if (route is >= 1 and <= 4 && route != _lastRoute)
            {
                int code = route switch { 1 => 2, 4 => 4, _ => 3 };
                Write(now, _lastRoute == 0 ? [code, 1] : [20, 1, code, 1]);
                _lastRoute = route;
            }
            if (now < _sampleAt) return;
            _sampleAt = now + 5;
            if (!double.IsFinite(fps) || !double.IsFinite(mbps)) return;
            List<int> fields = [11, (int)Math.Min(rtt, 60000u), 12, Clamp(fps, 1000), 13, Clamp(mbps * 1000, 1000000)];
            if (loss is { } value && double.IsFinite(value)) fields.AddRange([10, Clamp(value * 10, 1000)]);
            if (fps == 0 && _connected) fields.AddRange([17, 1]);
            Write(now, fields.ToArray());
        }
    }

    private static int Clamp(double value, int max) => (int)Math.Clamp(Math.Round(value), 0, max);

    public void Dispose()
    {
        lock (_sync)
        {
            if (_ended) return;
            _ended = true;
            Write(Seconds, _connected ? [6, 1] : [18, 1]);
        }
    }
}
