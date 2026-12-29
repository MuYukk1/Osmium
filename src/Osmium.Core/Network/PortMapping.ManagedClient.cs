using System.Buffers.Binary;
using System.Collections.Concurrent;
using Command = Osmium.Core.Network.PortMappingWire.Command;

namespace Osmium.Core.Network;

public sealed partial class PortMappingClient : ITerminalControl
{
    private readonly ConcurrentDictionary<uint, (Command Expected, TaskCompletionSource<byte[]> Source)> _terminalQueries = [];

    public bool IsDisconnected => _stop.IsCancellationRequested;

    private async Task<byte[]?> TerminalQueryAsync(Command send, Command expected, byte[] data,
        int seconds, CancellationToken cancellation)
    {
        if (_stop.IsCancellationRequested) return null;
        uint id = NextId();
        var completion = new TaskCompletionSource<byte[]>(TaskCreationOptions.RunContinuationsAsynchronously);
        using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(cancellation, _stop.Token);
        lifetime.CancelAfter(TimeSpan.FromSeconds(seconds));
        if (!_terminalQueries.TryAdd(id, (expected, completion))) return null;
        try
        {
            if (!await SendAsync(send, id, data, lifetime.Token).ConfigureAwait(false)) return null;
            return await completion.Task.WaitAsync(lifetime.Token).ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (!cancellation.IsCancellationRequested) { return null; }
        finally { _terminalQueries.TryRemove(id, out _); }
    }

    public async Task<TerminalCatalog?> ListTerminalsAsync(CancellationToken cancellation)
    {
        var data = await TerminalQueryAsync(Command.TerminalList, Command.TerminalListResult, [], 5, cancellation)
            .ConfigureAwait(false);
        return data == null ? null : TerminalCatalog.Decode(data);
    }

    public async Task<bool> RequestAdminAsync(uint terminalId, CancellationToken cancellation)
    {
        var active = Volatile.Read(ref _terminal);
        if (terminalId == 0 || active?.TerminalId != terminalId || !active.Managed) return false;
        var request = new byte[4];
        BinaryPrimitives.WriteUInt32LittleEndian(request, terminalId);
        var response = await TerminalQueryAsync(Command.AdminRequest, Command.AdminResult,
            request, 70, cancellation).ConfigureAwait(false);
        return response is [0] && !_stop.IsCancellationRequested && ReferenceEquals(active, Volatile.Read(ref _terminal));
    }

    public async Task<bool> TerminateTerminalAsync(uint terminalId, CancellationToken cancellation)
    {
        if (terminalId == 0) return false;
        var request = new byte[4];
        BinaryPrimitives.WriteUInt32LittleEndian(request, terminalId);
        var response = await TerminalQueryAsync(Command.TerminateTerminal, Command.TerminalTerminated,
            request, 65, cancellation).ConfigureAwait(false);
        return response is [0];
    }

    public Task<(RemoteShellSession? Session, PortMappingError Error)> AcquireTerminalAsync(
        TerminalKind kind, uint terminalId, CancellationToken cancellation)
    {
        var request = new byte[5];
        BinaryPrimitives.WriteUInt32LittleEndian(request, terminalId);
        request[4] = (byte)kind;
        return OpenShellAsync(request, cancellation);
    }

    private bool? ReceiveManaged(Command command, uint id, byte[] packet)
    {
        if (command is Command.TerminalListResult or Command.TerminalTerminated or Command.AdminResult)
        {
            if (packet.Length > 123) return false;
            if (_terminalQueries.TryGetValue(id, out var query) && query.Expected == command)
                query.Source.TrySetResult(packet[5..]);
            return true;
        }
        if (command != Command.TerminalAcquired) return null;
        var shell = Volatile.Read(ref _terminal);
        if (shell == null || !shell.Managed || shell.Id != id) return true;
        if (packet.Length == 11 && packet[5] == 0 && packet[10] is >= 1 and <= 4)
        {
            shell.TerminalId = BinaryPrimitives.ReadUInt32LittleEndian(packet.AsSpan(6));
            shell.Kind = (TerminalKind)packet[10];
            if (shell.TerminalId == 0) return false;
            shell.Opened.TrySetResult(PortMappingError.None);
        }
        else
        {
            shell.Opened.TrySetResult(packet.Length == 6 ? packet[5] switch
            {
                1 => PortMappingError.ShellDenied,
                2 => PortMappingError.ShellBusy,
                _ => PortMappingError.ShellUnavailable
            } : PortMappingError.ShellUnavailable);
        }
        return true;
    }
}
