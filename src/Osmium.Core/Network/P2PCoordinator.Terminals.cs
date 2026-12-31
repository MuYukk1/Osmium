using System.Buffers.Binary;
using Osmium.Core.Services;
using Command = Osmium.Core.Network.PortMappingWire.Command;

namespace Osmium.Core.Network;

public interface ITerminalControl
{
    Task<TerminalCatalog?> ListTerminalsAsync(CancellationToken cancellation);
    Task<bool> RequestAdminAsync(uint terminalId, CancellationToken cancellation);
    Task<(RemoteShellSession? Session, PortMappingError Error)> AcquireTerminalAsync(
        TerminalKind kind, uint terminalId, CancellationToken cancellation);
    Task<bool> TerminateTerminalAsync(uint terminalId, CancellationToken cancellation);
}

public sealed partial class P2PCoordinator
{
    public ITerminalControl LocalTerminalControl => new LocalControl(this);

    private sealed class LocalControl(P2PCoordinator owner) : ITerminalControl
    {
        private HostTerminal.Lease? _current;
        public async Task<bool> RequestAdminAsync(uint terminalId, CancellationToken cancellation)
        {
            var lease = Volatile.Read(ref _current);
            if (!Allowed || lease == null || lease.Id != terminalId) return false;
            try
            {
                return await Task.Run(() => Allowed && lease.RequestAdministrator(cancellation), cancellation)
                    .ConfigureAwait(false);
            }
            catch (Exception) { return false; }
        }

        private bool Allowed => !owner.IsHostSettingsLocked && !owner._account.IsLocked &&
            !owner._settings.IsServiceHostMode && WindowsPseudoConsole.IsInteractiveDesktop();

        public Task<TerminalCatalog?> ListTerminalsAsync(CancellationToken cancellation) =>
            Task.FromResult(Allowed ? owner._terminals.List(null) : null);

        public Task<bool> TerminateTerminalAsync(uint terminalId, CancellationToken cancellation) =>
            Task.FromResult(!cancellation.IsCancellationRequested && Allowed && owner._terminals.Terminate(null, terminalId));

        public async Task<(RemoteShellSession? Session, PortMappingError Error)> AcquireTerminalAsync(
            TerminalKind kind, uint terminalId, CancellationToken cancellation)
        {
            if (!Allowed) return (null, PortMappingError.ShellDenied);
            var identity = new ShellOwner("", "", owner._account.LoginGeneration);
            var lease = await Task.Run(() => owner._terminals.Acquire(identity, kind, terminalId, local: true),
                cancellation).ConfigureAwait(false);
            if (lease == null) return (null, PortMappingError.ShellBusy);
            if (cancellation.IsCancellationRequested || !Allowed)
            {
                lease.Dispose();
                if (terminalId == 0) owner._terminals.Terminate(identity, lease.Id);
                return (null, PortMappingError.SessionEnded);
            }
            Volatile.Write(ref _current, lease);
            var session = new RemoteShellSession(lease.Id, Write, (_, _) => lease.Dispose())
            {
                TerminalId = lease.Id, Kind = lease.Kind, Managed = true
            };
            session.Opened.TrySetResult(PortMappingError.None);
            _ = PumpAsync(session, lease, cancellation);
            return (session, PortMappingError.None);

            Task<bool> Write(Command command, uint id, ReadOnlyMemory<byte> payload, CancellationToken token)
            {
                if (token.IsCancellationRequested || !Allowed) return Task.FromResult(false);
                var packet = new byte[5 + payload.Length];
                packet[0] = (byte)command;
                BinaryPrimitives.WriteUInt32LittleEndian(packet.AsSpan(1), id);
                payload.CopyTo(packet.AsMemory(5));
                return Task.FromResult(lease.Send(packet));
            }
        }

        private async Task PumpAsync(RemoteShellSession session, HostTerminal.Lease lease, CancellationToken cancellation)
        {
            try
            {
                await foreach (var bytes in lease.Output.Reader.ReadAllAsync(cancellation).ConfigureAwait(false))
                {
                    if (!Allowed) return;
                    var packet = new byte[5 + bytes.Length];
                    bytes.CopyTo(packet, 5);
                    if (!session.ReceiveOutput(packet)) break;
                }
            }
            catch (OperationCanceledException) { }
            finally { session.Close(false); }
        }
    }
}
