import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:ffi/ffi.dart';
import 'package:osmium_network/mainland_p2p_monitor.dart';

import 'package:osmium_mobile/core/mobile_platform.dart';
import 'package:osmium_mobile/core/models/host_status.dart';
import 'package:osmium_mobile/core/models/osmium_settings.dart';
import 'package:osmium_mobile/services/engine/native_bindings.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';

class NativeKeyPair {
  NativeKeyPair({required this.handle, required this.publicKeySpkiDer});

  final Pointer<Void> handle;
  final Uint8List publicKeySpkiDer;

  String get publicKeyBase64 => base64Encode(publicKeySpkiDer);
}

class DerivedSessionMaterial {
  const DerivedSessionMaterial({
    required this.aesKey32,
    required this.authTag32,
  });

  final Uint8List aesKey32;
  final Uint8List authTag32;

  String get authTagBase64 => base64Encode(authTag32);

  Uint8List bindSignalingAuthTag([Uint8List? tag]) => Uint8List.fromList(
    crypto.Hmac(crypto.sha256, aesKey32).convert([
      ...ascii.encode('OSM1-CONNECT-AUTH-V2'),
      ...(tag ?? authTag32),
    ]).bytes,
  );
}

class TransportCreationResult {
  const TransportCreationResult({
    required this.handle,
    required this.candidatesJson,
  });

  final Pointer<Void> handle;
  final String candidatesJson;
}

class P2PConnectResult {
  const P2PConnectResult({
    required this.success,
    required this.route,
    required this.endpoint,
  });

  final bool success;
  final int route;
  final String endpoint;
}

class NativeEngineEvent {
  static const int hostDisplaySettings = 10;

  const NativeEngineEvent({
    required this.type,
    required this.flags,
    required this.payload,
  });

  final int type;
  final int flags;
  final Uint8List payload;
}

class OsmiumEngine {
  OsmiumEngine() : _bindings = NativeBindings.tryLoad();

  final NativeBindings? _bindings;
  MainlandP2pMonitor? get mainlandP2pMonitor => _bindings?.mainlandP2pMonitor;

  bool get isAvailable => _bindings != null;
  bool get supportsAv1 => _bindings?.supportsAv1 ?? (!Platform.isIOS && !isHarmonyOS);
  bool get supportsHevc => _bindings?.supportsHevc ?? !isHarmonyOS;
  bool get supportsDirectRecovery => _bindings?.getDirectStandbyStatus != null;

  NativeKeyPair? generateKeyPair() {
    final b = _bindings;
    if (b == null) return null;

    final pubBuf = calloc<Uint8>(256);
    final pubLen = calloc<Int32>()..value = 256;
    final outHandle = calloc<Pointer<Void>>();
    try {
      final ok = b.generateKeyPair(pubBuf, pubLen, outHandle);
      if (ok == 0 || outHandle.value == nullptr) return null;
      final len = pubLen.value;
      final bytes = Uint8List.fromList(pubBuf.asTypedList(len));
      return NativeKeyPair(handle: outHandle.value, publicKeySpkiDer: bytes);
    } finally {
      calloc.free(pubBuf);
      calloc.free(pubLen);
      calloc.free(outHandle);
    }
  }

  DerivedSessionMaterial? deriveSessionMaterial({
    required Pointer<Void> keyHandle,
    required Uint8List peerPubSpkiDer,
    required Uint8List sessionToken16,
    required Uint8List challengeNonce,
    required String accessCode,
  }) {
    final b = _bindings;
    if (b == null || keyHandle == nullptr) return null;

    final peerPtr = calloc<Uint8>(peerPubSpkiDer.length);
    final tokenPtr = calloc<Uint8>(16);
    final noncePtr = calloc<Uint8>(challengeNonce.length);
    final codePtr = accessCode.toNativeUtf8();
    final aesOut = calloc<Uint8>(32);
    final tagOut = calloc<Uint8>(32);

    try {
      peerPtr.asTypedList(peerPubSpkiDer.length).setAll(0, peerPubSpkiDer);
      tokenPtr.asTypedList(16).setAll(0, sessionToken16.take(16));
      noncePtr.asTypedList(challengeNonce.length).setAll(0, challengeNonce);

      final ok = b.deriveSessionMaterial(
        keyHandle,
        peerPtr,
        peerPubSpkiDer.length,
        tokenPtr,
        noncePtr,
        challengeNonce.length,
        codePtr,
        aesOut,
        tagOut,
      );
      if (ok == 0) return null;
      return DerivedSessionMaterial(
        aesKey32: Uint8List.fromList(aesOut.asTypedList(32)),
        authTag32: Uint8List.fromList(tagOut.asTypedList(32)),
      );
    } finally {
      calloc.free(peerPtr);
      calloc.free(tokenPtr);
      calloc.free(noncePtr);
      calloc.free(codePtr);
      calloc.free(aesOut);
      calloc.free(tagOut);
    }
  }

  void destroyKeyPair(Pointer<Void>? handle) {
    if (handle == null || handle == nullptr) return;
    _bindings?.destroyKeyPair(handle);
  }

  Uint8List? deriveAudioKey(Uint8List aesKey32) {
    final b = _bindings;
    if (b == null || aesKey32.length < 32) return null;
    final inPtr = calloc<Uint8>(32);
    final outPtr = calloc<Uint8>(32);
    try {
      inPtr.asTypedList(32).setAll(0, aesKey32.take(32));
      if (b.deriveAudioKey(inPtr, outPtr) == 0) return null;
      return Uint8List.fromList(outPtr.asTypedList(32));
    } finally {
      calloc.free(inPtr);
      calloc.free(outPtr);
    }
  }

  TransportCreationResult? createTransport({
    required String? stunHost,
    required int stunPort,
    required bool enableIpv6Direct,
    bool interfaceOnly = false,
  }) {
    final b = _bindings;
    if (b == null) return null;

    final hostPtr = stunHost?.toNativeUtf8() ?? nullptr;
    final outTransport = calloc<Pointer<Void>>();
    final jsonBuf = calloc<Uint8>(16384);
    try {
      final ok = b.createSessionTransport(
        hostPtr,
        stunPort,
        interfaceOnly ? 1 : 0,
        enableIpv6Direct ? 1 : 0,
        outTransport,
        jsonBuf.cast<Utf8>(),
        16384,
      );
      if (ok == 0 || outTransport.value == nullptr) return null;
      final jsonStr = jsonBuf.cast<Utf8>().toDartString();
      return TransportCreationResult(
        handle: outTransport.value,
        candidatesJson: jsonStr,
      );
    } finally {
      if (hostPtr != nullptr) calloc.free(hostPtr);
      calloc.free(outTransport);
      calloc.free(jsonBuf);
    }
  }

  void setTransportPunchHint({
    required Pointer<Void> transport,
    required int punchDelayMs,
    required bool samePublicNetwork,
  }) {
    final b = _bindings;
    if (b == null || transport == nullptr) return;
    b.setTransportPunchHint(transport, punchDelayMs, samePublicNetwork ? 1 : 0);
  }

  ({Pointer<Void> transport, int port}) createLanTransport(int localAddress) {
    final port = calloc<Uint16>();
    try {
      final handle = _bindings!.createLanTransport(localAddress, port);
      if (handle == nullptr) throw StateError('LAN socket unavailable');
      return (transport: handle, port: port.value);
    } finally {
      calloc.free(port);
    }
  }

  bool connectLanTransport(Pointer<Void> transport, int address, int port, Uint8List key) {
    if (key.length != 32) return false;
    final buffer = calloc<Uint8>(32);
    try {
      buffer.asTypedList(32).setAll(0, key);
      return _bindings!.connectLanTransport(transport, address, port, buffer) == 1;
    } finally {
      buffer.asTypedList(32).fillRange(0, 32, 0);
      calloc.free(buffer);
    }
  }

  void setNatPunchConservative(bool enabled) {
    final b = _bindings;
    if (b == null) return;
    b.setNatPunchConservative(enabled ? 1 : 0);
  }

  void configureTransportP2pUpgrade({
    required Pointer<Void> transport,
    required bool enabled,
    String? stunHost,
    int stunPort = 0,
    int initialDelayMs = 0,
    int intervalMs = 0,
  }) {
    final b = _bindings;
    if (b == null || transport == nullptr) return;
    final hostPtr = (stunHost != null && stunHost.isNotEmpty)
        ? stunHost.toNativeUtf8()
        : nullptr;
    try {
      b.configureTransportP2pUpgrade(
        transport,
        enabled ? 1 : 0,
        hostPtr,
        stunPort,
        initialDelayMs,
        intervalMs,
      );
    } finally {
      if (hostPtr != nullptr) calloc.free(hostPtr);
    }
  }

  int getTransportRoute(Pointer<Void>? transport) {
    final b = _bindings;
    if (b == null || transport == null || transport == nullptr) return 0;
    return b.getTransportRoute(transport);
  }

  double? getTransportLossSample(Pointer<Void>? transport) {
    if (transport == null || transport == nullptr) return null;
    final sample = _bindings?.getTransportLossSample?.call(transport);
    return sample == null || sample < 0 ? null : sample / 100;
  }

  int setTransportRelayPreference(
    Pointer<Void> transport,
    bool enabled, {
    bool automaticFallback = false,
  }) {
    final preference = enabled ? (automaticFallback ? 2 : 1) : 0;
    return _bindings?.setTransportRelayPreference?.call(transport, preference) ?? 0;
  }

  /// Leaves a relay chosen earlier, clearing declines on both ends. Returns 0
  /// when no direct probe can start, otherwise the current route.
  int resumeDirectTransport(Pointer<Void> transport) =>
      _bindings?.setTransportRelayPreference?.call(transport, 3) ?? 0;

  void enableIpv4Standby(Pointer<Void> transport) {
    _bindings?.enableIpv4Standby?.call(transport);
  }

  void requestIpv4StandbySwitch(Pointer<Void>? transport, bool enabled) {
    if (transport == null || transport == nullptr) return;
    _bindings?.requestIpv4StandbySwitch?.call(transport, enabled ? 1 : 0);
  }

  void setAutomaticRelayFallback(Pointer<Void>? transport, bool enabled) {
    if (transport == null || transport == nullptr) return;
    _bindings?.setAutomaticRelayFallback?.call(transport, enabled ? 1 : 0);
  }

  ({int probeRound, bool trafficSilent, bool ipv4StandbyVerified, bool severeLoss}) getDirectStandbyStatus(
    Pointer<Void>? transport,
  ) {
    final status = transport == null || transport == nullptr
        ? 0
        : _bindings?.getDirectStandbyStatus?.call(transport) ?? 0;
    return (
      probeRound: status & 0xffff,
      trafficSilent: status & (1 << 16) != 0,
      ipv4StandbyVerified: status & (1 << 19) != 0,
      severeLoss: status & (1 << 18) != 0,
    );
  }

  P2PConnectResult connectPeerP2P({
    required Pointer<Void> transport,
    required Uint8List sessionToken16,
    required String peerCandidatesJson,
    int timeoutMs = 4500,
  }) {
    final b = _bindings;
    if (b == null || transport == nullptr) {
      return const P2PConnectResult(success: false, route: 0, endpoint: '');
    }

    final tokenPtr = calloc<Uint8>(16);
    final candPtr = peerCandidatesJson.toNativeUtf8();
    final outRoute = calloc<Int32>();
    final outEp = calloc<Uint8>(256);
    try {
      tokenPtr.asTypedList(16).setAll(0, sessionToken16.take(16));
      final ok = b.connectPeerP2P(
        transport,
        tokenPtr,
        candPtr,
        timeoutMs,
        outRoute,
        outEp.cast<Utf8>(),
        256,
      );
      return P2PConnectResult(
        success: ok != 0,
        route: outRoute.value,
        endpoint: outEp.cast<Utf8>().toDartString(),
      );
    } finally {
      calloc.free(tokenPtr);
      calloc.free(candPtr);
      calloc.free(outRoute);
      calloc.free(outEp);
    }
  }

  Map<String, int> readPunchTiming(Pointer<Void> transport) {
    final read = _bindings?.readPunchTiming;
    if (read == null || transport == nullptr) return const {};
    const capacity = 1024;
    final buffer = calloc<Uint8>(capacity);
    try {
      final size = read(transport, buffer.cast<Utf8>(), capacity);
      if (size <= 0 || size >= capacity) return const {};
      final fields = jsonDecode(buffer.cast<Utf8>().toDartString(length: size));
      if (fields is! Map<String, dynamic>) return const {};
      return {
        for (final entry in fields.entries)
          if (entry.value is int) entry.key: entry.value as int,
      };
    } on FormatException {
      // Missing or malformed optional diagnostics must not affect the session.
      return const {};
    } finally {
      calloc.free(buffer);
    }
  }

  bool enableRelay({
    required Pointer<Void> transport,
    required Uint8List sessionToken16,
    String label = 'https-relay',
  }) {
    final b = _bindings;
    if (b == null || transport == nullptr) return false;
    final tokenPtr = calloc<Uint8>(16);
    final labelPtr = label.toNativeUtf8();
    try {
      tokenPtr.asTypedList(16).setAll(0, sessionToken16.take(16));
      return b.enableRelay(transport, tokenPtr, labelPtr) != 0;
    } finally {
      calloc.free(tokenPtr);
      calloc.free(labelPtr);
    }
  }

  bool pushRelayBatch(Pointer<Void> transport, Uint8List bytes) {
    final b = _bindings;
    if (b == null || transport == nullptr || bytes.isEmpty) return false;
    final ptr = calloc<Uint8>(bytes.length);
    try {
      ptr.asTypedList(bytes.length).setAll(0, bytes);
      return b.pushRelayBatch(transport, ptr, bytes.length) != 0;
    } finally {
      calloc.free(ptr);
    }
  }

  Uint8List? pollRelayOutgoing(Pointer<Void> transport) {
    final b = _bindings;
    if (b == null || transport == nullptr) return null;
    // Native returns -len (without popping) when the head packet is larger
    // than the supplied buffer. Grow once and retry so large clipboard/aux
    // packets cannot permanently stall the relay send queue.
    var cap = 4096;
    for (var attempt = 0; attempt < 2; attempt++) {
      final buf = calloc<Uint8>(cap);
      final droppable = calloc<Int32>();
      try {
        final n = b.pollRelayOutgoing(transport, buf, cap, droppable);
        if (n > 0) {
          return Uint8List.fromList(buf.asTypedList(n));
        }
        if (n == 0) return null;
        final required = -n;
        if (required <= cap) return null;
        cap = required;
      } finally {
        calloc.free(buf);
        calloc.free(droppable);
      }
    }
    return null;
  }

  void configureTransportCrypto({
    required Pointer<Void> transport,
    required Uint8List aesKey32,
    required bool enabled,
  }) {
    final b = _bindings;
    if (b == null || transport == nullptr) return;
    final keyPtr = calloc<Uint8>(32);
    try {
      keyPtr.asTypedList(32).setAll(0, aesKey32.take(32));
      b.setTransportKey(transport, keyPtr);
      b.setTransportEncryption(transport, enabled ? 1 : 0);
    } finally {
      keyPtr.asTypedList(32).fillRange(0, 32, 0);
      calloc.free(keyPtr);
    }
  }

  bool setTransportEncryption(Pointer<Void> transport, bool enabled) {
    final b = _bindings;
    if (b == null || transport == nullptr) return false;
    return b.setTransportEncryption(transport, enabled ? 1 : 0) != 0;
  }

  bool setTransportKey(Pointer<Void> transport, Uint8List aesKey32) {
    final b = _bindings;
    if (b == null || transport == nullptr || aesKey32.length < 32) return false;
    final keyPtr = calloc<Uint8>(32);
    try {
      keyPtr.asTypedList(32).setAll(0, aesKey32.take(32));
      return b.setTransportKey(transport, keyPtr) != 0;
    } finally {
      keyPtr.asTypedList(32).fillRange(0, 32, 0);
      calloc.free(keyPtr);
    }
  }

  void setTransportKcpEnabled({
    required Pointer<Void> transport,
    required bool enabled,
  }) {
    final b = _bindings;
    if (b == null || transport == nullptr) return;
    b.setTransportKcpEnabled(transport, enabled ? 1 : 0);
  }

  void setTransportHostRole(Pointer<Void> transport) {
    final b = _bindings;
    if (b == null || transport == nullptr) return;
    b.setTransportHostRole(transport);
  }

  void closeTransport(Pointer<Void>? transport) {
    if (transport == null || transport == nullptr) return;
    _bindings?.closeTransport(transport);
  }

  int getTransportKcpWaitSnd(Pointer<Void> transport) {
    final b = _bindings;
    if (b == null || transport == nullptr) return 0;
    return b.transportGetKcpWaitSnd(transport);
  }

  bool sendTransportPacket(
    Pointer<Void> transport,
    int packetType,
    Uint8List payload,
  ) {
    final b = _bindings;
    if (b == null || transport == nullptr) return false;
    if (payload.isEmpty) {
      return b.transportSendPacket(transport, packetType & 0xFF, nullptr, 0) !=
          0;
    }
    final ptr = calloc<Uint8>(payload.length);
    try {
      ptr.asTypedList(payload.length).setAll(0, payload);
      return b.transportSendPacket(
            transport,
            packetType & 0xFF,
            ptr,
            payload.length,
          ) !=
          0;
    } finally {
      calloc.free(ptr);
    }
  }

  ({int status, int packetType, Uint8List payload}) receiveTransportPacket(
    Pointer<Void> transport,
    int maxPayloadLen,
    int timeoutMs,
  ) {
    final b = _bindings;
    if (b == null || transport == nullptr || maxPayloadLen < 0) {
      return (status: -1, packetType: 0, payload: Uint8List(0));
    }
    final outType = calloc<Uint8>();
    final outLen = calloc<Int32>();
    final buf = maxPayloadLen > 0 ? calloc<Uint8>(maxPayloadLen) : nullptr;
    try {
      final rc = b.transportReceivePacket(
        transport,
        outType,
        buf,
        maxPayloadLen,
        timeoutMs,
        outLen,
      );
      if (rc == -2) {
        return (status: -2, packetType: outType.value, payload: Uint8List(0));
      }
      if (rc <= 0) {
        return (status: rc, packetType: 0, payload: Uint8List(0));
      }
      final len = outLen.value.clamp(0, maxPayloadLen);
      final data = len > 0
          ? Uint8List.fromList(buf.asTypedList(len))
          : Uint8List(0);
      return (status: rc, packetType: outType.value, payload: data);
    } finally {
      calloc.free(outType);
      calloc.free(outLen);
      if (buf != nullptr) calloc.free(buf);
    }
  }

  /// Returns the native status (1 = accepted, 0 = timed out, -1 = rejected by
  /// host) plus the host-supplied error text. Matches Windows
  /// `Osmium_AuthenticateClient`, which retries over the relay on timeout but
  /// not on an explicit rejection.
  (int, String) authenticateClient({
    required Pointer<Void> transport,
    required Uint8List authTag32,
    required OsmiumSettings settings,
    int timeoutMs = 6000,
  }) {
    final b = _bindings;
    if (b == null || transport == nullptr) return (0, OsmiumI18n.current.engineIsnTReady);
    final tagPtr = calloc<Uint8>(32);
    final cfgPtr = _allocConfig(settings);
    final errBuf = calloc<Uint8>(512);
    try {
      tagPtr.asTypedList(32).setAll(0, authTag32.take(32));
      final status = b.authenticateClient(
        transport,
        tagPtr,
        cfgPtr,
        timeoutMs,
        errBuf.cast<Utf8>(),
        512,
      );
      return (status, errBuf.cast<Utf8>().toDartString());
    } finally {
      calloc.free(tagPtr);
      calloc.free(cfgPtr);
      calloc.free(errBuf);
    }
  }

  void destroyTransport(Pointer<Void>? transport) {
    if (transport == null || transport == nullptr) return;
    _bindings?.destroyTransport(transport);
  }

  Pointer<Void>? startSession({
    required Pointer<Void> transport,
    required int surfaceHandleId,
    required OsmiumSettings settings,
  }) {
    final b = _bindings;
    if (b == null || transport == nullptr) return null;
    final cfgPtr = _allocConfig(settings);
    final outSession = calloc<Pointer<Void>>();
    try {
      final ok = b.startSession(transport, surfaceHandleId, cfgPtr, outSession);
      if (ok == 0 || outSession.value == nullptr) return null;
      return outSession.value;
    } finally {
      calloc.free(cfgPtr);
      calloc.free(outSession);
    }
  }

  void stopSession(Pointer<Void>? session) {
    if (session == null || session == nullptr) return;
    _bindings?.stopSession(session);
  }

  bool attachAudioTransport({
    required Pointer<Void>? session,
    required Pointer<Void>? audioTransport,
  }) {
    final b = _bindings;
    if (b == null ||
        session == null ||
        session == nullptr ||
        audioTransport == null ||
        audioTransport == nullptr) {
      return false;
    }
    return b.attachAudioTransport(session, audioTransport) != 0;
  }

  void updateSurface(Pointer<Void>? session, int surfaceHandleId) {
    if (session == null || session == nullptr) return;
    _bindings?.updateSurface(session, surfaceHandleId);
  }

  SessionStatsSnapshot getStats(Pointer<Void>? session) {
    final b = _bindings;
    if (b == null || session == null || session == nullptr) {
      return const SessionStatsSnapshot();
    }
    final s = calloc<OsmiumMobileStatsStruct>();
    try {
      if (b.getStats(session, s) == 0) return const SessionStatsSnapshot();
      final r = s.ref;
      return SessionStatsSnapshot(
        fps: r.fps,
        rttMs: r.rttMs,
        bitrateKbps: r.bitrateKbps,
        packetLossPercent: r.packetLossPercentX100 / 100.0,
        decodeTimeMs: r.decodeTimeUs / 1000.0,
        videoWidth: r.videoWidth,
        videoHeight: r.videoHeight,
        codecId: r.codecId,
        colorFlags: r.colorFlags,
        transportRoute: r.transportRoute,
        receivedFrames: r.receivedFrames,
        droppedFrames: r.droppedFrames,
        firstFrameRendered: r.firstFrameRendered != 0,
        sessionActive: r.sessionActive != 0,
      );
    } finally {
      calloc.free(s);
    }
  }

  int getStalledVideoRoute(Pointer<Void>? session) {
    if (session == null || session == nullptr) return 0;
    return _bindings?.getStalledVideoRoute?.call(session) ?? 0;
  }

  void requestRecoveryKeyframe(Pointer<Void>? session) {
    if (session == null || session == nullptr) return;
    _bindings?.requestRecoveryKeyframe?.call(session);
  }

  Map<String, Object?>? getSessionDiagnostics(Pointer<Void>? session) {
    final get = _bindings?.getSessionDiagnostics;
    if (get == null || session == null || session == nullptr) return null;

    final data = calloc<OsmiumMobileSessionDiagnosticsStruct>();
    try {
      if (get(session, data) == 0) return null;
      final r = data.ref;
      return {
        'videoPackets': r.videoPackets,
        'parityPackets': r.parityPackets,
        'completedKeyframes': r.completedKeyframes,
        'framesPassedToDecoder': r.framesPassedToDecoder,
        'renderedFrames': r.renderedFrames,
        'idrRequests': r.idrRequests,
        'keyframeNacks': r.keyframeNacks,
        'pipelineRecoveries': r.pipelineRecoveries,
        'hardRecoveries': r.hardRecoveries,
        'queuedFrames': r.queuedFrames,
        'waitingForKeyframe': r.waitingForKeyframe != 0,
        'decoderWaitingForKeyframe': r.decoderWaitingForKeyframe != 0,
        'surfaceReady': r.surfaceReady != 0,
        'lastTrafficAgeMs': r.lastTrafficAgeMs,
        'lastVideoPacketAgeMs': r.lastVideoPacketAgeMs,
        'lastRenderAgeMs': r.lastRenderAgeMs,
      };
    } finally {
      calloc.free(data);
    }
  }

  NativeEngineEvent? pollEvent(Pointer<Void>? session) {
    final b = _bindings;
    if (b == null || session == null || session == nullptr) return null;

    final ev = calloc<OsmiumMobileEventStruct>();
    var cap = 4096;
    var buf = calloc<Uint8>(cap);
    try {
      var res = b.pollEvent(session, ev, buf, cap);
      if (res == -1 &&
          ev.ref.payloadLen > cap &&
          ev.ref.payloadLen <= 2 * 1024 * 1024) {
        calloc.free(buf);
        cap = ev.ref.payloadLen;
        buf = calloc<Uint8>(cap);
        res = b.pollEvent(session, ev, buf, cap);
      }
      if (res <= 0) return null;
      final len = ev.ref.payloadLen.clamp(0, cap);
      return NativeEngineEvent(
        type: ev.ref.type,
        flags: ev.ref.flags,
        payload: len > 0
            ? Uint8List.fromList(buf.asTypedList(len))
            : Uint8List(0),
      );
    } finally {
      calloc.free(ev);
      calloc.free(buf);
    }
  }

  void sendMouseMove(
    Pointer<Void>? session, {
    required bool absolute,
    required double x,
    required double y,
  }) {
    if (session == null || session == nullptr) return;
    _bindings?.sendMouseMove(session, absolute ? 1 : 0, x, y);
  }

  void sendMouseButton(
    Pointer<Void>? session, {
    required int button,
    required bool isDown,
  }) {
    if (session == null || session == nullptr) return;
    _bindings?.sendMouseButton(session, button, isDown ? 1 : 0);
  }

  void releaseMouseButtons(Pointer<Void>? session) {
    if (session == null || session == nullptr) return;
    final release = _bindings?.releaseHeldInput;
    if (release != null) {
      release(session, 0);
      return;
    }
    // Older engines ignore releases for buttons that aren't held.
    for (var button = 1; button <= 5; button++) {
      sendMouseButton(session, button: button, isDown: false);
    }
  }

  bool sendMouseClick(
    Pointer<Void>? session, {
    required int button,
    double? x,
    double? y,
  }) {
    final send = _bindings?.sendMouseClick;
    if (send == null || session == null || session == nullptr ||
        button < 1 || button > 5) {
      return false;
    }

    if (x != null && y != null) {
      send(session, button, 1, x, y);
    } else {
      send(session, button, 0, 0, 0);
    }
    return true;
  }

  void sendMouseWheel(
    Pointer<Void>? session, {
    required int dx,
    required int dy,
  }) {
    if (session == null || session == nullptr) return;
    _bindings?.sendMouseWheel(session, dx, dy);
  }

  /// Sends one touch frame: every contact on the screen, plus those lifted
  /// since the last frame.
  void sendTouch(
    Pointer<Void>? session, {
    required int seq,
    required List<TouchContact> contacts,
  }) {
    final b = _bindings;
    if (b == null || session == null || session == nullptr) return;
    final count = math.min(contacts.length, TouchContact.maxContacts);
    final buf = _touchBuf ??= calloc<Uint8>(
      TouchContact.maxContacts * TouchContact.byteSize,
    );
    final data = ByteData.sublistView(
      buf.asTypedList(TouchContact.maxContacts * TouchContact.byteSize),
    );
    for (var i = 0; i < count; i++) {
      final c = contacts[i];
      final o = i * TouchContact.byteSize;
      data
        ..setUint8(o, c.id)
        ..setUint8(o + 1, c.phase.index + 1)
        ..setUint16(o + 2, 0, Endian.little)
        ..setFloat32(o + 4, c.x.clamp(0.0, 1.0), Endian.little)
        ..setFloat32(o + 8, c.y.clamp(0.0, 1.0), Endian.little);
    }
    b.sendTouch(session, seq & 0xFFFF, buf, count);
  }

  Pointer<Uint8>? _touchBuf;

  void sendKey(
    Pointer<Void>? session, {
    required int vk,
    required int scan,
    required bool isDown,
    bool isExtended = false,
  }) {
    if (session == null || session == nullptr) return;
    _bindings?.sendKey(session, vk, scan, isDown ? 1 : 0, isExtended ? 1 : 0);
  }

  void sendUnicodeText(Pointer<Void>? session, String text) {
    if (session == null || session == nullptr || text.isEmpty) return;
    final bytes = utf8.encode(text);
    final ptr = calloc<Uint8>(bytes.length + 1);
    try {
      ptr.asTypedList(bytes.length).setAll(0, bytes);
      ptr[bytes.length] = 0;
      _bindings?.sendUnicodeText(session, ptr.cast<Utf8>(), bytes.length);
    } finally {
      calloc.free(ptr);
    }
  }

  void sendGamepad(
    Pointer<Void>? session, {
    required int controllerIndex,
    required bool connected,
    required int buttonsMask,
    required int leftTrigger,
    required int rightTrigger,
    required int leftThumbX,
    required int leftThumbY,
    required int rightThumbX,
    required int rightThumbY,
  }) {
    if (session == null || session == nullptr) return;
    final gp = calloc<OsmiumMobileGamepadStateStruct>();
    try {
      gp.ref
        ..controllerIndex = controllerIndex
        ..connected = connected ? 1 : 0
        ..buttonsMask = buttonsMask
        ..leftTrigger = leftTrigger
        ..rightTrigger = rightTrigger
        ..leftThumbX = leftThumbX
        ..leftThumbY = leftThumbY
        ..rightThumbX = rightThumbX
        ..rightThumbY = rightThumbY;
      _bindings?.sendGamepad(session, gp);
    } finally {
      calloc.free(gp);
    }
  }

  int? presentedFrameId(Pointer<Void>? session) {
    if (session == null || session == nullptr) return null;
    return _bindings?.presentedFrameId?.call(session);
  }

  void switchDisplay(Pointer<Void>? session, int displayIndex) {
    if (session == null || session == nullptr) return;
    _bindings?.switchDisplay(session, displayIndex);
  }

  bool setHostDisplayScale(
    Pointer<Void>? session,
    int displayToken,
    int displayIndex,
    int scale,
  ) {
    if (session == null || session == nullptr) return false;
    final setScale = _bindings?.setHostDisplayScale;
    return setScale != null &&
        setScale(session, displayToken, displayIndex, scale) != 0;
  }

  bool setSuperScreen(
    Pointer<Void>? session, {
    required int requestId,
    required int width,
    required int height,
    required int refreshRate,
  }) {
    final fn = _bindings?.setSuperScreen;
    if (fn == null ||
        session == null ||
        session == nullptr ||
        requestId <= 0) {
      return false;
    }
    return fn(session, requestId, width, height, refreshRate) != 0;
  }

  void updateVideoParams(
    Pointer<Void>? session, {
    required int width,
    required int height,
    required int fps,
    required int bitrateKbps,
    required bool hdr,
    required bool yuv444,
  }) {
    if (session == null || session == nullptr) return;
    _bindings?.updateVideoParams(
      session,
      width,
      height,
      fps,
      bitrateKbps,
      hdr ? 1 : 0,
      yuv444 ? 1 : 0,
    );
  }

  bool get supportsHidMaestro => _bindings?.selectInputBackend != null;
  bool get supportsInputBackendSelection =>
      supportsHidMaestro || _bindings?.setInputBackend != null;

  void setInputBackend(Pointer<Void>? session, RemoteInputBackend backend) {
    if (session == null || session == nullptr) return;
    final select = _bindings?.selectInputBackend;
    if (select != null) {
      select(session, backend.wireValue);
    } else if (backend != RemoteInputBackend.hidMaestro) {
      _bindings?.setInputBackend?.call(
        session,
        backend == RemoteInputBackend.usbIp ? 1 : 0,
      );
    }
  }

  void setMouseMode(
    Pointer<Void>? session, {
    required int mouseMode,
    required bool hideHostCursor,
    bool hideOnSecureDesktop = false,
  }) {
    if (session == null || session == nullptr) return;
    final hideMode = !hideHostCursor ? 0 : (hideOnSecureDesktop ? 2 : 1);
    _bindings?.setMouseMode(session, mouseMode, hideMode);
  }

  void setAudioMute(Pointer<Void>? session, bool muted) {
    if (session == null || session == nullptr) return;
    _bindings?.setAudioMute(session, muted ? 1 : 0);
  }

  /// Local playback volume of the received audio, 0..1. No-op when the engine
  /// build predates the export.
  void setAudioVolume(Pointer<Void>? session, double volume) {
    if (session == null || session == nullptr) return;
    _bindings?.setAudioVolume?.call(session, volume.clamp(0.0, 1.0).toDouble());
  }

  void setVirtualAudio(
    Pointer<Void>? session, {
    required bool virtualSpeaker,
    required bool virtualMic,
  }) {
    if (session == null || session == nullptr) return;
    _bindings?.setVirtualAudio(
      session,
      virtualSpeaker ? 1 : 0,
      virtualMic ? 1 : 0,
    );
  }

  bool setMicCaptureEnabled(Pointer<Void>? session, bool enabled) {
    if (session == null || session == nullptr) return false;
    return _bindings?.setMicCaptureEnabled(session, enabled ? 1 : 0) == 1;
  }

  void setTextFocusTracking(Pointer<Void>? session, bool enabled) {
    if (session == null || session == nullptr) return;
    _bindings?.setTextFocusTracking(session, enabled ? 1 : 0);
  }

  void sendSystemAction(Pointer<Void>? session, int action) {
    if (session == null || session == nullptr) return;
    _bindings?.sendSystemAction(session, action);
  }

  bool get supportsLockPin => _bindings?.sendLockPin != null;

  bool sendLockPin(Pointer<Void>? session, int readyAt, String pin) {
    final send = _bindings?.sendLockPin;
    if (send == null || session == null || session == nullptr || readyAt <= 0 ||
        pin.length < 4 || pin.length > 127) {
      return false;
    }
    final digits = calloc<Uint8>(pin.length);
    try {
      for (var i = 0; i < pin.length; i++) {
        final value = pin.codeUnitAt(i);
        if (value < 48 || value > 57) return false;
        digits[i] = value;
      }
      return send(session, readyAt, digits, pin.length) == 1;
    } finally {
      digits.asTypedList(pin.length).fillRange(0, pin.length, 0);
      calloc.free(digits);
    }
  }

  void requestIdr(Pointer<Void>? session) {
    if (session == null || session == nullptr) return;
    _bindings?.requestIdr(session);
  }

  bool sendAuxData(Pointer<Void>? session, Uint8List data) {
    if (session == null || session == nullptr || data.isEmpty) return false;
    final ptr = calloc<Uint8>(data.length);
    try {
      ptr.asTypedList(data.length).setAll(0, data);
      return (_bindings?.sendAuxData(session, ptr, data.length) ?? 0) != 0;
    } finally {
      calloc.free(ptr);
    }
  }

  Pointer<OsmiumMobileClientConfigStruct> _allocConfig(OsmiumSettings s) {
    final ptr = calloc<OsmiumMobileClientConfigStruct>();
    var codec = s.codecPref;
    if ((Platform.isIOS || isHarmonyOS) &&
        (codec == VideoCodecPref.auto || codec == VideoCodecPref.av1) &&
        !supportsAv1) {
      codec = VideoCodecPref.hevc;
    }
    if (isHarmonyOS &&
        (codec == VideoCodecPref.auto || codec == VideoCodecPref.hevc) &&
        !supportsHevc) {
      codec = VideoCodecPref.h264;
    }
    ptr.ref
      ..desiredWidth = s.desiredWidth
      ..desiredHeight = s.desiredHeight
      ..desiredFps = s.desiredFps
      ..desiredBitrateKbps = s.streamBitrateKbps
      ..codecPreference = codec.index
      ..enableHdr = s.enableHdr && !isHarmonyOS ? 1 : 0
      ..enableYuv444 = s.enableYuv444 ? 1 : 0
      ..enableAudio = s.enableAudio ? 1 : 0
      ..mouseMode =
          0; // 0 = Absolute (used by both DirectTouch & virtual cursor mapping)
    return ptr;
  }
}
