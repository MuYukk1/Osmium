using System.ComponentModel;
using System.Diagnostics;

namespace Osmium.Core.Services;

internal sealed class SteamGameRun : IAsyncDisposable
{
    private readonly SteamInstallation _entry;
    private readonly int _session;
    private readonly string _prefix;
    private readonly HashSet<(int Pid, long Birth)> _before;
    private readonly Dictionary<(int Pid, long Birth), string> _owned = [];
    private readonly bool _startedClient;
    private (int Pid, long Birth) _client;
    private long _lastScan;
    private long _trackingUntil;
    private long _firstLaunchTime;
    private bool _watchGame;
    private bool _reused;
    private int _disposed;

    internal SteamGameRun(SteamInstallation entry, bool startedClient)
    {
        _entry = entry;
        _startedClient = startedClient;
        _prefix = Path.TrimEndingDirectorySeparator(entry.Directory) + Path.DirectorySeparatorChar;
        using var current = Process.GetCurrentProcess();
        _session = current.SessionId;
        _before = Snapshot().Keys.ToHashSet();
    }

    internal void AttachClient((int Pid, long Birth) identity)
    {
        if (_client.Pid == 0 && identity.Pid > 0) _client = identity;
    }

    internal void ExpectGame(bool reuse)
    {
        _watchGame = true;
        _reused = reuse;
        _firstLaunchTime = DateTime.UtcNow.ToFileTimeUtc();
        _trackingUntil = Environment.TickCount64 + 45000;
    }

    private Dictionary<(int Pid, long Birth), string> Snapshot()
    {
        var result = new Dictionary<(int, long), string>();
        foreach (var process in Process.GetProcesses())
        {
            using (process)
            {
                try
                {
                    string? path = QuickLaunchHostService.TryGetProcessImagePath(process.Id);
                    if (path == null || !path.StartsWith(_prefix, StringComparison.OrdinalIgnoreCase) ||
                        process.SessionId != _session || process.HasExited) continue;
                    result[(process.Id, process.StartTime.ToFileTimeUtc())] = path;
                }
                catch (Exception ex) when (ex is Win32Exception or InvalidOperationException or NotSupportedException) {}
            }
        }
        return result;
    }

    internal bool Running(out int pid)
    {
        pid = 0;
        if (!_watchGame) return false;
        var now = Environment.TickCount64;
        if (now - _lastScan >= 700 || _lastScan == 0)
        {
            _lastScan = now;
            if (now < _trackingUntil)
            {
                var live = Snapshot();
                foreach (var key in _owned.Keys.Except(live.Keys).ToArray()) _owned.Remove(key);
                if (_reused)
                    _before.IntersectWith(live.Keys);
                else
                    foreach (var pair in live)
                        if (pair.Key.Birth >= _firstLaunchTime && !_before.Contains(pair.Key))
                            _owned.TryAdd(pair.Key, pair.Value);
            }
            else
            {
                foreach (var pair in _owned.ToArray())
                {
                    using var current = OpenOwned(pair.Key, pair.Value);
                    if (current == null) _owned.Remove(pair.Key);
                }
                if (_reused) _before.IntersectWith(Snapshot().Keys);
            }
        }
        pid = _owned.Keys.FirstOrDefault().Pid;
        if (pid == 0 && _reused) pid = _before.FirstOrDefault().Pid;
        return pid > 0 || SteamClient.IsRunning(_entry.Game.Id);
    }

    private Process? OpenOwned((int Pid, long Birth) key, string path)
    {
        Process? process = null;
        try
        {
            process = Process.GetProcessById(key.Pid);
            if (!process.HasExited && process.SessionId == _session &&
                process.StartTime.ToFileTimeUtc() == key.Birth &&
                string.Equals(QuickLaunchHostService.TryGetProcessImagePath(key.Pid), path, StringComparison.OrdinalIgnoreCase))
                return process;
        }
        catch (Exception ex) when (ex is Win32Exception or InvalidOperationException or ArgumentException or NotSupportedException) {}
        process?.Dispose();
        return null;
    }

    private async Task CloseGameAsync()
    {
        if (!_watchGame || _reused) return;
        _lastScan = 0;
        Running(out _);
        var closing = new List<Process>();
        try
        {
            foreach (var pair in _owned)
            {
                var process = OpenOwned(pair.Key, pair.Value);
                if (process == null) continue;
                closing.Add(process);
                try { process.CloseMainWindow(); }
                catch (Exception ex) when (ex is Win32Exception or InvalidOperationException) {}
            }
            for (int i = 0; i < 12 && closing.Any(p => !p.HasExited); i++)
                await Task.Delay(200).ConfigureAwait(false);
            foreach (var process in closing)
            {
                try { if (!process.HasExited) process.Kill(); }
                catch (Exception ex) when (ex is Win32Exception or InvalidOperationException) {}
            }
        }
        finally { foreach (var process in closing) process.Dispose(); }
    }

    internal async Task WatchLocalAsync(bool seen)
    {
        if (!_startedClient || !_watchGame) return;
        try
        {
            int missing = 0;
            while (SteamClient.RunningClient(_entry.Client) == _client)
            {
                await Task.Delay(1800).ConfigureAwait(false);
                if (Running(out _)) { seen = true; missing = 0; }
                else if (++missing >= (seen ? 3 : 100)) break;
            }
            if (seen) await CloseClientAsync().ConfigureAwait(false);
        }
        catch (Exception) {}
    }

    private async Task CloseClientAsync()
    {
        if (!_startedClient || _client.Pid <= 0) return;
        await SteamClient.ReleaseAsync(_entry.Client, _client).ConfigureAwait(false);
    }

    public async ValueTask DisposeAsync()
    {
        if (Interlocked.Exchange(ref _disposed, 1) != 0) return;
        try { await CloseGameAsync().ConfigureAwait(false); }
        catch (Exception) {}
        try { await CloseClientAsync().ConfigureAwait(false); }
        catch (Exception) {}
    }
}
