import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:osmium_mobile/services/session/remote_session_controller.dart';

void main() {
  test('Android reports codec preparation separately from frame decode', () {
    final bytes = Uint8List(33);
    final data = ByteData.sublistView(bytes, 1);
    const times = [172, 208, 209, 285, 4, 42, 205, 210];
    for (var i = 0; i < times.length; i++) {
      data.setUint32(i * 4, times[i], Endian.host);
    }
    final packet = Uint8List.sublistView(bytes, 1);
    expect(firstFrameTimings(packet), {
      'videoChunkMs': 172, 'keyframeMs': 208, 'decodeStartMs': 209, 'renderMs': 285,
      'codecCreateMs': 4, 'codecCreatedMs': 42, 'codecReadyMs': 205, 'firstInputMs': 210,
    });
    data.setUint32(16, 0xffffffff, Endian.host);
    expect(firstFrameTimings(packet), isNot(contains('codecCreateMs')));
    expect(firstFrameTimings(Uint8List.sublistView(packet, 0, 28)), isEmpty);
  });
  test('first frame timing accepts an unaligned payload and skips missing milestones', () {
    final bytes = Uint8List(19);
    final data = ByteData.sublistView(bytes, 3);
    data.setUint32(0, 0, Endian.host);
    data.setUint32(4, 0xffffffff, Endian.host);
    data.setUint32(8, 218, Endian.host);
    data.setUint32(12, 328, Endian.host);
    expect(firstFrameTimings(Uint8List.sublistView(bytes, 3)),
        {'videoChunkMs': 0, 'decodeStartMs': 218, 'renderMs': 328});
    expect(firstFrameTimings(Uint8List(0)), isEmpty);
    expect(firstFrameTimings(bytes), isEmpty);
  });
}
