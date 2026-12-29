using System.Collections.Concurrent;
using System.Text;

namespace Osmium.Core.Services;

public sealed class LoggingService : IDisposable
{
    private readonly string _logDir;
    private readonly string _logFilePath;
    private StreamWriter? _writer;
    private bool _disposed;
    private readonly object _lock = new();
    private readonly object _metricLock = new();
    private Task _metricWrites = Task.CompletedTask;
    private int _logGeneration;
    private int _queuedMetrics;
    private readonly ConcurrentQueue<string> _recentLines = new();

    public event Action<string>? LogLineAdded;

    public string LogDirectory => _logDir;
    public string CurrentLogFile => _logFilePath;

    public LoggingService(string appDataDir)
    {
        _logDir = Path.Combine(appDataDir, "logs");
        Directory.CreateDirectory(_logDir);

        PruneOldLogs();

        _logFilePath = Path.Combine(_logDir, $"Osmium-{DateTimeOffset.UtcNow.ToUnixTimeSeconds()}.log");
        lock (_lock)
        {
            OpenWriterLocked();
        }
    }

    private void OpenWriterLocked()
    {
        try
        {
            Directory.CreateDirectory(_logDir);
            var fs = new FileStream(_logFilePath, FileMode.Create, FileAccess.Write, FileShare.Read);
            _writer = new StreamWriter(fs, new UTF8Encoding(false)) { AutoFlush = true };
        }
        catch
        {
            _writer = null;
        }
    }

    public void Info(string message) => Write("INFO", message);
    public void Warn(string message) => Write("WARN", message);
    public void Error(string message) => Write("ERROR", message);
    public void RawNative(string message) => Write("NATIVE", message);

    internal void RecordSessionMetric(string message)
    {
        int generation = Volatile.Read(ref _logGeneration);
        lock (_metricLock)
        {
            if (_queuedMetrics >= 64) return;
            _queuedMetrics++;
            _metricWrites = _metricWrites.ContinueWith(_ =>
            {
                lock (_metricLock) _queuedMetrics--;
                lock (_lock)
                {
                    if (_disposed || _logGeneration != generation) return;
                    try
                    {
                        _writer?.WriteLine($"{DateTime.Now:HH:mm:ss.fff} [INFO] {message}");
                    }
                    catch (IOException) { }
                }
            }, TaskScheduler.Default);
        }
    }

    internal Task FlushSessionMetricsAsync()
    {
        lock (_metricLock) return _metricWrites;
    }

    public IReadOnlyList<string> GetRecentLines() => _recentLines.ToArray();

    public (int FileCount, long TotalBytes) GetLogStorageStats()
    {
        lock (_lock)
        {
            if (!_disposed)
            {
                try
                {
                    _writer?.Flush();
                }
                catch
                {
                }
            }
        }

        int fileCount = 0;
        long totalBytes = 0;
        try
        {
            if (!Directory.Exists(_logDir)) return (0, 0);
            foreach (var file in new DirectoryInfo(_logDir).EnumerateFiles("*", SearchOption.AllDirectories))
            {
                try
                {
                    totalBytes += file.Length;
                    fileCount++;
                }
                catch
                {
                }
            }
        }
        catch
        {
        }

        return (fileCount, totalBytes);
    }

    public (int DeletedFiles, long FreedBytes) ClearLogs()
    {
        int deletedFiles = 0;
        long freedBytes = 0;

        lock (_lock)
        {
            if (_disposed) return (0, 0);
            Interlocked.Increment(ref _logGeneration);

            try
            {
                _writer?.Dispose();
            }
            catch
            {
            }

            _writer = null;

            try
            {
                if (Directory.Exists(_logDir))
                {
                    foreach (var file in new DirectoryInfo(_logDir).EnumerateFiles("*", SearchOption.AllDirectories))
                    {
                        try
                        {
                            long size = file.Length;
                            file.Delete();
                            deletedFiles++;
                            freedBytes += size;
                        }
                        catch
                        {
                        }
                    }

                    foreach (var dir in new DirectoryInfo(_logDir)
                                 .EnumerateDirectories("*", SearchOption.AllDirectories)
                                 .OrderByDescending(d => d.FullName.Length))
                    {
                        try
                        {
                            if (!dir.EnumerateFileSystemInfos().Any())
                            {
                                dir.Delete();
                            }
                        }
                        catch
                        {
                        }
                    }
                }
            }
            catch
            {
            }

            while (_recentLines.TryDequeue(out _))
            {
            }

            OpenWriterLocked();
        }

        return (deletedFiles, freedBytes);
    }

    private void Write(string level, string message)
    {
        string line = $"{DateTime.Now:HH:mm:ss.fff} [{level}] {message}";
        _recentLines.Enqueue(line);
        while (_recentLines.Count > 300)
        {
            _recentLines.TryDequeue(out _);
        }

        lock (_lock)
        {
            if (!_disposed)
            {
                _writer?.WriteLine(line);
            }
        }

        LogLineAdded?.Invoke(line);
    }

    private void PruneOldLogs()
    {
        try
        {
            var files = new DirectoryInfo(_logDir)
                .GetFiles("Osmium-*.log")
                .OrderByDescending(f => f.CreationTimeUtc)
                .Skip(9);
            foreach (var f in files)
            {
                try
                {
                    f.Delete();
                }
                catch
                {
                }
            }
        }
        catch
        {
        }
    }

    public void Dispose()
    {
        lock (_lock)
        {
            _disposed = true;
            _writer?.Dispose();
            _writer = null;
        }
    }
}