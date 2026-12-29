import 'dart:async';
import 'package:osmium_network/terminal_wire.dart';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../core/strings.dart';
import '../../core/models/port_rule.dart';
import 'aux_channel.dart';

enum RemoteShellError {
  none,
  denied,
  busy,
  unavailable,
  approvalTimeout,
  sessionEnded,
}

/// Active controller-side direct remote terminal session over the encrypted
/// port-mapping auxiliary channel, matching Windows `RemoteShellSession`.
class RemoteShellSession {
  RemoteShellSession._(this._id, this._send, this._onClose);

  static const int _maxOutputQueue = 16;

  final int _id;
  final Future<bool> Function(int op, int id, [List<int> data]) _send;
  final void Function(RemoteShellSession session, bool notifyPeer) _onClose;
  final Completer<RemoteShellError> _opened = Completer<RemoteShellError>();
  RemoteShellError? _openedResult;
  final Queue<Uint8List> _outputQueue = Queue<Uint8List>();
  Completer<Uint8List?>? _outputWaiter;
  bool _closed = false;

  bool get isClosed => _closed;

  void _completeOpen(RemoteShellError result) {
    if (!_opened.isCompleted) {
      _openedResult = result;
      _opened.complete(result);
    }
  }

  Future<Uint8List?> readOutput() {
    if (_outputQueue.isNotEmpty) {
      return Future<Uint8List?>.value(_outputQueue.removeFirst());
    }
    if (_closed) {
      return Future<Uint8List?>.value(null);
    }
    final waiter = Completer<Uint8List?>();
    _outputWaiter = waiter;
    return waiter.future;
  }

  bool _receiveOutput(Uint8List packet) {
    if (_closed || _openedResult != RemoteShellError.none) {
      close();
      return false;
    }
    final chunk = Uint8List.fromList(Uint8List.sublistView(packet, 5));
    final waiter = _outputWaiter;
    if (waiter != null && !waiter.isCompleted) {
      _outputWaiter = null;
      waiter.complete(chunk);
      return true;
    }
    if (_outputQueue.length >= _maxOutputQueue) {
      close();
      return false;
    }
    _outputQueue.addLast(chunk);
    return true;
  }

  Future<bool> write(Uint8List bytes) async {
    if (_closed || bytes.isEmpty) return false;
    const limit = AuxTransferChannel.maxPortPacketBytes - 5;
    for (var offset = 0; offset < bytes.length; offset += limit) {
      if (_closed) return false;
      final end = (offset + limit).clamp(0, bytes.length);
      final ok = await _send(
        PortMappingClient._terminalInput,
        _id,
        Uint8List.sublistView(bytes, offset, end),
      );
      if (!ok) return false;
    }
    return true;
  }

  Future<bool> resize(int columns, int rows) {
    if (_closed) return Future<bool>.value(false);
    final payload = Uint8List(4);
    final data = ByteData.sublistView(payload);
    data.setUint16(0, columns.clamp(2, 1000), Endian.little);
    data.setUint16(2, rows.clamp(2, 600), Endian.little);
    return _send(PortMappingClient._terminalResize, _id, payload);
  }

  void close({bool notifyPeer = true}) {
    if (_closed) return;
    _closed = true;
    _completeOpen(RemoteShellError.sessionEnded);
    final waiter = _outputWaiter;
    _outputWaiter = null;
    if (waiter != null && !waiter.isCompleted) {
      waiter.complete(null);
    }
    _onClose(this, notifyPeer);
  }
}

/// Session-owned counterpart of HostPortMapping. Only the local machine
/// can use a listener, and the peer must approve each start separately.
class PortMappingClient {
  PortMappingClient(this.channel, this.changed) {
    channel.portPacketReceived = _receive;
  }
  final AuxTransferChannel channel;
  late final terminals = TerminalLink(channel.sendPortPacket, () => ++_next);
  final void Function() changed;
  final _rules = <String, _Listener>{};
  final _streams = <int, _Stream>{};
  final errors = <String, String>{};
  RemoteShellSession? _terminal;
  int _next = 0;
  bool _disposed = false;

  Map<String, String> get states => {
    ...errors,
    for (final entry in _rules.entries)
      entry.key: entry.value.socket == null ? '等待确认' : '已启用',
  };

  static const _allow = 1,
      _allowed = 2,
      _stop = 3,
      _open = 4,
      _opened = 5,
      _data = 6,
      _end = 7,
      _reset = 8,
      _openTerminal = 10,
      _terminalOpened = 11,
      _terminalInput = 12,
      _terminalOutput = 13,
      _terminalResize = 14,
      _terminalClosed = 15;

  Future<bool> _send(int op, int id, [List<int> data = const []]) async {
    if (_disposed) return false;
    final packet = Uint8List(5 + data.length)
      ..[0] = op
      ..setAll(5, data);
    ByteData.sublistView(packet).setUint32(1, id, Endian.little);
    return channel
        .sendPortPacket(packet)
        .timeout(const Duration(seconds: 15), onTimeout: () => false);
  }

  Future<void> start(PortRule rule) async {
    final key = rule.key;
    if (_disposed || !rule.valid || _rules.containsKey(key)) return;
    final listener = _rules[key] = _Listener(++_next);
    errors.remove(key);
    changed();
    bool current() => _rules[key] == listener;
    void fail(String message) {
      if (!current()) return;
      errors[key] = message;
      stop(key);
    }

    try {
      final bytes = utf8.encode(rule.address);
      final payload = Uint8List(2 + bytes.length)..setAll(2, bytes);
      ByteData.sublistView(payload).setUint16(0, rule.target, Endian.little);
      if (!await _send(_allow, listener.id, payload)) {
        fail(appStrings.portMappingUnsupported);
        return;
      }
      final result = await listener.approved.future.timeout(
        const Duration(seconds: 60),
      );
      if (!current()) return;
      if (result != 0) {
        fail(result == 1 ? appStrings.theRemoteDeviceDeclinedThisMapping : appStrings.portMappingUnavailable);
        return;
      }
      final socket = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        rule.local,
        backlog: 16,
      );
      if (!current()) {
        await socket.close();
        return;
      }
      listener.socket = socket;
      socket.listen(
        (client) {
          if (!current() || _streams.length >= 16) {
            client.destroy();
            return;
          }
          unawaited(_forward(listener, client));
        },
        onError: (Object e) => fail(appStrings.localListenerFailed),
        onDone: () => fail(appStrings.localListenerClosed),
      );
      changed();
    } on TimeoutException {
      fail(appStrings.confirmationTimedOut);
    } on SocketException {
      fail(appStrings.localPortListenFailed);
    }
  }

  void stop(String key) {
    final rule = _rules.remove(key);
    if (rule == null) return;
    if (!rule.approved.isCompleted) rule.approved.complete(2);
    unawaited(rule.socket?.close());
    for (final id in _streams.keys.toList()) {
      if (_streams[id]?.listener == rule) _close(id);
    }
    unawaited(_send(_stop, rule.id));
    changed();
  }

  void _close(int id) {
    final stream = _streams.remove(id);
    if (stream == null) return;
    if (!stream.ready.isCompleted) stream.ready.complete(false);
    if (!stream.ended.isCompleted) stream.ended.complete(false);
    stream.client.destroy();
  }

  Future<void> _forward(_Listener listener, Socket client) async {
    final id = ++_next;
    final stream = _streams[id] = _Stream(listener, client);
    var clean = false;
    try {
      final rule = ByteData(4)..setUint32(0, listener.id, Endian.little);
      if (!await _send(_open, id, rule.buffer.asUint8List()) ||
          !await stream.ready.future.timeout(const Duration(seconds: 15))) {
        return;
      }
      const limit = AuxTransferChannel.maxPortPacketBytes - 5;
      await for (final data in client) {
        for (var offset = 0; offset < data.length; offset += limit) {
          final end = (offset + limit).clamp(0, data.length);
          if (!_streams.containsKey(id) ||
              !await _send(
                _data,
                id,
                Uint8List.sublistView(data, offset, end),
              )) {
            return;
          }
        }
      }
      if (_streams.containsKey(id) && await _send(_end, id)) {
        clean = await stream.ended.future;
      }
    } on StateError {
      // A stop can close the socket while the open response is in flight.
    } on Exception {
      // A broken stream must not terminate the other mappings.
    } finally {
      if (!clean && _streams.containsKey(id)) unawaited(_send(_reset, id));
      _close(id);
    }
  }

  Future<({RemoteShellSession? session, RemoteShellError error})> startTerminal({
    Duration timeout = const Duration(seconds: 65),
  }) async {
    if (_disposed) {
      return (session: null, error: RemoteShellError.sessionEnded);
    }
    if (_terminal != null) {
      return (session: null, error: RemoteShellError.busy);
    }
    final terminal = RemoteShellSession._(++_next, _send, _releaseTerminal);
    _terminal = terminal;
    var connected = false;
    try {
      if (!await _send(_openTerminal, terminal._id)) {
        return (session: null, error: RemoteShellError.unavailable);
      }
      final error = await terminal._opened.future.timeout(timeout);
      if (_disposed || terminal.isClosed) {
        return (session: null, error: RemoteShellError.sessionEnded);
      }
      connected = error == RemoteShellError.none;
      return (session: connected ? terminal : null, error: error);
    } on TimeoutException {
      return (session: null, error: RemoteShellError.approvalTimeout);
    } finally {
      if (!connected) {
        terminal.close();
      }
    }
  }

  bool? _receiveTerminal(int op, int id, Uint8List packet) {
    if (op != _terminalOpened &&
        op != _terminalOutput &&
        op != _terminalClosed) {
      return null;
    }
    final terminal = _terminal;
    if (terminal == null || terminal._id != id) {
      return op == _terminalClosed;
    }
    switch (op) {
      case _terminalOpened when packet.length == 6:
        terminal._completeOpen(switch (packet[5]) {
          0 => RemoteShellError.none,
          1 => RemoteShellError.denied,
          2 => RemoteShellError.busy,
          _ => RemoteShellError.unavailable,
        });
        return true;
      case _terminalOutput when packet.length > 5:
        return terminal._receiveOutput(packet);
      case _terminalClosed when packet.length == 5:
        terminal.close(notifyPeer: false);
        return true;
      default:
        return false;
    }
  }

  void _releaseTerminal(RemoteShellSession terminal, bool notifyPeer) {
    if (identical(_terminal, terminal)) {
      _terminal = null;
    }
    if (notifyPeer && !_disposed) {
      unawaited(_send(_terminalClosed, terminal._id));
    }
  }

  Future<bool> _receive(Uint8List packet) async {
    if (_disposed || packet.length < 5) return false;
    final id = ByteData.sublistView(packet).getUint32(1, Endian.little);
    final op = packet[0];
    if (terminals.receive(packet) case final handled?) return handled;
    if (_receiveTerminal(op, id, packet) case final handled?) {
      return handled;
    }
    if (op == _allowed && packet.length == 6) {
      for (final rule in _rules.values) {
        if (rule.id == id && !rule.approved.isCompleted) {
          rule.approved.complete(packet[5]);
        }
      }
      return true;
    }
    final stream = _streams[id];
    if (stream == null) return op == _reset;
    if (op == _reset) {
      _close(id);
      return true;
    }
    if (op == _opened && packet.length == 6 && !stream.ready.isCompleted) {
      stream.accepted = packet[5] == 0;
      stream.ready.complete(stream.accepted);
      return true;
    }
    if (!stream.accepted || stream.ended.isCompleted) return false;
    try {
      if (op == _data && packet.length > 5) {
        stream.client.add(Uint8List.sublistView(packet, 5));
        await stream.client.flush().timeout(const Duration(seconds: 12));
        return true;
      }
      if (op == _end && packet.length == 5) {
        await stream.client.close().timeout(const Duration(seconds: 12));
        if (!stream.ended.isCompleted) stream.ended.complete(true);
        return true;
      }
    } on IOException {
      _close(id);
    } on TimeoutException {
      _close(id);
    } on StateError {
      _close(id);
    }
    return false;
  }

  void dispose() {
    if (_disposed) return;
    channel.portPacketReceived = null;
    terminals.dispose();
    final terminal = _terminal;
    _terminal = null;
    terminal?.close(notifyPeer: false);
    for (final key in _rules.keys.toList()) {
      stop(key);
    }
    _disposed = true;
  }
}

class _Listener {
  _Listener(this.id);
  final int id;
  final approved = Completer<int>();
  ServerSocket? socket;
}

class _Stream {
  _Stream(this.listener, this.client);
  final _Listener listener;
  final Socket client;
  bool accepted = false;
  final ready = Completer<bool>();
  final ended = Completer<bool>();
}
