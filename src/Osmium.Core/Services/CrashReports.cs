using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Osmium.Core.Helpers;

namespace Osmium.Core.Services;

public static partial class CrashReports
{
    private static readonly string Root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "Osmium", "Diagnostics");
    private static readonly string Disabled = Path.Combine(Root, "disabled");
    private static readonly string Subject = Path.Combine(Root, "session");
    private static readonly string LaunchFile = Path.Combine(Root, "launch");
    private static readonly object Gate = new();
    private static readonly Timer Timer = new(static state => { _ = FlushAsync(); }, null, Timeout.Infinite, Timeout.Infinite);
    private static AccountService? _account;
    private static CancellationTokenSource _run = new();
    private static string? _owner;
    private static bool _optOut;
    private static bool _sending;
    private static bool _queuedDuringFlush;
    private static int _failures;
    private static bool _single;
    private static long _minute;
    private static int _count;
    private static long _retryAt;

    public static bool Enabled => !Volatile.Read(ref _optOut) && !File.Exists(Disabled);

    public static void Start(AccountService account)
    {
        lock (Gate)
        {
            if (_account == account) return;
            if (_account is not null) _account.SessionChanged -= Bind;
            else AppDomain.CurrentDomain.ProcessExit += (_, _) => EndLaunch();
            _account = account;
            account.SessionChanged += Bind;
            Bind();
        }
    }

    public static bool SetEnabled(bool value)
    {
        lock (Gate)
        {
            try
            {
                Directory.CreateDirectory(Root);
                if (value)
                {
                    if (!Enabled) ClearQueue();
                    File.Delete(Disabled);
                    Volatile.Write(ref _optOut, false);
                }
                else
                {
                    Volatile.Write(ref _optOut, true);
                    Stop();
                    DpapiStorageHelper.WriteBytesAtomic(Disabled, [1]);
                    ClearQueue();
                }
                Bind();
                return Enabled == value;
            }
            catch
            {
                return false;
            }
        }
    }

    private static void ClearQueue()
    {
        if (!Directory.Exists(Root)) return;
        foreach (var path in Directory.EnumerateFiles(Root, "*.report*")) File.Delete(path);
        File.Delete(Subject);
        File.Delete(Subject + ".tmp");
        File.Delete(LaunchFile);
        File.Delete(LaunchFile + ".tmp");
    }

    private static void Stop()
    {
        _owner = null;
        Trail.Clear();
        _failures = 0;
        _retryAt = 0;
        _single = false;
        Timer.Change(Timeout.Infinite, Timeout.Infinite);
        _run.Cancel();
        _run.Dispose();
        _run = new CancellationTokenSource();
    }

    private static void Bind()
    {
        try
        {
            var owner = Enabled ? _account?.CrashOwner : null;
            lock (Gate)
            {
                if (_owner == owner && owner != null) return;
                Stop();
                if (owner == null)
                {
                    if (Directory.Exists(Root)) ClearQueue();
                    return;
                }
                _owner = owner;
                DpapiStorageHelper.WriteBytesAtomic(Subject, Encoding.ASCII.GetBytes(owner));
                Timer.Change(8000 + Random.Shared.Next(8000), Timeout.Infinite);
                if (NativeCrashHistory.Register(LaunchFile, owner) is { } previous)
                {
                    var token = _run.Token;
                    _ = Task.Run(() => ImportNative(owner, previous, token));
                }
            }
        }
        catch {}
    }

    private static void EndLaunch()
    {
        if (!Monitor.TryEnter(Gate)) return;
        try
        {
            if (_owner is { } owner && NativeCrashHistory.Read(LaunchFile, owner)?.Pid == Environment.ProcessId)
                File.Delete(LaunchFile);
        }
        catch {}
        finally { Monitor.Exit(Gate); }
    }

    private static void ImportNative(string owner, NativeCrashHistory.Launch previous, CancellationToken token)
    {
        try
        {
            if (token.IsCancellationRequested || NativeCrashHistory.Find(previous, token) is not { } fault) return;
            lock (Gate)
            {
                if (Enabled && !token.IsCancellationRequested && _owner == owner)
                    Save(owner, CrashEvent.Encode(fault));
            }
        }
        catch {}
    }

    private static string? CaptureOwner()
    {
        if (_account != null) return _account.CrashOwner;
        if (!File.Exists(Subject) || new FileInfo(Subject).Length != 64) return null;
        string value = File.ReadAllText(Subject, Encoding.ASCII);
        return value.All(char.IsAsciiHexDigitLower) ? value : null;
    }

    public static void Capture(string stage, Exception exception, bool startup, string? platformMessage = null)
    {
        if (!Enabled || !Monitor.TryEnter(Gate, 30)) return;
        try
        {
            if (!Enabled || CaptureOwner() is not { } owner) return;
            long minute = DateTimeOffset.UtcNow.ToUnixTimeSeconds() / 60;
            if (_minute != minute) { _minute = minute; _count = 0; }
            bool fatal = stage is not ("TaskScheduler.UnobservedTaskException" or "WinUI.Resource");
            if (!fatal && ++_count > 5) return;
            Save(owner, CrashEvent.Encode(stage, exception, startup, platformMessage, fatal, SnapshotTrail()));
            if (fatal) EndLaunch();
        }
        catch {}
        finally
        {
            Monitor.Exit(Gate);
        }
    }

    private static void Save(string owner, byte[] plain)
    {
        try
        {
            if (plain.Length > 30000) return;
            var cipher = DpapiStorageHelper.ProtectBytes(plain, Encoding.ASCII.GetBytes(owner), "Osmium", false);
            if (cipher == null) return;
            Directory.CreateDirectory(Root);
            var path = Path.Combine(Root, $"{DateTime.UtcNow.Ticks}-{Guid.NewGuid():N}.report");
            DpapiStorageHelper.WriteBytesAtomic(path, cipher);
            foreach (var stale in Directory.EnumerateFiles(Root, "*.report").OrderDescending().Skip(24))
                File.Delete(stale);
            if (_sending) _queuedDuringFlush = true;
            else if (_owner == owner && _retryAt <= Environment.TickCount64)
                Timer.Change(4500 + Random.Shared.Next(3000), Timeout.Infinite);
        }
        finally { CryptographicOperations.ZeroMemory(plain); }
    }

    private static byte[] ReadBatch(string owner, List<string> files, bool single)
    {
        using var stream = new MemoryStream();
        stream.Write("{\"events\":["u8);
        foreach (var path in Directory.EnumerateFiles(Root, "*.report").Order())
        {
            if (files.Count >= (single ? 1 : 6)) break;
            byte[]? bytes = null;
            try
            {
                var file = new FileInfo(path);
                if (file.Length > 34000 || file.LastWriteTimeUtc < DateTime.UtcNow.AddDays(-7))
                {
                    file.Delete();
                    continue;
                }
                bytes = DpapiStorageHelper.UnprotectBytes(File.ReadAllBytes(path), Encoding.ASCII.GetBytes(owner));
                if (bytes == null || bytes.Length > 30000) { file.Delete(); continue; }
                using var parsed = JsonDocument.Parse(bytes);
                if (stream.Length + bytes.Length + 3 > 32768) break;
                if (files.Count > 0) stream.WriteByte((byte)',');
                stream.Write(bytes);
                files.Add(path);
            }
            catch (JsonException) { File.Delete(path); }
            catch (IOException) {}
            finally
            {
                if (bytes is not null) CryptographicOperations.ZeroMemory(bytes);
            }
        }
        stream.Write("]}"u8);
        return stream.ToArray();
    }

    private static async Task FlushAsync()
    {
        string owner;
        AccountService account;
        CancellationToken token;
        bool single;
        lock (Gate)
        {
            if (_sending || _account == null || _owner == null || !Enabled) return;
            _sending = true;
            _queuedDuringFlush = false;
            owner = _owner;
            account = _account;
            token = _run.Token;
            single = _single;
        }
        var files = new List<string>();
        byte[]? bytes = null;
        int delay = Timeout.Infinite;
        try
        {
            bytes = ReadBatch(owner, files, single);
            if (files.Count == 0 || token.IsCancellationRequested || !Enabled) return;
            var status = await account.UploadCrashesAsync(owner, bytes, token).ConfigureAwait(false);
            lock (Gate)
            {
                if (token.IsCancellationRequested) return;
                if (status == HttpStatusCode.OK || (int)status is 400 or 413 or 422)
                {
                    _single = status != HttpStatusCode.OK && files.Count > 1;
                    if (!_single) foreach (var file in files) File.Delete(file);
                    _failures = 0;
                    delay = 16000;
                }
                else delay = (int)status == 429 ? 900000 : RetryDelay();
            }
        }
        catch
        {
            lock (Gate) if (!token.IsCancellationRequested) delay = RetryDelay();
        }
        finally
        {
            if (bytes is not null) CryptographicOperations.ZeroMemory(bytes);
            lock (Gate)
            {
                _sending = false;
                if (_owner != null && Enabled)
                {
                    if (token.IsCancellationRequested || (delay < 0 && _queuedDuringFlush)) delay = 10000;
                    if (delay >= 0)
                    {
                        delay += Random.Shared.Next(5000);
                        _retryAt = Environment.TickCount64 + delay;
                        Timer.Change(delay, Timeout.Infinite);
                    }
                    else _retryAt = 0;
                }
            }
        }
    }

    private static int RetryDelay() => 15000 << Math.Min(6, ++_failures);
}
