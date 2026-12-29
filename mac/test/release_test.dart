import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mac/core/constants/osmium_constants.dart';
import 'package:osmium_mac/services/session/aux_channel.dart';
import 'package:osmium_mac/services/session/host_file_workspace.dart';
import 'package:osmium_network/client_version.dart' as network;

void main() {
  test('desktop and mobile advertise the same wire version', () {
    // The Linux build runs this test from a project with a symlinked lib.
    final desktop = Directory(Directory('lib').resolveSymbolicLinksSync()).parent;
    final mobile = File.fromUri(
      desktop.parent.uri.resolve('mobile/lib/core/constants/osmium_constants.dart'),
    );
    final source = mobile.readAsStringSync();
    expect(source, contains("import 'package:osmium_network/client_version.dart';"));
    expect(source, matches(RegExp(r'\bprotocolVersion\s*=\s*clientVersion\s*;')));
    expect(OsmiumConstants.protocolVersion, network.clientVersion);
  });

  test(
    'withdrawing clipboard sharing disables negotiated file offers',
    () async {
      late final AuxTransferChannel host;
      final controller = AuxTransferChannel(
        clipboardSource: Future.value(Uint8List(16)..[0] = 1),
        sendRaw: (packet) {
          host.handleIncomingPacket(packet);
          return true;
        },
      );
      addTearDown(controller.dispose);
      host = AuxTransferChannel(
        isHost: true,
        clipboardSource: Future.value(Uint8List(16)..[0] = 2),
        sendRaw: (packet) {
          controller.handleIncomingPacket(packet);
          return true;
        },
      );
      addTearDown(host.dispose);
      host.enableNativeClipboardFiles((_, _, _, _, _) async => true);
      host.sendFeatureConfig(sharedClipboard: true, fileTransfer: true);
      controller.sendFeatureConfig(sharedClipboard: true, fileTransfer: true);
      await Future<void>.delayed(Duration.zero);
      expect(controller.canSendClipboardFiles, isTrue);
      expect(host.canReceiveClipboardFiles, isTrue);
      controller.sendFeatureConfig(sharedClipboard: false, fileTransfer: true);
      expect(controller.canSendClipboardFiles, isFalse);
      expect(host.canReceiveClipboardFiles, isFalse);
      expect(controller.canSendFile, isTrue);
    },
  );

  test(
    'workspace listing keeps the last entry across a page boundary',
    () async {
      final directory = await Directory.systemTemp.createTemp('workspace-');
      addTearDown(() => directory.delete(recursive: true));
      final root = await directory.resolveSymbolicLinks();
      final names = List.generate(
        25,
        (i) => 'file-${i.toString().padLeft(2, '0')}',
      );
      for (final name in names.reversed) {
        await File('$root/$name').create();
      }
      final channel = _ListingChannel()..enableStandaloneWorkspace();
      addTearDown(channel.dispose);
      final workspace = HostFileWorkspace(
        channel,
        direct: () => true,
        fileAllowed: () => true,
        roots: [root],
      );
      addTearDown(workspace.dispose);
      final first = await channel.list(0);
      expect(first['next'], 24);
      final last = await channel.list(first['next'] as int);
      expect(last['next'], isNull);
      final entries = [...first['entries'] as List, ...last['entries'] as List];
      expect(entries.map((entry) => entry['name']), names);
    },
  );
}

class _ListingChannel extends AuxTransferChannel {
  _ListingChannel() : super(isHost: true, sendRaw: (_) => false);
  late Completer<Map<String, dynamic>> reply;

  Future<Map<String, dynamic>> list(int offset) {
    reply = Completer();
    workspaceControlReceived!(
      utf8.encode(
        jsonEncode({
          'id': offset + 1,
          'op': 'list',
          'path': '',
          'offset': offset,
        }),
      ),
    );
    return reply.future;
  }

  @override
  Future<bool> sendWorkspaceControl(Uint8List packet) async {
    reply.complete(jsonDecode(utf8.decode(packet)) as Map<String, dynamic>);
    return true;
  }
}
