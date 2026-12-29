using System.Buffers.Binary;
using System.Security.Cryptography;
using System.Threading.Channels;
using Osmium.Core.Services;

namespace Osmium.Core.Network;

public enum TerminalKind : byte { Default, PowerShell, Cmd, Shell, Git }

public sealed record TerminalInfo(uint Id, TerminalKind Kind, bool Attached, uint AgeSeconds, uint IdleSeconds);
public sealed record TerminalCatalog(byte Shells, int TimeoutMinutes, TerminalInfo[] Entries)
{
    public bool Supports(TerminalKind kind) => kind != TerminalKind.Default &&
        (Shells & (1 << ((int)kind - 1))) != 0;

    internal byte[] Encode()
    {
        byte[] data = new byte[6 + Entries.Length * 14];
        data[1] = 1;
        data[2] = Shells;
        BinaryPrimitives.WriteUInt16LittleEndian(data.AsSpan(3), (ushort)TimeoutMinutes);
        data[5] = (byte)Entries.Length;
        int i = 6;
        foreach (var item in Entries)
        {
            BinaryPrimitives.WriteUInt32LittleEndian(data.AsSpan(i), item.Id);
            data[i + 4] = (byte)item.Kind;
            data[i + 5] = item.Attached ? (byte)1 : (byte)0;
            BinaryPrimitives.WriteUInt32LittleEndian(data.AsSpan(i + 6), item.AgeSeconds);
            BinaryPrimitives.WriteUInt32LittleEndian(data.AsSpan(i + 10), item.IdleSeconds);
            i += 14;
        }
        return data;
    }

    internal static TerminalCatalog? Decode(ReadOnlySpan<byte> data)
    {
        if (data.Length < 6 || data[0] != 0 || data[1] != 1 || data[2] is 0 or > 15 ||
            data[5] > HostTerminalPool.Limit || data.Length != 6 + data[5] * 14) return null;
        int minutes = BinaryPrimitives.ReadUInt16LittleEndian(data[3..]);
        if (minutes is < 1 or > 10080) return null;
        var ids = new HashSet<uint>();
        var entries = new List<TerminalInfo>();
        for (int i = 6; i < data.Length; i += 14)
        {
            uint id = BinaryPrimitives.ReadUInt32LittleEndian(data[i..]);
            if (id == 0 || !ids.Add(id) || data[i+4] is < 1 or > 4 || data[i+5] > 1) return null;
            entries.Add(new(id, (TerminalKind)data[i+4], data[i+5] != 0,
                BinaryPrimitives.ReadUInt32LittleEndian(data[(i+6)..]),
                BinaryPrimitives.ReadUInt32LittleEndian(data[(i+10)..])));
        }
        return new(data[2], minutes, entries.ToArray());
    }
}

internal readonly record struct ShellOwner(string Device, string User, long HostLogin);
internal sealed record TerminalAccess(HostTerminalPool Pool, ShellOwner Owner, Func<bool> Current,
    Func<CancellationToken, Task<bool>>? RequestAdmin);

internal sealed class HostTerminalPool(Func<int> timeout, Func<long, bool> allowed) : IDisposable
{
    internal const int Limit = 8;
    private readonly object _gate = new();
    private readonly Dictionary<uint, HostTerminal> _items = [];
    private Timer? _sweep;
    private bool _closed;
    private int TimeoutMinutes => Math.Clamp(timeout(), 1, 10080);

    internal TerminalCatalog List(ShellOwner? owner)
    {
        Sweep();
        lock (_gate)
        {
            return new(WindowsPseudoConsole.AvailableShells(), TimeoutMinutes,
                _items.Values.Where(t => owner == null || owner == t.Owner).Select(t => t.Info).ToArray());
        }
    }

    internal HostTerminal.Lease? Acquire(ShellOwner owner, TerminalKind kind, uint existing, bool local = false)
    {
        if (!allowed(owner.HostLogin)) return null;
        Sweep();
        lock (_gate)
        {
            if (_closed) return null;
            if (existing != 0)
                return _items.TryGetValue(existing, out var previous) && (local || previous.Owner == owner) ? previous.Attach() : null;
            if (_items.Count >= Limit) return null;
            uint id;
            do { id = (uint)RandomNumberGenerator.GetInt32(1, int.MaxValue); } while (_items.ContainsKey(id));
            var terminal = new HostTerminal(owner, id, WindowsPseudoConsole.Open(kind), Remove);
            _items.Add(id, terminal);
            var lease = terminal.Attach();
            _sweep ??= new Timer(_ => Sweep(), null, 1000, 1000);
            terminal.Start();
            return lease;
        }
    }

    internal bool Terminate(ShellOwner? owner, uint id)
    {
        HostTerminal? item;
        lock (_gate)
        {
            if (!_items.TryGetValue(id, out item) || (owner != null && owner != item.Owner)) return false;
            _items.Remove(id);
        }
        item.Close();
        return true;
    }

    private void Remove(HostTerminal item)
    {
        lock (_gate)
        {
            if (_items.GetValueOrDefault(item.Id) == item) _items.Remove(item.Id);
        }
        item.Close();
    }

    private void Sweep()
    {
        HostTerminal[] current;
        lock (_gate)
        {
            if (_items.Count == 0)
            {
                _sweep?.Dispose();
                _sweep = null;
                return;
            }
            current = _items.Values.ToArray();
        }
        foreach (var item in current)
        {
            try
            {
                if (allowed(item.Owner.HostLogin) && !item.Expired(TimeoutMinutes)) continue;
            }
            catch { }
            Remove(item);
        }
    }

    public void Dispose()
    {
        HostTerminal[] items;
        lock (_gate)
        {
            _closed = true;
            items = _items.Values.ToArray();
            _items.Clear();
            _sweep?.Dispose();
            _sweep = null;
        }
        foreach (var item in items) item.Close();
    }
}

internal sealed class HostTerminal(ShellOwner owner, uint id, WindowsPseudoConsole process, Action<HostTerminal> remove)
{
    private const int HistoryLimit = 96 * 1024;
    private readonly object _gate = new();
    private readonly Queue<byte[]> _history = [];
    private int _size;
    private readonly TaskCompletionSource _prompt = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly long _created = Environment.TickCount64;
    private long _detached = Environment.TickCount64;
    private bool _closed;
    private Lease? _current;
    private readonly Channel<(Lease Source, byte[] Packet)> _input = Channel.CreateBounded<(Lease,byte[])>(32);
    internal ShellOwner Owner => owner;
    internal uint Id => id;
    internal TerminalKind Kind => process.Kind;
    internal TerminalInfo Info
    {
        get
        {
            lock (_gate)
            {
                long now = Environment.TickCount64;
                return new(id, Kind, _current != null, (uint)((now - _created) / 1000),
                    _current == null ? (uint)((now - _detached) / 1000) : 0);
            }
        }
    }

    internal bool Expired(int minutes)
    {
        lock (_gate) return _closed || (_current == null && Environment.TickCount64 - _detached >= minutes * 60000L);
    }

    internal sealed class Lease(HostTerminal parent) : IDisposable
    {
        internal uint Id => parent.Id;
        internal TerminalKind Kind => parent.Kind;
        internal readonly Channel<byte[]> Output = Channel.CreateBounded<byte[]>(48);
        internal bool Send(byte[] packet) => parent._input.Writer.TryWrite((this, packet));
        public void Dispose() => parent.Detach(this);
    }

    internal Lease? Attach()
    {
        lock (_gate)
        {
            if (_closed || _current != null) return null;
            var lease = new Lease(this);
            if (_history.Count > 0)
            {
                var bytes = new byte[_size];
                int position = 0;
                foreach (var part in _history)
                {
                    part.CopyTo(bytes, position);
                    position += part.Length;
                }
                for (var i = 0; i < bytes.Length; i += 8192)
                    lease.Output.Writer.TryWrite(bytes[i..Math.Min(bytes.Length, i + 8192)]);
            }
            return _current = lease;
        }
    }

    private void Detach(Lease source)
    {
        lock (_gate)
        {
            if (_current != source) return;
            _current = null;
            _detached = Environment.TickCount64;
            source.Output.Writer.TryComplete();
        }
    }

    internal void Start()
    {
        _ = Task.Factory.StartNew(Read, CancellationToken.None, TaskCreationOptions.LongRunning, TaskScheduler.Default);
        _ = Task.Run(WriteAsync);
    }

    private void Read()
    {
        try
        {
            var buffer = new byte[8192];
            while (true)
            {
                int length = process.Output.Read(buffer);
                if (length == 0) break;
                var bytes = buffer[..length];
                lock (_gate)
                {
                    if (_closed) break;
                    _history.Enqueue(bytes);
                    _size += length;
                    if (Kind != TerminalKind.Git || _size > 16) _prompt.TrySetResult();
                    while (_size > HistoryLimit || _history.Count > 1024) _size -= _history.Dequeue().Length;
                    if (_current is { } lease && !lease.Output.Writer.TryWrite(bytes)) Detach(lease);
                }
            }
        }
        catch (IOException) { }
        catch (ObjectDisposedException) { }
        finally { remove(this); }
    }

    private async Task WriteAsync()
    {
        try
        {
            await foreach (var (source, packet) in _input.Reader.ReadAllAsync().ConfigureAwait(false))
            {
                lock (_gate) { if (_closed || source != _current) continue; }
                if (packet[0] == (byte)PortMappingWire.Command.TerminalResize)
                    process.Resize(BinaryPrimitives.ReadUInt16LittleEndian(packet.AsSpan(5)),
                        BinaryPrimitives.ReadUInt16LittleEndian(packet.AsSpan(7)));
                else
                {
                    if (!_prompt.Task.IsCompleted)
                    {
                        try { await _prompt.Task.WaitAsync(TimeSpan.FromSeconds(5)).ConfigureAwait(false); }
                        catch (TimeoutException) { _prompt.TrySetResult(); }
                        await Task.Delay(100).ConfigureAwait(false);
                        lock (_gate) { if (_closed || source != _current) continue; }
                    }
                    await process.Input.WriteAsync(packet.AsMemory(5)).ConfigureAwait(false);
                    await process.Input.FlushAsync().ConfigureAwait(false);
                }
            }
        }
        catch (IOException) { }
        catch (ObjectDisposedException) { }
        finally { remove(this); }
    }

    internal void Close()
    {
        lock (_gate)
        {
            if (_closed) return;
            _closed = true;
            if (_current != null) Detach(_current);
            _prompt.TrySetResult();
            _input.Writer.TryComplete();
            _history.Clear();
            _size = 0;
        }
        _ = Task.Run(process.Dispose);
    }
}
