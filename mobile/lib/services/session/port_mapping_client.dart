import 'dart:async';
import 'package:osmium_network/terminal_wire.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:osmium_mobile/core/models/port_mapping_rule.dart';
import 'package:osmium_mobile/services/session/aux_channel.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';

/// Commands understood by both ends of the port mapping tunnel.
enum PortMappingCommand {
  allow(1),
  allowed(2),
  stop(3),
  open(4),
  opened(5),
  data(6),
  end(7),
  reset(8);

  const PortMappingCommand(this.wireValue);
  final int wireValue;

  static PortMappingCommand? fromWire(int value) {
    for (final command in PortMappingCommand.values) {
      if (command.wireValue == value) return command;
    }
    return null;
  }
}

class _Mapping {
  _Mapping(this.rule, this.id);

  final PortMappingRule rule;
  final int id;
  final Completer<int> approval = Completer<int>();
  ServerSocket? listener;
  bool listening = false;
  bool stopped = false;
}

class _Connection {
  _Connection(this.mapping, this.socket);

  final _Mapping mapping;
  final Socket socket;
  final Completer<bool> ready = Completer<bool>();
  final Completer<bool> remoteEnd = Completer<bool>();
  Future<void> pendingWrite = Future<void>.value();
}

/// Controller side of the desktop port mapping feature: listens on a loopback
/// port and relays every accepted connection to the host over the aux lane.
class PortMappingClient {
  PortMappingClient({required this.channel, this.log});

  static const int _maxPayload = 16 * 1024; // 16 KiB plus the 5-byte header
  static const int _maxConnections = 16;

  final AuxTransferChannel channel;
  final void Function(String)? log;

  final Map<String, _Mapping> _mappings = {};
  final Map<int, _Connection> _connections = {};

  StreamSubscription<Uint8List>? _packets;
  int _nextId = 0;
  int _slots = _maxConnections;
  bool _disposed = false;

  int _allocateId() => ++_nextId;
  late final terminals = TerminalLink(channel.sendTerminalPacket, _allocateId);

  void listen() {
    _packets ??= channel.portPacketStream.listen(_onPacket);
  }

  List<PortMappingRule> get activeRules => [
    for (final mapping in _mappings.values)
      if (mapping.listening && !mapping.stopped) mapping.rule,
  ];

  bool isEnabled(String ruleId) {
    final mapping = _mappings[ruleId];
    return mapping != null && mapping.listening;
  }

  bool isPending(String ruleId) => _mappings.containsKey(ruleId);

  static bool isValidTargetAddress(String value) {
    if (value.isEmpty || value.length > 253) return false;
    if (InternetAddress.tryParse(value) != null) return true;
    return RegExp(r'^[A-Za-z0-9]([A-Za-z0-9\-.]*[A-Za-z0-9])?$')
        .hasMatch(value);
  }

  /// Starts [rule]; returns an error message or null when the tunnel is up.
  Future<String?> start(PortMappingRule rule) async {
    if (rule.localPort < 1 ||
        rule.localPort > 65535 ||
        rule.targetPort < 1 ||
        rule.targetPort > 65535 ||
        !isValidTargetAddress(rule.targetAddress)) {
      return OsmiumI18n.current.enterAValidAddressAndPort;
    }
    if (_disposed) return OsmiumI18n.current.theRemoteSessionEnded;
    if (_mappings.containsKey(rule.id)) return OsmiumI18n.current.thisRuleIsAlreadyInUse;

    final mapping = _Mapping(rule, _allocateId());
    _mappings[rule.id] = mapping;
    try {
      final address = utf8.encode(rule.targetAddress);
      final payload = Uint8List(2 + address.length);
      ByteData.sublistView(payload)
          .setUint16(0, rule.targetPort, Endian.little);
      payload.setAll(2, address);
      if (!_send(PortMappingCommand.allow, mapping.id, payload)) {
        return OsmiumI18n.current.theRemoteSideDoesnTSupportPortMappingOrTheTransp;
      }
      final approval = await mapping.approval.future.timeout(
        const Duration(seconds: 60),
      );
      if (approval == 1) return OsmiumI18n.current.theHostRejectedThisMapping;
      if (approval != 0) return OsmiumI18n.current.theHostCanTEnableThisMappingRightNow;

      final listener = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        rule.localPort,
      );
      mapping.listener = listener;
      mapping.listening = true;
      if (_disposed) {
        _stop(mapping, notifyPeer: true);
        return OsmiumI18n.current.theRemoteSessionEnded;
      }
      unawaited(_acceptLoop(mapping));
      return null;
    } on SocketException {
      return OsmiumI18n.current.theLocalPortIsInUseOrCanTBeBound;
    } on TimeoutException {
      return OsmiumI18n.current.timedOutWaitingForTheHostToConfirm;
    } finally {
      if (!mapping.listening) _stop(mapping, notifyPeer: true);
    }
  }

  void stop(String ruleId) {
    final mapping = _mappings[ruleId];
    if (mapping != null) _stop(mapping, notifyPeer: true);
  }

  void _stop(_Mapping mapping, {required bool notifyPeer}) {
    if (mapping.stopped) return;
    mapping.stopped = true;
    _mappings.remove(mapping.rule.id);
    mapping.listener?.close();
    mapping.listener = null;
    if (!mapping.approval.isCompleted) mapping.approval.complete(2);
    for (final connection in _connections.values.toList()) {
      if (connection.mapping == mapping) connection.socket.destroy();
    }
    if (notifyPeer && !_disposed) {
      _send(PortMappingCommand.stop, mapping.id, Uint8List(0));
    }
  }

  Future<void> _acceptLoop(_Mapping mapping) async {
    final listener = mapping.listener;
    if (listener == null) return;
    try {
      await for (final socket in listener) {
        if (_disposed || mapping.stopped) {
          socket.destroy();
          continue;
        }
        if (_slots <= 0) {
          socket.destroy();
          continue;
        }
        _slots--;
        final id = _allocateId();
        final connection = _Connection(mapping, socket);
        _connections[id] = connection;
        unawaited(_runConnection(id, connection));
      }
    } on SocketException {
      // Listener closed underneath us; fall through and stop the mapping.
    } finally {
      _stop(mapping, notifyPeer: true);
    }
  }

  Future<void> _runConnection(int id, _Connection connection) async {
    var ended = false;
    try {
      final mappingId = Uint8List(4);
      ByteData.sublistView(mappingId)
          .setUint32(0, connection.mapping.id, Endian.little);
      if (!_send(PortMappingCommand.open, id, mappingId)) return;
      final ready = await connection.ready.future.timeout(
        const Duration(seconds: 12),
      );
      if (!ready) return;
      if (_disposed) return;

      await for (final chunk in connection.socket) {
        for (var offset = 0; offset < chunk.length; offset += _maxPayload) {
          final end = offset + _maxPayload < chunk.length
              ? offset + _maxPayload
              : chunk.length;
          if (!_send(
            PortMappingCommand.data,
            id,
            Uint8List.sublistView(chunk, offset, end),
          )) {
            return;
          }
        }
      }
      ended = _send(PortMappingCommand.end, id, Uint8List(0));
      if (ended) {
        ended = await connection.remoteEnd.future.timeout(
          const Duration(seconds: 30),
          onTimeout: () => false,
        );
      }
    } catch (_) {
      // Socket closed, timed out or the session went away.
    } finally {
      _connections.remove(id);
      connection.socket.destroy();
      _slots++;
      if (!ended && !_disposed) {
        _send(PortMappingCommand.reset, id, Uint8List(0));
      }
    }
  }

  void _onPacket(Uint8List packet) {
    if (_disposed || packet.length < 5) return;
    if (terminals.receive(packet) != null) return;
    final command = PortMappingCommand.fromWire(packet[0]);
    if (command == null) return;
    final id = ByteData.sublistView(packet).getUint32(1, Endian.little);

    if (command == PortMappingCommand.allowed) {
      if (packet.length != 6) return;
      for (final mapping in _mappings.values) {
        if (mapping.id == id && !mapping.approval.isCompleted) {
          mapping.approval.complete(packet[5]);
          break;
        }
      }
      return;
    }

    final connection = _connections[id];
    if (connection == null) return;

    switch (command) {
      case PortMappingCommand.opened:
        if (packet.length != 6) return;
        if (!connection.ready.isCompleted) {
          connection.ready.complete(packet[5] == 0);
        }
        break;
      case PortMappingCommand.data:
        if (packet.length <= 5) return;
        final payload = Uint8List.fromList(Uint8List.sublistView(packet, 5));
        connection.pendingWrite = connection.pendingWrite
            .then((_) async {
              if (connection.remoteEnd.isCompleted) return;
              connection.socket.add(payload);
              await connection.socket.flush().timeout(
                const Duration(seconds: 12),
              );
            })
            .catchError((Object _) {
              connection.socket.destroy();
            });
        break;
      case PortMappingCommand.end:
        if (packet.length != 5) return;
        if (!connection.remoteEnd.isCompleted) {
          unawaited(
            connection.pendingWrite
                .then((_) {
                  connection.socket.destroy();
                  connection.remoteEnd.complete(true);
                })
                .catchError((Object _) {}),
          );
        }
        break;
      case PortMappingCommand.reset:
        if (packet.length != 5) return;
        if (!connection.ready.isCompleted) connection.ready.complete(false);
        if (!connection.remoteEnd.isCompleted) {
          connection.remoteEnd.complete(false);
        }
        connection.socket.destroy();
        break;
      case PortMappingCommand.allow:
      case PortMappingCommand.allowed:
      case PortMappingCommand.stop:
      case PortMappingCommand.open:
        return;
    }
  }

  bool _send(PortMappingCommand command, int id, Uint8List payload) {
    if (_disposed) return false;
    final packet = Uint8List(5 + payload.length);
    packet[0] = command.wireValue;
    ByteData.sublistView(packet).setUint32(1, id, Endian.little);
    packet.setAll(5, payload);
    final ok = channel.sendPortPacket(packet);
    if (!ok) log?.call('端口映射数据包发送失败（命令 ${command.name}）');
    return ok;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    terminals.dispose();
    unawaited(_packets?.cancel());
    _packets = null;
    for (final mapping in _mappings.values.toList()) {
      _stop(mapping, notifyPeer: false);
    }
    for (final connection in _connections.values.toList()) {
      connection.socket.destroy();
    }
    _connections.clear();
  }
}
