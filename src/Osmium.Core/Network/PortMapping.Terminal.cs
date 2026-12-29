using System.Buffers.Binary;
using System.Threading.Channels;
using Osmium.Core.Services;
using Command = Osmium.Core.Network.PortMappingWire.Command;

namespace Osmium.Core.Network;

public sealed class RemoteShellSession : IDisposable
{
    private readonly Channel<byte[]> _output = Channel.CreateBounded<byte[]>(32);
    private readonly Func<Command, uint, ReadOnlyMemory<byte>, CancellationToken, Task<bool>> _send;
    private readonly Action<RemoteShellSession, bool> _onClose;
    private int _closed;

    internal RemoteShellSession(uint id, Func<Command, uint, ReadOnlyMemory<byte>, CancellationToken, Task<bool>> send,
        Action<RemoteShellSession, bool> onClose)
    {
        Id = id;
        _send = send;
        _onClose = onClose;
    }

    internal uint Id { get; }
    internal bool Managed { get; init; }
    public uint TerminalId { get; internal set; }
    public TerminalKind Kind { get; internal set; }
    internal TaskCompletionSource<PortMappingError> Opened { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
    public ChannelReader<byte[]> Output => _output.Reader;

    internal bool ReceiveOutput(byte[] packet)
    {
        if (Opened.Task.IsCompletedSuccessfully && Opened.Task.Result == PortMappingError.None &&
            _output.Writer.TryWrite(packet[5..])) return true;
        Dispose();
        return false;
    }

    public Task<bool> WriteAsync(ReadOnlyMemory<byte> bytes, CancellationToken cancellation) =>
        Volatile.Read(ref _closed) == 0 && bytes.Length is > 0 and <= AuxTransferChannel.MaxPortPacketBytes - 5
            ? _send(Command.TerminalInput, Id, bytes, cancellation)
            : Task.FromResult(false);

    public Task<bool> ResizeAsync(uint columns, uint rows, CancellationToken cancellation)
    {
        if (Volatile.Read(ref _closed) != 0) return Task.FromResult(false);
        var dimensions = new byte[4];
        BinaryPrimitives.WriteUInt16LittleEndian(dimensions, (ushort)Math.Clamp(columns, 2u, 1000u));
        BinaryPrimitives.WriteUInt16LittleEndian(dimensions.AsSpan(2), (ushort)Math.Clamp(rows, 2u, 600u));
        return _send(Command.TerminalResize, Id, dimensions, cancellation);
    }

    internal void Close(bool notifyPeer)
    {
        if (Interlocked.Exchange(ref _closed, 1) != 0) return;
        Opened.TrySetResult(PortMappingError.SessionEnded);
        _output.Writer.TryComplete();
        _onClose(this, notifyPeer);
    }

    public void Dispose() => Close(notifyPeer: true);
}

public sealed partial class PortMappingClient
{
    private RemoteShellSession? _terminal;

    public Task<(RemoteShellSession? Session, PortMappingError Error)> StartTerminalAsync(CancellationToken cancellation) =>
        OpenShellAsync(null, cancellation);

    private async Task<(RemoteShellSession? Session, PortMappingError Error)> OpenShellAsync(byte[]? request, CancellationToken cancellation)
    {
        if (_stop.IsCancellationRequested) return (null, PortMappingError.SessionEnded);
        var terminal = new RemoteShellSession(NextId(), SendAsync, ReleaseTerminal) { Managed = request != null };
        if (Interlocked.CompareExchange(ref _terminal, terminal, null) != null)
            return (null, PortMappingError.ShellBusy);
        using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(cancellation, _stop.Token);
        bool connected = false;
        try
        {
            if (!await SendAsync(request == null ? Command.OpenTerminal : Command.AcquireTerminal,
                terminal.Id, request ?? ReadOnlyMemory<byte>.Empty, lifetime.Token)
                .ConfigureAwait(false)) return (null, PortMappingError.ShellUnavailable);
            var error = await terminal.Opened.Task.WaitAsync(TimeSpan.FromSeconds(65), lifetime.Token).ConfigureAwait(false);
            lifetime.Token.ThrowIfCancellationRequested();
            connected = error == PortMappingError.None;
            return (connected ? terminal : null, error);
        }
        catch (TimeoutException) { return (null, PortMappingError.ApprovalTimeout); }
        finally { if (!connected) terminal.Dispose(); }
    }

    private bool? ReceiveTerminal(Command command, uint id, byte[] packet)
    {
        if (ReceiveManaged(command, id, packet) is bool handled) return handled;
        if (command is not (Command.TerminalOpened or Command.TerminalOutput or Command.TerminalClosed)) return null;
        var terminal = Volatile.Read(ref _terminal);
        if (terminal == null || terminal.Id != id) return command == Command.TerminalClosed;
        switch (command)
        {
            case Command.TerminalOpened when !terminal.Managed && packet.Length == 6:
                terminal.Opened.TrySetResult(packet[5] switch
                {
                    0 => PortMappingError.None,
                    1 => PortMappingError.ShellDenied,
                    2 => PortMappingError.ShellBusy,
                    _ => PortMappingError.ShellUnavailable
                });
                return true;
            case Command.TerminalOutput when packet.Length > 5:
                return terminal.ReceiveOutput(packet);
            case Command.TerminalClosed when packet.Length == 5:
                terminal.Close(notifyPeer: false);
                return true;
            default:
                return false;
        }
    }

    private void ReleaseTerminal(RemoteShellSession terminal, bool notifyPeer)
    {
        Interlocked.CompareExchange(ref _terminal, null, terminal);
        if (notifyPeer && !_stop.IsCancellationRequested)
            _ = SendAsync(terminal.Managed ? Command.DetachTerminal : Command.TerminalClosed, terminal.Id, ReadOnlyMemory<byte>.Empty, _stop.Token);
    }
}

internal sealed partial class PortMappingHost
{
    private sealed class TerminalRequest(uint id, CancellationToken cancellation) : IDisposable
    {
        internal uint Id { get; } = id;
        internal CancellationTokenSource Lifetime { get; } = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
        internal Channel<(Command Command, byte[] Packet)> Input { get; } =
            Channel.CreateBounded<(Command, byte[])>(32);
        internal volatile bool Opened;

        public void Dispose() => Lifetime.Dispose();
    }

    private TerminalRequest? _terminal;
    private uint _lastTerminalId;

    private bool? ReceiveTerminal(Command command, uint id, byte[] packet)
    {
        if (command == Command.OpenTerminal && packet.Length == 5)
        {
            TerminalRequest? request = null;
            int error = 2;
            lock (_gate)
            {
                if (_lastTerminalId != 0 && unchecked((int)(id - _lastTerminalId)) <= 0) return true;
                if (_approveShell == null) error = 3;
                else if (!_closed && !_approvalVisible && _shellRule == null && _terminal == null && _attachment == null)
                {
                    request = new TerminalRequest(id, _stop.Token);
                    _terminal = request;
                    _lastTerminalId = id;
                    _approvalVisible = true;
                }
            }
            if (request != null) _ = Task.Run(() => RunTerminalAsync(request));
            else _ = ResultAsync(Command.TerminalOpened, id, error);
            return true;
        }
        if (command is not (Command.TerminalInput or Command.TerminalResize or Command.TerminalClosed))
            return null;
        lock (_gate)
        {
            if (_terminal is not { } request || request.Id != id) return command == Command.TerminalClosed;
            if (command == Command.TerminalClosed && packet.Length == 5)
            {
                request.Lifetime.Cancel();
                return true;
            }
            if (!request.Opened ||
                (command == Command.TerminalInput ? packet.Length <= 5 : packet.Length != 9)) return false;
            if (request.Input.Writer.TryWrite((command, packet))) return true;
            request.Lifetime.Cancel();
            return false;
        }
    }

    private async Task RunTerminalAsync(TerminalRequest request)
    {
        CancellationToken token = request.Lifetime.Token;
        try
        {
            if (!WindowsPseudoConsole.CanStart())
            {
                await ResultAsync(Command.TerminalOpened, request.Id, 3).ConfigureAwait(false);
                return;
            }

            using (var approval = CancellationTokenSource.CreateLinkedTokenSource(token))
            {
                approval.CancelAfter(TimeSpan.FromSeconds(55));
                bool authorized = await _approveShell!(true, approval.Token).ConfigureAwait(false);
                if (!authorized || approval.IsCancellationRequested)
                {
                    await ResultAsync(Command.TerminalOpened, request.Id, 1).ConfigureAwait(false);
                    return;
                }
            }

            token.ThrowIfCancellationRequested();
            using var console = WindowsPseudoConsole.Open();
            token.ThrowIfCancellationRequested();
            request.Opened = true;
            lock (_gate) _approvalVisible = false;
            if (!await ResultAsync(Command.TerminalOpened, request.Id, 0).ConfigureAwait(false)) return;

            var output = Task.Run(() => ReadTerminalAsync(request.Id, console.Output, token), token);
            var input = Task.Run(() => WriteTerminalAsync(console, request.Input.Reader, token), token);
            var desktop = WatchTerminalDesktopAsync(token);
            try
            {
                var finished = await Task.WhenAny(output, input, desktop).ConfigureAwait(false);
                await finished.ConfigureAwait(false);
            }
            finally
            {
                request.Lifetime.Cancel();
                console.Dispose();
                try { await Task.WhenAll(output, input, desktop).ConfigureAwait(false); }
                catch (Exception) when (token.IsCancellationRequested) { }
            }
        }
        catch (Exception) when (token.IsCancellationRequested) { }
        catch
        {
            if (!request.Opened) await ResultAsync(Command.TerminalOpened, request.Id, 3).ConfigureAwait(false);
        }
        finally
        {
            lock (_gate)
            {
                if (!request.Opened) _approvalVisible = false;
                _terminal = null;
            }
            request.Dispose();
            if (request.Opened && !_stop.IsCancellationRequested)
                await PortMappingWire.SendAsync(_channel, Command.TerminalClosed, request.Id,
                    ReadOnlyMemory<byte>.Empty, _stop.Token).ConfigureAwait(false);
        }
    }

    private async Task ReadTerminalAsync(uint id, Stream stream, CancellationToken token)
    {
        var buffer = new byte[AuxTransferChannel.MaxPortPacketBytes - 5];
        int read;
        while ((read = await stream.ReadAsync(buffer, token).ConfigureAwait(false)) > 0)
        {
            if (!await PortMappingWire.SendAsync(_channel, Command.TerminalOutput, id, buffer.AsMemory(0, read), token)
                .ConfigureAwait(false)) return;
        }
    }

    private static async Task WriteTerminalAsync(WindowsPseudoConsole console,
        ChannelReader<(Command Command, byte[] Packet)> input, CancellationToken token)
    {
        await foreach (var (command, packet) in input.ReadAllAsync(token).ConfigureAwait(false))
        {
            if (command == Command.TerminalResize)
                console.Resize(BinaryPrimitives.ReadUInt16LittleEndian(packet.AsSpan(5)),
                    BinaryPrimitives.ReadUInt16LittleEndian(packet.AsSpan(7)));
            else
            {
                await console.Input.WriteAsync(packet.AsMemory(5), token).ConfigureAwait(false);
                await console.Input.FlushAsync(token).ConfigureAwait(false);
            }
        }
    }

    private static async Task WatchTerminalDesktopAsync(CancellationToken token)
    {
        using var tick = new PeriodicTimer(TimeSpan.FromSeconds(1));
        while (await tick.WaitForNextTickAsync(token).ConfigureAwait(false) && WindowsPseudoConsole.IsInteractiveDesktop()) { }
    }

    private void CancelTerminal()
    {
        lock (_gate)
        {
            _terminal?.Lifetime.Cancel();
            _attachment?.Lifetime.Cancel();
            _attachment?.Lease?.Dispose();
        }
    }
}
