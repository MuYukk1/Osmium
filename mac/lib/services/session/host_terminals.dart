import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';

import 'package:osmium_network/terminal_wire.dart';

import 'posix_terminal.dart';

typedef TerminalOwner = (String, String?);
typedef TerminalAdminRequest = Future<bool> Function(
  Future<void> released,
  bool Function() current,
);
typedef TerminalSender = Future<bool> Function(
  int command,
  int request, [
  List<int> data,
]);

class HostTerminals {
  HostTerminals(this._minutes, this._permitted);
  final int Function() _minutes;
  final bool Function() _permitted;
  final _items = <int, _Term>{};
  final _random = Random.secure();
  Timer? _timer;
  int get timeout => _minutes().clamp(1, 10080);

  TerminalList list(TerminalOwner? owner) {
    _expire();
    return TerminalList(PosixTerminal.hasGit ? 12 : 4, timeout, [
      for (final t in _items.values)
        if (owner == null || t.owner == owner) t.info,
    ]);
  }

  _Term? _acquire(TerminalOwner? owner, int id, ShellKind kind) {
    _expire();
    if (id != 0) {
      final item = _items[id];
      if (item == null ||
          (owner != null && item.owner != owner) ||
          item.lease != null) {
        return null;
      }
      return item;
    }
    if (_items.length >= 8 || (owner != null && !_permitted())) return null;
    if (kind != ShellKind.automatic &&
        kind != ShellKind.shell &&
        kind != ShellKind.git) {
      throw ShellFailure.unavailable;
    }
    final process = PosixTerminal.open(git: kind == ShellKind.git);
    if (process == null) throw ShellFailure.unavailable;
    do {
      id = _random.nextInt(0x7fffffff) + 1;
    } while (_items.containsKey(id));
    final term = _Term(
      id,
      owner,
      kind == ShellKind.git ? kind : ShellKind.shell,
      process,
    );
    _items[id] = term;
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) => _expire());
    term.start(() => terminate(null, id));
    return term;
  }

  bool terminate(TerminalOwner? owner, int id) {
    final term = _items[id];
    if (term == null || (owner != null && term.owner != owner)) return false;
    _items.remove(id);
    term.close();
    return true;
  }

  void _expire() {
    final allowed = _permitted();
    for (final entry in _items.values.toList()) {
      if ((entry.owner != null && !allowed) ||
          (entry.lease == null &&
              entry.detached.elapsed.inMinutes >= timeout)) {
        terminate(null, entry.id);
      }
    }
    if (_items.isEmpty) {
      _timer?.cancel();
      _timer = null;
    }
  }

  void clear() {
    _timer?.cancel();
    _timer = null;
    final sessions = _items.values.toList();
    _items.clear();
    for (final t in sessions) {
      t.close();
    }
  }
}

class _Term {
  _Term(this.id, this.owner, this.kind, this._base);
  final int id;
  final TerminalOwner? owner;
  final ShellKind kind;
  final PosixTerminal _base;
  PosixTerminal? _admin;
  PosixTerminal get process => _admin ?? _base;
  int _columns = 80, _rows = 24;

  void resize(int columns, int rows) {
    _columns = columns;
    _rows = rows;
    process.resize(columns, rows);
  }

  void _publish(Uint8List chunk) {
    history.add(chunk);
    bytes += chunk.length;
    while (bytes > 96 * 1024 || history.length > 1024) {
      bytes -= history.removeFirst().length;
    }
    lease?.push(chunk);
  }

  bool requestAdministrator(_Lease caller) {
    if (closed || caller != lease || caller.detached || !caller.ready || !caller.owner.allowed()) return false;
    if (_admin != null) return true;
    final child = PosixTerminal.openAdministrator();
    if (child == null) return false;
    _admin = child;
    child.resize(_columns, _rows);
    _publish(Uint8List.fromList('\x1b[?1049h\x1b[H\x1b[2J'.codeUnits));
    return true;
  }
  final age = Stopwatch()..start();
  final detached = Stopwatch()..start();
  final history = Queue<Uint8List>();
  int bytes = 0;
  bool closed = false;
  _Lease? lease;
  Timer? _readTimer;
  TerminalEntry get info => TerminalEntry(
    id,
    kind,
    lease != null,
    age.elapsed.inSeconds,
    lease == null ? detached.elapsed.inSeconds : 0,
  );

  void start(void Function() remove) {
    void drain() {
      if (closed) return;
      for (var i = 0; i < 4; i++) {
        final chunk = process.read(8192);
        if (chunk == null) {
          if (_admin != null) {
            _admin!.close();
            _admin = null;
            _base.resize(_columns, _rows);
            _publish(Uint8List.fromList('\x1b[?1049l'.codeUnits));
            continue;
          }
          remove();
          return;
        }
        if (chunk.isEmpty) break;
        _publish(chunk);
      }
      _readTimer = Timer(
        Duration(milliseconds: lease == null ? 125 : 16),
        drain,
      );
    }

    _readTimer = Timer(Duration.zero, drain);
  }

  void close() {
    if (closed) return;
    closed = true;
    _readTimer?.cancel();
    lease?.detach(notify: true);
    _admin?.close();
    _admin = null;
    _base.close();
    history.clear();
    bytes = 0;
  }
}

class _Lease {
  _Lease(this.term, this.owner, this.request) {
    term.lease = this;
    final buffer = BytesBuilder(copy: false);
    for (final bytes in term.history) {
      buffer.add(bytes);
    }
    final saved = buffer.takeBytes();
    for (int i = 0; i < saved.length; i += 8192) {
      queue.add(Uint8List.sublistView(saved, i, min(saved.length, i + 8192)));
    }
  }
  final _Term term;
  final TerminalPeer owner;
  final int request;
  final released = Completer<void>();
  final queue = Queue<Uint8List>();
  bool ready = false, writing = false, detached = false;
  Future<void> pending = Future.value();
  int queuedInput = 0;
  bool input(Uint8List packet) {
    if (!ready || detached || !owner.allowed() || queuedInput >= 32) {
      return false;
    }
    final target = term.process;
    queuedInput++;
    pending = pending
        .then((_) async {
          if (detached || !owner.allowed() || target != term.process) return;
          final b = ByteData.sublistView(packet);
          if (packet[0] == TerminalWire.resize) {
            term.resize(
              b.getUint16(5, Endian.little).clamp(2, 1000),
              b.getUint16(7, Endian.little).clamp(2, 600),
            );
          } else if (!await term.process.write(
            Uint8List.sublistView(packet, 5),
          )) {
            detach(notify: true);
          }
        })
        .catchError((Object _) {
          detach(notify: true);
        })
        .whenComplete(() {
          queuedInput--;
        });
    return true;
  }

  void push(Uint8List bytes) {
    if (queue.length >= 48) {
      detach(notify: true);
      return;
    }
    queue.add(bytes);
    unawaited(drain());
  }

  Future<void> drain() async {
    if (writing || !ready || detached) return;
    writing = true;
    try {
      while (queue.isNotEmpty && !detached) {
        if (!owner.allowed() ||
            !await owner.send(
              TerminalWire.output,
              request,
              queue.removeFirst(),
            )) {
          detach(notify: true);
          break;
        }
      }
    } catch (_) {
      detach(notify: true);
    } finally {
      writing = false;
    }
  }

  void detach({bool notify = false}) {
    if (detached) return;
    detached = true;
    released.complete();
    if (term.lease == this) {
      term.lease = null;
      term.detached
        ..reset()
        ..start();
    }
    if (owner._active == this) owner._active = null;
    queue.clear();
    if (notify && !owner.closed) {
      unawaited(owner.send(TerminalWire.closed, request));
    }
  }
}

class TerminalPeer {
  TerminalPeer(this.pool, this.owner, this.allowed, this.send, this.approve);
  final HostTerminals pool;
  final TerminalOwner? owner;
  final bool Function() allowed;
  final TerminalSender send;
  final Future<bool> Function() approve;
  bool closed = false, _approved = false, _busy = false;
  _Lease? _active;
  int _latest = 0, _pending = 0;
  TerminalAdminRequest? requestAdmin;
  final _clock = Stopwatch()..start();
  int _nextAdmin = 0;

  Future<void> _admin(int id, _Lease session) async {
    bool current() => !closed && !session.detached && session == _active && allowed();
    bool ok = false;
    try {
      final request = requestAdmin;
      if (request != null && current()) {
        ok = await request(session.released.future, current) && current() && session.term.requestAdministrator(session);
      }
    } catch (_) {
      ok = false;
    } finally {
      _busy = false;
    }
    if (current()) {
      await send(TerminalWire.adminResult, id, [ok ? 0 : 1]);
    }
  }

  bool get attached => _active != null || _busy;
  bool? receive(Uint8List packet) {
    if (closed || packet.length < 5) return null;
    final op = packet[0], b = ByteData.sublistView(packet);
    final id = b.getUint32(1, Endian.little);
    if (id == 0) return false;
    if (op == TerminalWire.detach && packet.length == 5) {
      if (_pending == id) _pending = 0;
      if (_active?.request == id) _active?.detach();
      return true;
    }
    if (op == TerminalWire.input ||
        op == TerminalWire.resize ||
        op == TerminalWire.closed) {
      final lease = _active;
      if (lease == null || lease.request != id) return null;
      if (op == TerminalWire.closed && packet.length == 5) {
        lease.detach();
        return true;
      }
      if ((op == TerminalWire.input &&
              packet.length > 5 &&
              packet.length <= 16389) ||
          (op == TerminalWire.resize && packet.length == 9)) {
        return lease.input(packet);
      }
      return false;
    }
    if (op == TerminalWire.adminRequest) {
      if (packet.length != 9 || !allowed()) return false;
      final session = _active;
      final diff = (id - _latest) & 0xffffffff;
      if (!_approved ||
          _busy ||
          _clock.elapsedMilliseconds < _nextAdmin ||
          session == null ||
          !session.ready ||
          diff == 0 ||
          diff >= 0x80000000 ||
          session.term.id != b.getUint32(5, Endian.little)) {
        unawaited(send(TerminalWire.adminResult, id, [1]));
        return true;
      }
      _busy = true;
      _latest = id;
      _nextAdmin = _clock.elapsedMilliseconds + 30000;
      unawaited(_admin(id, session));
      return true;
    }
    if (op != TerminalWire.list &&
        op != TerminalWire.open &&
        op != TerminalWire.end) {
      return null;
    }
    if (!allowed()) return false;
    if (op == TerminalWire.list && packet.length == 5) {
      unawaited(send(TerminalWire.listed, id, pool.list(owner).encode()));
      return true;
    }
    if (op != TerminalWire.open && op != TerminalWire.end) return null;
    final stop = op == TerminalWire.end;
    if (packet.length != (stop ? 9 : 10)) return false;
    final target = b.getUint32(5, Endian.little);
    final kind = stop ? 0 : packet[9];
    if (kind > 4 || (target > 0 && kind != 0) || (stop && target == 0)) {
      return false;
    }
    final delta = (id - _latest) & 0xffffffff;
    if (_latest != 0 && (delta == 0 || delta >= 0x80000000)) return true;
    _latest = id;
    if (_busy || (!stop && _active != null)) {
      unawaited(send(stop ? TerminalWire.ended : TerminalWire.opened, id, [2]));
      return true;
    }
    _busy = true;
    _pending = id;
    unawaited(_manage(id, target, ShellKind.values[kind], stop));
    return true;
  }

  Future<void> _manage(int id, int target, ShellKind kind, bool stop) async {
    final reply = stop ? TerminalWire.ended : TerminalWire.opened;
    bool current() => !closed && allowed() && _pending == id;
    _Lease? lease;
    var opened = false;
    try {
      if (!_approved) {
        final ok = await approve().timeout(
          const Duration(seconds: 55),
          onTimeout: () => false,
        );
        if (!current()) return;
        if (!ok) {
          await send(reply, id, [1]);
          return;
        }
        _approved = true;
      }
      if (!current()) return;
      if (stop) {
        final done = pool.terminate(owner, target);
        await send(reply, id, [done ? 0 : 3]);
        return;
      }
      final term = pool._acquire(owner, target, kind);
      if (term == null) {
        await send(reply, id, [2]);
        return;
      }
      final next = lease = _active = _Lease(term, this, id);
      final answer = ByteData(6)
        ..setUint32(1, term.id, Endian.little)
        ..setUint8(5, term.kind.index);
      final result = send(reply, id, answer.buffer.asUint8List());
      next.ready = true;
      opened = await result;
      if (opened && current()) unawaited(next.drain());
    } catch (_) {
      if (current()) await send(reply, id, [3]);
    } finally {
      if (lease != null && (!opened || !current())) {
        lease.detach();
        if (!opened && target == 0) pool.terminate(owner, lease.term.id);
      }
      _pending = 0;
      _busy = false;
    }
  }

  void detach() {
    _pending = 0;
    _active?.detach();
  }

  void dispose() {
    closed = true;
    detach();
  }
}
