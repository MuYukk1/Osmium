import 'dart:async';
import 'dart:typed_data';

enum ShellKind { automatic, powerShell, cmd, shell, git }

enum ShellFailure { denied, busy, unavailable, ended, timeout }

class TerminalEntry {
  const TerminalEntry(this.id, this.kind, this.attached, this.age, this.idle);
  final int id, age, idle;
  final ShellKind kind;
  final bool attached;
}

class TerminalList {
  const TerminalList(this.mask, this.minutes, this.rows);
  final int mask, minutes;
  final List<TerminalEntry> rows;
  bool supports(ShellKind kind) =>
      kind != ShellKind.automatic && mask & (1 << (kind.index - 1)) != 0;
  static TerminalList? parse(Uint8List data) {
    if (data.length < 6 ||
        data[0] != 0 ||
        data[1] != 1 ||
        data[2] == 0 ||
        data[2] > 15 ||
        data[5] > 8 ||
        data.length != 6 + data[5] * 14)
      return null;
    final b = ByteData.sublistView(data);
    final minutes = b.getUint16(3, Endian.little);
    if (minutes < 1 || minutes > 10080) return null;
    final rows = <TerminalEntry>[];
    final ids = <int>{};
    for (var off = 6; off < data.length; off += 14) {
      final id = b.getUint32(off, Endian.little);
      if (id == 0 ||
          !ids.add(id) ||
          data[off + 4] < 1 ||
          data[off + 4] > 4 ||
          data[off + 5] > 1)
        return null;
      rows.add(
        TerminalEntry(
          id,
          ShellKind.values[data[off + 4]],
          data[off + 5] == 1,
          b.getUint32(off + 6, Endian.little),
          b.getUint32(off + 10, Endian.little),
        ),
      );
    }
    return TerminalList(data[2], minutes, rows);
  }

  Uint8List encode() {
    final b = ByteData(6 + rows.length * 14);
    b.setUint8(1, 1);
    b.setUint8(2, mask);
    b.setUint16(3, minutes, Endian.little);
    b.setUint8(5, rows.length);
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i], off = 6 + 14 * i;
      b.setUint32(off, row.id, Endian.little);
      b.setUint8(off + 4, row.kind.index);
      b.setUint8(off + 5, row.attached ? 1 : 0);
      b.setUint32(off + 6, row.age, Endian.little);
      b.setUint32(off + 10, row.idle, Endian.little);
    }
    return b.buffer.asUint8List();
  }
}

abstract final class TerminalWire {
  static const legacyOpen = 10,
      legacyOpened = 11,
      input = 12,
      output = 13,
      resize = 14,
      closed = 15,
      list = 16,
      listed = 17,
      open = 18,
      opened = 19,
      detach = 20,
      end = 21,
      ended = 22,
      adminRequest = 23,
      adminResult = 24;
  static Uint8List packet(int command, int id, [List<int> payload = const []]) {
    final out = Uint8List(5 + payload.length)..[0] = command;
    ByteData.sublistView(out).setUint32(1, id, Endian.little);
    out.setAll(5, payload);
    return out;
  }
}

class TerminalLink {
  TerminalLink(this._send, this._allocate);
  final FutureOr<bool> Function(Uint8List) _send;
  final int Function() _allocate;
  final _pending = <int, (int, Completer<Uint8List>)>{};
  TerminalBinding? _current;
  bool _closed = false;
  bool get closed => _closed;

  Future<bool> _post(int op, int request, [List<int> data = const []]) async {
    if (_closed || data.length > 16384) return false;
    try {
      return await _send(TerminalWire.packet(op, request, data));
    } catch (_) {
      return false;
    }
  }

  Future<Uint8List> _ask(
    int op,
    int expected,
    int id,
    Uint8List data, {
    int seconds = 65,
  }) async {
    if (_closed) throw ShellFailure.ended;
    if (_pending.length >= 4) throw ShellFailure.busy;
    final answer = Completer<Uint8List>();
    _pending[id] = (expected, answer);
    try {
      final response = answer.future.timeout(
        Duration(seconds: seconds),
        onTimeout: () => Uint8List(0),
      );
      if (!await _post(
        op,
        id,
        data,
      ).timeout(Duration(seconds: seconds), onTimeout: () => false))
        throw ShellFailure.unavailable;
      final bytes = await response;
      if (_closed) throw ShellFailure.ended;
      if (bytes.isEmpty) throw ShellFailure.timeout;
      if (bytes[0] != 0)
        throw switch (bytes[0]) {
          1 => ShellFailure.denied,
          2 => ShellFailure.busy,
          _ => ShellFailure.unavailable,
        };
      return bytes;
    } finally {
      _pending.remove(id);
    }
  }

  Future<TerminalList?> list() async {
    final response = await _ask(
      TerminalWire.list,
      TerminalWire.listed,
      _allocate(),
      Uint8List(0),
      seconds: 5,
    );
    return TerminalList.parse(response);
  }

  Future<TerminalBinding> acquire({
    int terminalId = 0,
    ShellKind kind = ShellKind.automatic,
    bool legacy = false,
  }) async {
    if (_current != null) throw ShellFailure.busy;
    final request = _allocate();
    final link = _current = TerminalBinding._(this, request, legacy);
    try {
      final data = ByteData(5)
        ..setUint32(0, terminalId, Endian.little)
        ..setUint8(4, kind.index);
      await _ask(
        legacy ? TerminalWire.legacyOpen : TerminalWire.open,
        legacy ? TerminalWire.legacyOpened : TerminalWire.opened,
        request,
        legacy ? Uint8List(0) : data.buffer.asUint8List(),
      );
      if (link.closed ||
          !link._ready ||
          (terminalId != 0 && link.id != terminalId))
        throw ShellFailure.ended;
      return link;
    } catch (_) {
      link.detach();
      rethrow;
    }
  }

  Future<void> requestAdmin(int id) async {
    final binding = _current;
    if (id == 0 || binding == null || binding.id != id || binding.legacy) {
      throw ShellFailure.unavailable;
    }
    final b = ByteData(4)..setUint32(0, id, Endian.little);
    final response = await _ask(
      TerminalWire.adminRequest,
      TerminalWire.adminResult,
      _allocate(),
      b.buffer.asUint8List(),
      seconds: 70,
    );
    if (response.length != 1 || binding != _current || binding.closed) {
      throw ShellFailure.unavailable;
    }
  }

  Future<void> terminate(int id) async {
    if (id == 0) throw ShellFailure.unavailable;
    final b = ByteData(4)..setUint32(0, id, Endian.little);
    final response = await _ask(
      TerminalWire.end,
      TerminalWire.ended,
      _allocate(),
      b.buffer.asUint8List(),
    );
    if (response.length != 1) throw ShellFailure.unavailable;
    if (_current?.id == id) _current?.detach(notify: false);
  }

  bool? receive(Uint8List packet) {
    if (_closed || packet.length < 5) return null;
    final op = packet[0];
    final fields = ByteData.sublistView(packet);
    final id = fields.getUint32(1, Endian.little);
    final query = _pending[id];
    final active = _current;
    if (query != null && query.$1 == op) {
      if (packet.length < 6 || packet.length > 123) return false;
      if (query.$2.isCompleted) return true;
      if ((op == TerminalWire.opened || op == TerminalWire.legacyOpened) &&
          packet[5] == 0) {
        if (active == null || active._request != id) return false;
        if (op == TerminalWire.opened) {
          if (packet.length != 11 || packet[10] < 1 || packet[10] > 4)
            return false;
          active.id = fields.getUint32(6, Endian.little);
          if (active.id == 0) return false;
          active.kind = ShellKind.values[packet[10]];
        } else if (packet.length != 6) {
          return false;
        }
        active._ready = true;
      }
      query.$2.complete(Uint8List.sublistView(packet, 5));
      return true;
    }
    if (active == null || active._request != id) return null;
    if (op == TerminalWire.closed && packet.length == 5) {
      active.detach(notify: false);
      return true;
    }
    if (op == TerminalWire.output &&
        packet.length > 5 &&
        packet.length <= 16389 &&
        active._ready) {
      active._output.add(Uint8List.fromList(Uint8List.sublistView(packet, 5)));
      return true;
    }
    return null;
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    _current?.detach(notify: false);
    for (final item in _pending.values) {
      if (!item.$2.isCompleted) item.$2.complete(Uint8List(0));
    }
    _pending.clear();
  }
}

class TerminalBinding {
  TerminalBinding._(this._owner, this._request, this.legacy);
  final TerminalLink _owner;
  final int _request;
  final bool legacy;
  final _output = StreamController<Uint8List>();
  Stream<Uint8List> get output => _output.stream;
  int id = 0;
  bool _ready = false, closed = false;
  ShellKind kind = ShellKind.automatic;
  Future<void> _tail = Future.value();
  int _pendingBytes = 0;

  void input(Uint8List data) {
    if (data.isEmpty || data.length > 131072) return;
    for (var i = 0; i < data.length; i += 4096) {
      _enqueue(
        TerminalWire.input,
        Uint8List.sublistView(data, i, (i + 4096).clamp(0, data.length)),
      );
    }
  }

  void resize(int cols, int rows) {
    final size = ByteData(4)
      ..setUint16(0, cols.clamp(2, 1000), Endian.little)
      ..setUint16(2, rows.clamp(2, 600), Endian.little);
    _enqueue(TerminalWire.resize, size.buffer.asUint8List());
  }

  void _enqueue(int op, Uint8List bytes) {
    if (closed || !_ready) return;
    final cost = bytes.length + 24;
    if (_pendingBytes + cost > 262144) {
      detach();
      return;
    }
    _pendingBytes += cost;
    _tail = _tail.then((_) async {
      if (!closed && !await _owner._post(op, _request, bytes)) detach();
      _pendingBytes -= cost;
    });
  }

  void detach({bool notify = true}) {
    if (closed) return;
    closed = true;
    if (_owner._current == this) {
      _owner._current = null;
      for (final (op, reply) in _owner._pending.values) {
        if (op == TerminalWire.adminResult && !reply.isCompleted) {
          reply.complete(Uint8List.fromList([1]));
        }
      }
    }
    if (notify)
      unawaited(
        _owner._post(
          legacy ? TerminalWire.closed : TerminalWire.detach,
          _request,
        ),
      );
    final waiting = _owner._pending[_request]?.$2;
    if (waiting != null && !waiting.isCompleted) waiting.complete(Uint8List(0));
    unawaited(_output.close());
  }
}
