import 'dart:typed_data';

final class SessionSignOut {
  static const _tag = [0x53, 0x4c, 0x4f, 0x31];

  static Uint8List append(Uint8List settings, int offset, bool requested) {
    final packet = Uint8List(offset + 24)..setAll(0, settings);
    packet.setAll(offset + 19, _tag);
    packet[offset + 23] = requested ? 1 : 0;
    return packet;
  }

  static bool? read(Uint8List packet, int offset) {
    if (packet.length != offset + 24) return null;
    for (int i = 0; i < _tag.length; i++) {
      if (packet[offset + 19 + i] != _tag[i]) return null;
    }
    return switch (packet[offset + 23]) {
      0 => false,
      1 => true,
      _ => null,
    };
  }
}
