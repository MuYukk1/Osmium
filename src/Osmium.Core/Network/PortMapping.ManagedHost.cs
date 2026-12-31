using System.Buffers.Binary;
using Osmium.Core.Services;
using Command = Osmium.Core.Network.PortMappingWire.Command;

namespace Osmium.Core.Network;

internal sealed partial class PortMappingHost
{
    private sealed class Attachment(uint id, CancellationToken stop)
    {
        internal readonly uint Id = id;
        internal readonly CancellationTokenSource Lifetime = CancellationTokenSource.CreateLinkedTokenSource(stop);
        internal HostTerminal.Lease? Lease;
        internal bool Ready;
    }

    private readonly TerminalAccess? _access;
    private Attachment? _attachment;
    private bool _approvedForTerminals;
    private uint _highestTerminalRequest;
    private long _adminCooldown;

    private async Task RequestDesktopApprovalAsync(TerminalAccess context, Attachment current, uint request,
        CancellationToken lifetime)
    {
        bool approved = false;
        try
        {
            using var deadline = CancellationTokenSource.CreateLinkedTokenSource(_stop.Token, lifetime);
            deadline.CancelAfter(TimeSpan.FromSeconds(60));
            if (context.Current() && WindowsPseudoConsole.IsInteractiveDesktop() && context.RequestAdmin != null)
            {
                approved = await context.RequestAdmin(deadline.Token).ConfigureAwait(false) &&
                    !deadline.IsCancellationRequested && context.Current() &&
                    ReferenceEquals(current, Volatile.Read(ref _attachment)) &&
                    current.Lease?.RequestAdministrator(deadline.Token) == true;
            }
        }
        catch { }
        finally
        {
            lock (_gate) _approvalVisible = false;
        }
        if (!_stop.IsCancellationRequested && context.Current() && ReferenceEquals(current, Volatile.Read(ref _attachment)))
            await ResultAsync(Command.AdminResult, request, approved ? 0 : 1).ConfigureAwait(false);
    }

    private bool? HandleManaged(Command command, uint id, byte[] packet)
    {
        if (command is Command.TerminalInput or Command.TerminalResize or Command.TerminalClosed or Command.DetachTerminal)
        {
            var access = _access;
            bool allowed = access != null && access.Current() && WindowsPseudoConsole.IsInteractiveDesktop();
            lock (_gate)
            {
                if (_attachment is not { } connection || connection.Id != id)
                    return command == Command.DetachTerminal ? true : null;
                if (command is Command.DetachTerminal or Command.TerminalClosed)
                {
                    if (packet.Length != 5) return false;
                    connection.Lifetime.Cancel();
                    connection.Lease?.Dispose();
                    if (connection.Ready) _attachment = null;
                    return true;
                }
                if (connection.Ready && access?.Current() == true && connection.Lease?.HasAdminRequest == true &&
                    !WindowsPseudoConsole.IsInteractiveDesktop()) return true;
                if (!connection.Ready || !allowed ||
                    (command == Command.TerminalInput ? packet.Length <= 5 : packet.Length != 9)) return false;
                if (connection.Lease?.Send(packet) == true) return true;
                connection.Lifetime.Cancel();
                return false;
            }
        }
        if (command == Command.AdminRequest)
        {
            if (packet.Length != 9 || _access is not { } access || !access.Current()) return false;
            uint handle = BinaryPrimitives.ReadUInt32LittleEndian(packet.AsSpan(5));
            lock (_gate)
            {
                if (!_closed && !_approvalVisible && _approvedForTerminals && _adminCooldown <= Environment.TickCount64 &&
                    _attachment is { Ready: true, Lease: { } lease } current && lease.Id == handle &&
                    !current.Lifetime.IsCancellationRequested && unchecked((int)(id - _highestTerminalRequest)) > 0)
                {
                    _highestTerminalRequest = id;
                    _adminCooldown = Environment.TickCount64 + 30000;
                    _approvalVisible = true;
                    var lifetime = current.Lifetime.Token;
                    _ = Task.Run(() => RequestDesktopApprovalAsync(access, current, id, lifetime));
                }
                else _ = ResultAsync(Command.AdminResult, id, 1);
            }
            return true;
        }
        if (command is not (Command.TerminalList or Command.AcquireTerminal or Command.TerminateTerminal)) return null;
        var context = _access;
        if (context == null || _approveShell == null || !context.Current()) return false;
        if (command == Command.TerminalList)
        {
            if (packet.Length != 5) return false;
            var snapshot = context.Pool.List(context.Owner).Encode();
            _ = PortMappingWire.SendAsync(_channel, Command.TerminalListResult, id, snapshot, _stop.Token);
            return true;
        }
        bool terminate = command == Command.TerminateTerminal;
        if (packet.Length != (terminate ? 9 : 10)) return false;
        uint target = BinaryPrimitives.ReadUInt32LittleEndian(packet.AsSpan(5));
        var kind = terminate ? TerminalKind.Default : (TerminalKind)packet[9];
        if (!Enum.IsDefined(kind) || (target != 0 && kind != TerminalKind.Default) || (terminate && target == 0)) return false;
        var result = terminate ? Command.TerminalTerminated : Command.TerminalAcquired;
        Attachment? pending = null;
        lock (_gate)
        {
            if (_highestTerminalRequest != 0 && unchecked((int)(id - _highestTerminalRequest)) <= 0) return true;
            _highestTerminalRequest = id;
            if (!_closed && !_approvalVisible && _terminal == null && _shellRule == null && (terminate || _attachment == null))
            {
                pending = new Attachment(id, _stop.Token);
                if (!terminate) _attachment = pending;
                _approvalVisible = true;
            }
        }
        if (pending == null) _ = ResultAsync(result, id, 2);
        else _ = Task.Run(() => ManageAsync(context, pending, target, kind, terminate));
        return true;
    }

    private async Task ManageAsync(TerminalAccess access, Attachment binding, uint target, TerminalKind kind, bool terminate)
    {
        var ct = binding.Lifetime.Token;
        var result = terminate ? Command.TerminalTerminated : Command.TerminalAcquired;
        bool created = false, announced = false;
        bool Current() => !ct.IsCancellationRequested && access.Current() && WindowsPseudoConsole.IsInteractiveDesktop();
        try
        {
            if (!Current() || !WindowsPseudoConsole.CanStart())
            {
                await ResultAsync(result, binding.Id, 3).ConfigureAwait(false);
                return;
            }
            if (!_approvedForTerminals)
            {
                using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
                timeout.CancelAfter(TimeSpan.FromSeconds(55));
                if (!await _approveShell!(true, timeout.Token).ConfigureAwait(false) ||
                    timeout.IsCancellationRequested || !Current())
                {
                    await ResultAsync(result, binding.Id, 1).ConfigureAwait(false);
                    return;
                }
                _approvedForTerminals = true;
            }
            if (!Current()) return;
            if (terminate)
            {
                var ok = access.Pool.Terminate(access.Owner, target);
                await ResultAsync(result, binding.Id, ok ? 0 : 3).ConfigureAwait(false);
                return;
            }
            var lease = access.Pool.Acquire(access.Owner, kind, target);
            if (lease == null)
            {
                await ResultAsync(result, binding.Id, 2).ConfigureAwait(false);
                return;
            }
            created = target == 0;
            lock (_gate)
            {
                binding.Lease = lease;
                if (ct.IsCancellationRequested || _closed || _attachment != binding) return;
                binding.Ready = true;
                _approvalVisible = false;
            }
            var answer = new byte[6];
            BinaryPrimitives.WriteUInt32LittleEndian(answer.AsSpan(1), lease.Id);
            answer[5] = (byte)lease.Kind;
            if (!Current() || !await PortMappingWire.SendAsync(_channel, result, binding.Id, answer, ct).ConfigureAwait(false)) return;
            announced = true;
            var output = SendAttachedOutputAsync(binding.Id, lease, ct);
            var accessCheck = WatchAccessAsync();
            await Task.WhenAny(output, accessCheck).ConfigureAwait(false);
            binding.Lifetime.Cancel();
            try { await Task.WhenAll(output, accessCheck).ConfigureAwait(false); }
            catch (OperationCanceledException) { }

            async Task WatchAccessAsync()
            {
                using var tick = new PeriodicTimer(TimeSpan.FromSeconds(1));
                long blockedSince = 0;
                while (await tick.WaitForNextTickAsync(ct).ConfigureAwait(false) && access.Current())
                {
                    if (WindowsPseudoConsole.IsInteractiveDesktop()) { blockedSince = 0; continue; }
                    if (!lease.HasAdminRequest) break;
                    if (blockedSince == 0) blockedSince = Environment.TickCount64;
                    if (Environment.TickCount64 - blockedSince > 60000) break;
                }
            }
        }
        catch (OperationCanceledException) { }
        catch
        {
            if (!announced && !ct.IsCancellationRequested)
                await ResultAsync(result, binding.Id, 3).ConfigureAwait(false);
        }
        finally
        {
            lock (_gate)
            {
                if (!binding.Ready) _approvalVisible = false;
                if (_attachment == binding) _attachment = null;
                binding.Lease?.Dispose();
            }
            if (created && !announced && binding.Lease is { } orphan) access.Pool.Terminate(access.Owner, orphan.Id);
            binding.Lifetime.Dispose();
            if (announced && !_stop.IsCancellationRequested)
                await PortMappingWire.SendAsync(_channel, Command.TerminalClosed, binding.Id,
                    ReadOnlyMemory<byte>.Empty, _stop.Token).ConfigureAwait(false);
        }
    }

    private async Task SendAttachedOutputAsync(uint id, HostTerminal.Lease lease, CancellationToken ct)
    {
        await foreach (var bytes in lease.Output.Reader.ReadAllAsync(ct).ConfigureAwait(false))
        {
            if (ct.IsCancellationRequested || !await PortMappingWire.SendAsync(_channel, Command.TerminalOutput,
                id, bytes, ct).ConfigureAwait(false)) break;
        }
    }
}
