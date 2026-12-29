using System.Globalization;
using System.Text;

namespace Osmium.Core.Services;

public sealed class FeedbackRecord
{
    private static readonly int[] Limits = [0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1000, 60000, 1000, 1000000, 1, 1, 1, 1, 1, 1, 1];
    private readonly List<int[]> _events = [];
    private readonly long _started;
    private readonly string _path;
    private readonly long _offset;
    private readonly string _firstLine;
    private long _end;
    internal string Owner { get; }
    public bool IsHost { get; }
    public bool IsLegacy { get; }
    public DateTime Start => DateTimeOffset.FromUnixTimeSeconds(_started).LocalDateTime;
    public int Seconds { get; private set; }

    private FeedbackRecord(string owner, long at, bool isHost, bool legacy, string path, LogLine first)
    {
        Owner = owner;
        _started = at;
        IsHost = isHost;
        IsLegacy = legacy;
        _path = path;
        _offset = first.Start;
        _end = first.End;
        _firstLine = first.Text;
    }

    internal object Payload() => new
    {
        at = _started / 60 * 60,
        role = IsHost ? "host" : "controller",
        duration = Seconds,
        events = _events
    };

    private void Add(int offset, int code, int value = 1)
    {
        if (offset is < 0 or > 604800 || code < 1 || code >= Limits.Length || value < 0 || value > Limits[code]) return;
        if (_events.Count == 48) _events.RemoveAt(4);
        _events.Add([offset, code, value]);
        Seconds = Math.Max(Seconds, offset);
    }

    internal static IReadOnlyList<FeedbackRecord> Read(string directory, string owner)
    {
        var result = new List<FeedbackRecord>();
        if (!Directory.Exists(directory)) return result;
        foreach (var file in new DirectoryInfo(directory).EnumerateFiles("Osmium-*.log")
                     .OrderByDescending(f => f.LastWriteTimeUtc).Take(10))
        {
            try
            {
                if (file.Attributes.HasFlag(FileAttributes.ReparsePoint) ||
                    !long.TryParse(Path.GetFileNameWithoutExtension(file.Name).AsSpan(7), out long epoch) ||
                    epoch < 1577836800 || epoch > DateTimeOffset.UtcNow.ToUnixTimeSeconds() + 86400) continue;
                result.AddRange(ReadFile(file.FullName, owner, epoch));
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
            if (result.Count >= 60) break;
        }
        return result.OrderByDescending(item => item._started).Take(60).ToList();
    }

    internal byte[] ReadSource()
    {
        if (File.GetAttributes(_path).HasFlag(FileAttributes.ReparsePoint) || _end <= _offset)
            throw new InvalidDataException();
        if (_end - _offset > FeedbackUpload.MaxBytes) throw new FeedbackSizeException();
        using var stream = new FileStream(_path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        stream.Position = _offset;
        var bytes = new byte[checked((int)(_end - _offset))];
        stream.ReadExactly(bytes);
        var text = new UTF8Encoding(false, true).GetString(bytes);
        if (!text.StartsWith(_firstLine, StringComparison.Ordinal)) throw new InvalidDataException();
        return Encoding.UTF8.GetBytes(FeedbackLogSanitizer.RemovePublicIpAddresses(text));
    }

    private readonly record struct LogLine(long Start, long End, string Text);

    private static IEnumerable<LogLine> InfoLines(FileStream stream, long length)
    {
        byte[] buffer = new byte[65536];
        byte[] prefix = new byte[1024];
        int used = 0;
        long start = 0;
        while (stream.Position < length)
        {
            long position = stream.Position;
            int count = stream.Read(buffer, 0, (int)Math.Min(buffer.Length, length - position));
            if (count == 0) yield break;
            int offset = 0;
            while (offset < count)
            {
                int newline = Array.IndexOf(buffer, (byte)'\n', offset, count - offset);
                int end = newline < 0 ? count : newline;
                int take = Math.Min(prefix.Length - used, end - offset);
                Buffer.BlockCopy(buffer, offset, prefix, used, take);
                used += take;
                if (newline < 0) break;
                offset = newline + 1;
                long next = position + offset;
                if (used >= 22 && prefix.AsSpan(12, 8).SequenceEqual(" [INFO] "u8))
                    yield return new LogLine(start, next, Encoding.UTF8.GetString(prefix, 0, used).TrimEnd('\r'));
                start = next;
                used = 0;
            }
        }
    }

    private static IEnumerable<FeedbackRecord> ReadFile(string path, string owner, long epoch)
    {
        using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
        long length = stream.Length;
        var sessions = new Dictionary<string, FeedbackRecord>();
        var legacy = new List<FeedbackRecord>();
        FeedbackRecord? host = null, controller = null;
        var started = DateTimeOffset.FromUnixTimeSeconds(epoch).LocalDateTime;
        var day = started.Date;
        var lastClock = started.TimeOfDay;
        bool annotated = false;
        long latest = DateTimeOffset.UtcNow.ToUnixTimeSeconds() + 86400;
        foreach (var line in InfoLines(stream, length))
        {
            var message = line.Text.AsSpan(20);
            if (message.StartsWith(FeedbackSessionLog.Marker, StringComparison.Ordinal))
            {
                annotated = true;
                var parts = message[FeedbackSessionLog.Marker.Length..].ToString().Split(' ');
                if (parts.Length is < 7 or > 15 || parts.Length % 2 != 1 ||
                    !Guid.TryParseExact(parts[1], "N", out _) || !long.TryParse(parts[2], out long at) ||
                    at < 1577836800 || at > latest || parts[3] is not ("host" or "controller") ||
                    !int.TryParse(parts[4], out int offset)) continue;
                if (parts[0] != owner)
                {
                    foreach (var existing in sessions.Values)
                        if (existing._end == length) existing._end = line.Start;
                    continue;
                }
                if (!sessions.TryGetValue(parts[1], out var record))
                {
                    if (parts[5] != "1" || offset != 0) continue;
                    if (sessions.Count >= 60) sessions.Remove(sessions.Keys.First());
                    record = new FeedbackRecord(owner, at, parts[3] == "host", false, path, line) { _end = length };
                    sessions.Add(parts[1], record);
                }
                if (record._end < line.End) continue;
                for (int i = 5; i < parts.Length; i += 2)
                {
                    if (!int.TryParse(parts[i], out int code) || !int.TryParse(parts[i + 1], out int value)) continue;
                    record.Add(offset, code, value);
                    if (code is 6 or 18) record._end = line.End;
                }
                continue;
            }

            if (annotated || !TimeSpan.TryParseExact(line.Text.AsSpan(0, 12), @"hh\:mm\:ss\.fff", CultureInfo.InvariantCulture, out var clock)) continue;
            if (lastClock - clock > TimeSpan.FromHours(12)) day = day.AddDays(1);
            lastClock = clock;
            long stamp = new DateTimeOffset(day.Add(clock)).ToUnixTimeSeconds();
            if (stamp < 1577836800 || stamp > latest) continue;
            bool isHost = message.StartsWith("Host session mutually confirmed by both peers: ", StringComparison.Ordinal);
            if (isHost || message.StartsWith("Client session mutually confirmed by both peers: ", StringComparison.Ordinal))
            {
                var previous = isHost ? host : controller;
                if (previous != null) previous._end = line.Start;
                var entry = new FeedbackRecord(owner, stamp, isHost, true, path, line) { _end = length };
                entry.Add(0, 5);
                if (legacy.Count >= 60) legacy.RemoveAt(0);
                legacy.Add(entry);
                if (isHost) host = entry;
                else controller = entry;
            }
            else if (host != null && message.StartsWith("Host session ended (", StringComparison.Ordinal))
            {
                host.Add((int)(stamp - host._started), 6);
                host._end = line.End;
                host = null;
            }
            else if (controller != null && (message.StartsWith("Client stream ended (", StringComparison.Ordinal)
                || message.StartsWith("Embedded stream ended (", StringComparison.Ordinal)))
            {
                controller.Add((int)(stamp - controller._started), 6);
                controller._end = line.End;
                controller = null;
            }
        }
        return annotated ? sessions.Values.Where(s => s._events.Count != 0) : legacy;
    }
}
