using System.Buffers.Binary;
using System.Net.Sockets;
using System.Text;
using Command = Osmium.Core.Network.PortMappingWire.Command;

namespace Osmium.Core.Network;

internal sealed partial class PortMappingHost : IDisposable
{
    private sealed class Connection(uint rule)
    {
        internal readonly uint Rule = rule;
        internal readonly TcpClient Socket = new();
        internal readonly TaskCompletionSource<bool> RemoteEnd = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal volatile bool Connected;
    }

    private readonly AuxTransferChannel _channel;
    private readonly Func<string, int, CancellationToken, Task<bool>> _approve;
    private readonly Func<bool, CancellationToken, Task<bool>>? _approveShell;
    private readonly CancellationTokenSource _stop = new();
    private readonly object _gate = new();
    private readonly Dictionary<uint, (string Address, int Port)> _rules = new();
    private readonly Dictionary<uint, Connection> _connections = new();
    private uint? _shellRule;
    private uint? _pendingRule;
    private bool _approvalVisible;
    private bool _closed;

    internal PortMappingHost(AuxTransferChannel channel, Func<string, int, CancellationToken, Task<bool>> approve,
        Func<bool, CancellationToken, Task<bool>>? approveShell, TerminalAccess? access = null)
    {
        _channel = channel;
        _approve = approve;
        _approveShell = approveShell;
        _access = access;
        channel.PortPacketReceived = ReceiveAsync;
    }

    private async Task<bool> ReceiveAsync(byte[] packet)
    {
        if (_stop.IsCancellationRequested || packet.Length < 5) return false;
        var command = (Command)packet[0];
        uint id = BinaryPrimitives.ReadUInt32LittleEndian(packet.AsSpan(1, 4));
        if (id == 0) return false;
        if (HandleManaged(command, id, packet) is bool managed) return managed;
        if (ReceiveTerminal(command, id, packet) is bool terminalResult) return terminalResult;

        switch (command)
        {
            case Command.Allow when packet.Length is >= 8 and <= 260:
                string address = Encoding.UTF8.GetString(packet.AsSpan(7));
                int port = BinaryPrimitives.ReadUInt16LittleEndian(packet.AsSpan(5, 2));
                bool valid = port > 0 && PortMappingClient.IsTargetAddress(address);
                lock (_gate)
                {
                    valid = valid && !_closed && !_approvalVisible && _rules.Count < 32 && !_rules.ContainsKey(id);
                    if (valid)
                    {
                        _approvalVisible = true;
                        _pendingRule = id;
                    }
                }
                _ = valid ? AuthorizeAsync(id, address, port, shell: false) : ResultAsync(Command.Allowed, id, 2);
                return true;
            case Command.AllowShell when packet.Length == 5:
                bool offer;
                lock (_gate)
                {
                    offer = _approveShell != null && !_closed && !_approvalVisible && _shellRule == null &&
                        _terminal == null && _attachment == null && !_rules.ContainsKey(id);
                    if (offer)
                    {
                        _pendingRule = id;
                        _approvalVisible = true;
                    }
                }
                _ = offer ? AuthorizeAsync(id, "127.0.0.1", 22, shell: true) : ResultAsync(Command.Allowed, id, 2);
                return true;
            case Command.Stop when packet.Length == 5:
                StopRule(id);
                return true;
            case Command.Open when packet.Length == 9:
                StartConnection(id, BinaryPrimitives.ReadUInt32LittleEndian(packet.AsSpan(5)));
                return true;
            case Command.Reset when packet.Length == 5:
                CloseConnection(id);
                return true;
        }

        Connection? connection;
        lock (_gate) _connections.TryGetValue(id, out connection);
        if (connection is not { Connected: true } || connection.RemoteEnd.Task.IsCompleted)
            return false;
        try
        {
            if (command == Command.Data && packet.Length > 5)
            {
                using var write = CancellationTokenSource.CreateLinkedTokenSource(_stop.Token);
                write.CancelAfter(TimeSpan.FromSeconds(12));
                await connection.Socket.GetStream().WriteAsync(packet.AsMemory(5), write.Token)
                    .ConfigureAwait(false);
                return true;
            }
            if (command == Command.End && packet.Length == 5)
            {
                connection.Socket.Client.Shutdown(SocketShutdown.Send);
                connection.RemoteEnd.TrySetResult(true);
                return true;
            }
        }
        catch (Exception ex) when (ex is IOException or SocketException or OperationCanceledException or
            ObjectDisposedException or InvalidOperationException)
        {
            CloseConnection(id);
        }
        return false;
    }

    private async Task AuthorizeAsync(uint id, string address, int port, bool shell)
    {
        bool allowed;
        try
        {
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(_stop.Token);
            if (shell) timeout.CancelAfter(TimeSpan.FromSeconds(55));
            allowed = shell ? await _approveShell!(false, timeout.Token).ConfigureAwait(false) :
                await _approve(address, port, timeout.Token).ConfigureAwait(false);
            allowed &= !timeout.IsCancellationRequested;
        }
        catch { allowed = false; }
        lock (_gate)
        {
            _approvalVisible = false;
            if (_closed || _pendingRule != id) return;
            _pendingRule = null;
            if (allowed)
            {
                _rules[id] = (address, port);
                if (shell) _shellRule = id;
            }
        }
        if (!await ResultAsync(Command.Allowed, id, allowed ? 0 : 1).ConfigureAwait(false))
            StopRule(id);
    }

    private void StopRule(uint id)
    {
        uint[] sockets;
        lock (_gate)
        {
            if (_pendingRule == id) _pendingRule = null;
            if (_shellRule == id) _shellRule = null;
            _rules.Remove(id);
            sockets = _connections.Where(pair => pair.Value.Rule == id).Select(pair => pair.Key).ToArray();
        }
        foreach (uint socket in sockets) CloseConnection(socket);
    }

    private void StartConnection(uint id, uint rule)
    {
        Connection? connection = null;
        (string Address, int Port) target;
        lock (_gate)
        {
            if (_connections.ContainsKey(id)) return;
            if (!_closed && _rules.TryGetValue(rule, out target) && _connections.Count < 16)
            {
                connection = new Connection(rule);
                _connections[id] = connection;
                if (_shellRule == rule) _rules.Remove(rule);
            }
            else target = default;
        }
        if (connection == null)
            _ = ResultAsync(Command.Opened, id, 2);
        else
            _ = RunAsync(id, connection, target);
    }

    private async Task RunAsync(uint id, Connection connection, (string Address, int Port) target)
    {
        bool ended = false;
        try
        {
            using var connect = CancellationTokenSource.CreateLinkedTokenSource(_stop.Token);
            connect.CancelAfter(TimeSpan.FromSeconds(7));
            await connection.Socket.ConnectAsync(target.Address, target.Port, connect.Token)
                .ConfigureAwait(false);
            connection.Connected = true;
            if (!await ResultAsync(Command.Opened, id, 0).ConfigureAwait(false)) return;
            if (await PortMappingWire.SendSocketAsync(_channel, id, connection.Socket.GetStream(), _stop.Token)
                    .ConfigureAwait(false))
                ended = await connection.RemoteEnd.Task.WaitAsync(_stop.Token).ConfigureAwait(false);
        }
        catch (Exception ex) when (ex is IOException or SocketException or OperationCanceledException or
            ObjectDisposedException or InvalidOperationException)
        {
            if (!connection.Connected && !_stop.IsCancellationRequested)
                await ResultAsync(Command.Opened, id, 2).ConfigureAwait(false);
        }
        finally
        {
            if (CloseConnection(id) && !ended && connection.Connected)
                _ = PortMappingWire.SendAsync(_channel, Command.Reset, id, ReadOnlyMemory<byte>.Empty, _stop.Token);
        }
    }

    private bool CloseConnection(uint id)
    {
        Connection? connection;
        lock (_gate)
        {
            if (!_connections.Remove(id, out connection)) return false;
        }
        connection.RemoteEnd.TrySetResult(false);
        connection.Socket.Dispose();
        return true;
    }

    private Task<bool> ResultAsync(Command command, uint id, int status) =>
        PortMappingWire.SendAsync(_channel, command, id, new byte[] { (byte)status }, _stop.Token);

    public void Dispose()
    {
        uint[] sockets;
        lock (_gate)
        {
            _closed = true;
            _pendingRule = null;
            _rules.Clear();
            sockets = _connections.Keys.ToArray();
        }
        _channel.PortPacketReceived = null;
        _stop.Cancel();
        CancelTerminal();
        foreach (uint id in sockets) CloseConnection(id);
    }
}
