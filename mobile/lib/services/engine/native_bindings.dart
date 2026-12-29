import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:osmium_network/mainland_p2p_monitor.dart';
import 'package:osmium_mobile/core/mobile_platform.dart';

final class OsmiumMobileClientConfigStruct extends Struct {
  @Int32()
  external int desiredWidth;
  @Int32()
  external int desiredHeight;
  @Int32()
  external int desiredFps;
  @Int32()
  external int desiredBitrateKbps;
  @Int32()
  external int codecPreference;
  @Int32()
  external int enableHdr;
  @Int32()
  external int enableYuv444;
  @Int32()
  external int enableAudio;
  @Int32()
  external int mouseMode;
}

final class OsmiumMobileStatsStruct extends Struct {
  @Uint32()
  external int fps;
  @Uint32()
  external int rttMs;
  @Uint32()
  external int bitrateKbps;
  @Uint32()
  external int packetLossPercentX100;
  @Uint32()
  external int decodeTimeUs;
  @Uint32()
  external int videoWidth;
  @Uint32()
  external int videoHeight;
  @Uint32()
  external int codecId;
  @Uint32()
  external int colorFlags;
  @Int32()
  external int transportRoute;
  @Uint32()
  external int receivedFrames;
  @Uint32()
  external int droppedFrames;
  @Int32()
  external int firstFrameRendered;
  @Int32()
  external int sessionActive;
}

final class OsmiumMobileSessionDiagnosticsStruct extends Struct {
  @Uint32()
  external int videoPackets;
  @Uint32()
  external int parityPackets;
  @Uint32()
  external int completedKeyframes;
  @Uint32()
  external int framesPassedToDecoder;
  @Uint32()
  external int renderedFrames;
  @Uint32()
  external int idrRequests;
  @Uint32()
  external int keyframeNacks;
  @Uint32()
  external int pipelineRecoveries;
  @Uint32()
  external int hardRecoveries;
  @Uint32()
  external int queuedFrames;
  @Uint32()
  external int waitingForKeyframe;
  @Uint32()
  external int decoderWaitingForKeyframe;
  @Uint32()
  external int surfaceReady;
  @Int32()
  external int lastTrafficAgeMs;
  @Int32()
  external int lastVideoPacketAgeMs;
  @Int32()
  external int lastRenderAgeMs;
}

final class OsmiumMobileGamepadStateStruct extends Struct {
  @Uint8()
  external int controllerIndex;
  @Uint8()
  external int connected;
  @Uint16()
  external int buttonsMask;
  @Uint8()
  external int leftTrigger;
  @Uint8()
  external int rightTrigger;
  @Int16()
  external int leftThumbX;
  @Int16()
  external int leftThumbY;
  @Int16()
  external int rightThumbX;
  @Int16()
  external int rightThumbY;
}

final class OsmiumMobileEventStruct extends Struct {
  @Int32()
  external int type;
  @Int32()
  external int flags;
  @Int32()
  external int payloadLen;
}

class NativeBindings {
  NativeBindings._(this._lib) {
    generateKeyPair = _lib
        .lookupFunction<
          Int32 Function(
            Pointer<Uint8>,
            Pointer<Int32>,
            Pointer<Pointer<Void>>,
          ),
          int Function(Pointer<Uint8>, Pointer<Int32>, Pointer<Pointer<Void>>)
        >('OsmiumMobile_GenerateKeyPair');

    deriveSessionMaterial = _lib
        .lookupFunction<
          Int32 Function(
            Pointer<Void>,
            Pointer<Uint8>,
            Int32,
            Pointer<Uint8>,
            Pointer<Uint8>,
            Int32,
            Pointer<Utf8>,
            Pointer<Uint8>,
            Pointer<Uint8>,
          ),
          int Function(
            Pointer<Void>,
            Pointer<Uint8>,
            int,
            Pointer<Uint8>,
            Pointer<Uint8>,
            int,
            Pointer<Utf8>,
            Pointer<Uint8>,
            Pointer<Uint8>,
          )
        >('OsmiumMobile_DeriveSessionMaterial');

    destroyKeyPair = _lib
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('OsmiumMobile_DestroyKeyPair');

    deriveAudioKey = _lib
        .lookupFunction<
          Int32 Function(Pointer<Uint8>, Pointer<Uint8>),
          int Function(Pointer<Uint8>, Pointer<Uint8>)
        >('OsmiumMobile_DeriveAudioKey');

    createSessionTransport = _lib
        .lookupFunction<
          Int32 Function(
            Pointer<Utf8>,
            Uint16,
            Int32,
            Int32,
            Pointer<Pointer<Void>>,
            Pointer<Utf8>,
            Int32,
          ),
          int Function(
            Pointer<Utf8>,
            int,
            int,
            int,
            Pointer<Pointer<Void>>,
            Pointer<Utf8>,
            int,
          )
        >('OsmiumMobile_CreateSessionTransport');

    setNatPunchConservative = _lib
        .lookupFunction<
          Void Function(Int32),
          void Function(int)
        >('OsmiumMobile_SetNatPunchConservative');

    configureTransportP2pUpgrade = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Int32, Pointer<Utf8>, Uint16, Int32, Int32),
          void Function(Pointer<Void>, int, Pointer<Utf8>, int, int, int)
        >('OsmiumMobile_ConfigureTransportP2pUpgrade');

    getTransportRoute = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>),
          int Function(Pointer<Void>)
        >('OsmiumMobile_GetTransportRoute');
    try {
      setTransportRelayPreference = _lib.lookupFunction<
          Int32 Function(Pointer<Void>, Int32),
          int Function(Pointer<Void>, int)>('OsmiumMobile_SetTransportRelayPreference');
    } on ArgumentError {
      setTransportRelayPreference = null;
    }

    connectPeerP2P = _lib
        .lookupFunction<
          Int32 Function(
            Pointer<Void>,
            Pointer<Uint8>,
            Pointer<Utf8>,
            Int32,
            Pointer<Int32>,
            Pointer<Utf8>,
            Int32,
          ),
          int Function(
            Pointer<Void>,
            Pointer<Uint8>,
            Pointer<Utf8>,
            int,
            Pointer<Int32>,
            Pointer<Utf8>,
            int,
          )
        >('OsmiumMobile_ConnectPeerP2P');
    try {
      readPunchTiming = _lib.lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<Utf8>, Int32),
          int Function(Pointer<Void>, Pointer<Utf8>, int)>('OsmiumMobile_ReadPunchTiming');
    } on ArgumentError {
      readPunchTiming = null;
    }

    setTransportPunchHint = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Int32, Int32),
          void Function(Pointer<Void>, int, int)
        >('OsmiumMobile_SetTransportPunchHint');

    enableRelay = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<Uint8>, Pointer<Utf8>),
          int Function(Pointer<Void>, Pointer<Uint8>, Pointer<Utf8>)
        >('OsmiumMobile_EnableRelay');

    pushRelayBatch = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32),
          int Function(Pointer<Void>, Pointer<Uint8>, int)
        >('OsmiumMobile_PushRelayBatch');

    pollRelayOutgoing = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32, Pointer<Int32>),
          int Function(Pointer<Void>, Pointer<Uint8>, int, Pointer<Int32>)
        >('OsmiumMobile_PollRelayOutgoing');

    setTransportKey = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<Uint8>),
          int Function(Pointer<Void>, Pointer<Uint8>)
        >('OsmiumMobile_SetTransportKey');

    setTransportEncryption = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>, Int32),
          int Function(Pointer<Void>, int)
        >('OsmiumMobile_SetTransportEncryption');

    setTransportKcpEnabled = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>, Int32),
          int Function(Pointer<Void>, int)
        >('OsmiumMobile_SetTransportKcpEnabled');

    setTransportHostRole = _lib
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('OsmiumMobile_SetTransportHostRole');

    closeTransport = _lib
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('OsmiumMobile_CloseTransport');

    transportGetKcpWaitSnd = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>),
          int Function(Pointer<Void>)
        >('OsmiumMobile_TransportGetKcpWaitSnd');

    transportSendPacket = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>, Uint8, Pointer<Uint8>, Int32),
          int Function(Pointer<Void>, int, Pointer<Uint8>, int)
        >('OsmiumMobile_TransportSendPacket');

    transportReceivePacket = _lib
        .lookupFunction<
          Int32 Function(
            Pointer<Void>,
            Pointer<Uint8>,
            Pointer<Uint8>,
            Int32,
            Int32,
            Pointer<Int32>,
          ),
          int Function(
            Pointer<Void>,
            Pointer<Uint8>,
            Pointer<Uint8>,
            int,
            int,
            Pointer<Int32>,
          )
        >('OsmiumMobile_TransportReceivePacket');

    authenticateClient = _lib
        .lookupFunction<
          Int32 Function(
            Pointer<Void>,
            Pointer<Uint8>,
            Pointer<OsmiumMobileClientConfigStruct>,
            Int32,
            Pointer<Utf8>,
            Int32,
          ),
          int Function(
            Pointer<Void>,
            Pointer<Uint8>,
            Pointer<OsmiumMobileClientConfigStruct>,
            int,
            Pointer<Utf8>,
            int,
          )
        >('OsmiumMobile_AuthenticateClient');

    destroyTransport = _lib
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('OsmiumMobile_DestroyTransport');

    startSession = _lib
        .lookupFunction<
          Int32 Function(
            Pointer<Void>,
            Int64,
            Pointer<OsmiumMobileClientConfigStruct>,
            Pointer<Pointer<Void>>,
          ),
          int Function(
            Pointer<Void>,
            int,
            Pointer<OsmiumMobileClientConfigStruct>,
            Pointer<Pointer<Void>>,
          )
        >('OsmiumMobile_StartSession');

    stopSession = _lib
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('OsmiumMobile_StopSession');

    attachAudioTransport = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<Void>),
          int Function(Pointer<Void>, Pointer<Void>)
        >('OsmiumMobile_AttachAudioTransport');

    updateSurface = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Int64),
          void Function(Pointer<Void>, int)
        >('OsmiumMobile_UpdateSurface');

    getStats = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<OsmiumMobileStatsStruct>),
          int Function(Pointer<Void>, Pointer<OsmiumMobileStatsStruct>)
        >('OsmiumMobile_GetStats');

    pollEvent = _lib
        .lookupFunction<
          Int32 Function(
            Pointer<Void>,
            Pointer<OsmiumMobileEventStruct>,
            Pointer<Uint8>,
            Int32,
          ),
          int Function(
            Pointer<Void>,
            Pointer<OsmiumMobileEventStruct>,
            Pointer<Uint8>,
            int,
          )
        >('OsmiumMobile_PollEvent');

    sendMouseMove = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Int32, Float, Float),
          void Function(Pointer<Void>, int, double, double)
        >('OsmiumMobile_SendMouseMove');

    sendMouseButton = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Uint8, Int32),
          void Function(Pointer<Void>, int, int)
        >('OsmiumMobile_SendMouseButton');

    sendMouseWheel = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Int16, Int16),
          void Function(Pointer<Void>, int, int)
        >('OsmiumMobile_SendMouseWheel');

    sendKey = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Uint16, Uint16, Int32, Int32),
          void Function(Pointer<Void>, int, int, int, int)
        >('OsmiumMobile_SendKey');

    sendUnicodeText = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Pointer<Utf8>, Int32),
          void Function(Pointer<Void>, Pointer<Utf8>, int)
        >('OsmiumMobile_SendUnicodeText');

    sendGamepad = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Pointer<OsmiumMobileGamepadStateStruct>),
          void Function(Pointer<Void>, Pointer<OsmiumMobileGamepadStateStruct>)
        >('OsmiumMobile_SendGamepad');

    sendTouch = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Uint16, Pointer<Uint8>, Int32),
          void Function(Pointer<Void>, int, Pointer<Uint8>, int)
        >('OsmiumMobile_SendTouch');

    switchDisplay = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Int32),
          void Function(Pointer<Void>, int)
        >('OsmiumMobile_SwitchDisplay');

    updateVideoParams = _lib
        .lookupFunction<
          Void Function(
            Pointer<Void>,
            Int32,
            Int32,
            Int32,
            Int32,
            Int32,
            Int32,
          ),
          void Function(Pointer<Void>, int, int, int, int, int, int)
        >('OsmiumMobile_UpdateVideoParams');

    setMouseMode = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Int32, Int32),
          void Function(Pointer<Void>, int, int)
        >('OsmiumMobile_SetMouseMode');

    setAudioMute = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Int32),
          void Function(Pointer<Void>, int)
        >('OsmiumMobile_SetAudioMute');

    setVirtualAudio = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Int32, Int32),
          void Function(Pointer<Void>, int, int)
        >('OsmiumMobile_SetVirtualAudio');

    setMicCaptureEnabled = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>, Int32),
          int Function(Pointer<Void>, int)
        >('OsmiumMobile_SetMicCaptureEnabled');

    setTextFocusTracking = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Int32),
          void Function(Pointer<Void>, int)
        >('OsmiumMobile_SetTextFocusTracking');

    sendSystemAction = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Int32),
          void Function(Pointer<Void>, int)
        >('OsmiumMobile_SendSystemAction');

    if (_lib.providesSymbol('OsmiumMobile_SendLockPin')) {
      sendLockPin = _lib.lookupFunction<
        Int32 Function(Pointer<Void>, Uint64, Pointer<Uint8>, Int32),
        int Function(Pointer<Void>, int, Pointer<Uint8>, int)
      >('OsmiumMobile_SendLockPin');
    }

    requestIdr = _lib
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('OsmiumMobile_RequestIdr');

    sendAuxData = _lib
        .lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<Uint8>, Int32),
          int Function(Pointer<Void>, Pointer<Uint8>, int)
        >('OsmiumMobile_SendAuxData');
  }

  final DynamicLibrary _lib;
  late final mainlandP2pMonitor = MainlandP2pMonitor.tryLoad(_lib);

  late final createLanTransport = _lib.lookupFunction<
      Pointer<Void> Function(Uint32, Pointer<Uint16>),
      Pointer<Void> Function(int, Pointer<Uint16>)>('OsmiumMobile_CreateLanTransport');
  late final connectLanTransport = _lib.lookupFunction<
      Int32 Function(Pointer<Void>, Uint32, Uint16, Pointer<Uint8>),
      int Function(Pointer<Void>, int, int, Pointer<Uint8>)>('OsmiumMobile_ConnectLanTransport');

  static NativeBindings? _instance;

  static NativeBindings? tryLoad() {
    if (_instance != null) return _instance;
    if (!Platform.isAndroid && !Platform.isIOS && !isHarmonyOS) return null;
    try {
      final lib = Platform.isIOS
          ? DynamicLibrary.process()
          : DynamicLibrary.open('libosmium_mobile_engine.so');
      _instance = NativeBindings._(lib);
      return _instance;
    } catch (_) {
      return null;
    }
  }

  late final _hasDecoder = _lib.lookupFunction<Int32 Function(Int32), int Function(int)>(
    isHarmonyOS ? 'OsmiumMobile_HasDecoder' : 'OsmiumMac_IsHardwareDecodeSupported',
  );

  late final bool supportsAv1 = (!isHarmonyOS && !Platform.isIOS) || _hasDecoder(3) != 0;
  late final bool supportsHevc = !isHarmonyOS || _hasDecoder(2) != 0;

  late final int Function(
    Pointer<Uint8>,
    Pointer<Int32>,
    Pointer<Pointer<Void>>,
  )
  generateKeyPair;
  late final int Function(
    Pointer<Void>,
    Pointer<Uint8>,
    int,
    Pointer<Uint8>,
    Pointer<Uint8>,
    int,
    Pointer<Utf8>,
    Pointer<Uint8>,
    Pointer<Uint8>,
  )
  deriveSessionMaterial;
  late final void Function(Pointer<Void>) destroyKeyPair;
  late final int Function(Pointer<Uint8>, Pointer<Uint8>) deriveAudioKey;

  late final int Function(
    Pointer<Utf8>,
    int,
    int,
    int,
    Pointer<Pointer<Void>>,
    Pointer<Utf8>,
    int,
  )
  createSessionTransport;
  late final int Function(
    Pointer<Void>,
    Pointer<Uint8>,
    Pointer<Utf8>,
    int,
    Pointer<Int32>,
    Pointer<Utf8>,
    int,
  )
  connectPeerP2P;
  late final int Function(Pointer<Void>, Pointer<Utf8>, int)? readPunchTiming;
  late final void Function(Pointer<Void>, int, int) setTransportPunchHint;
  late final int Function(Pointer<Void>, Pointer<Uint8>, Pointer<Utf8>)
  enableRelay;
  late final int Function(Pointer<Void>, Pointer<Uint8>, int) pushRelayBatch;
  late final int Function(Pointer<Void>, Pointer<Uint8>, int, Pointer<Int32>)
  pollRelayOutgoing;
  late final int Function(Pointer<Void>, Pointer<Uint8>) setTransportKey;
  late final int Function(Pointer<Void>, int) setTransportEncryption;
  late final int Function(Pointer<Void>, int) setTransportKcpEnabled;
  late final void Function(Pointer<Void>) setTransportHostRole;
  late final void Function(Pointer<Void>) closeTransport;
  late final int Function(Pointer<Void>) transportGetKcpWaitSnd;
  late final int Function(Pointer<Void>, int, Pointer<Uint8>, int)
  transportSendPacket;
  late final int Function(
    Pointer<Void>,
    Pointer<Uint8>,
    Pointer<Uint8>,
    int,
    int,
    Pointer<Int32>,
  )
  transportReceivePacket;
  late final void Function(int) setNatPunchConservative;
  late final void Function(Pointer<Void>, int, Pointer<Utf8>, int, int, int)
  configureTransportP2pUpgrade;
  late final int Function(Pointer<Void>) getTransportRoute;
  late final int Function(Pointer<Void>)? getTransportLossSample =
      _lookupTransportLossSample();
  late final int Function(Pointer<Void>, int)? setTransportRelayPreference;
  late final int Function(
    Pointer<Void>,
    Pointer<Uint8>,
    Pointer<OsmiumMobileClientConfigStruct>,
    int,
    Pointer<Utf8>,
    int,
  )
  authenticateClient;
  late final void Function(Pointer<Void>) destroyTransport;

  late final int Function(
    Pointer<Void>,
    int,
    Pointer<OsmiumMobileClientConfigStruct>,
    Pointer<Pointer<Void>>,
  )
  startSession;
  late final void Function(Pointer<Void>) stopSession;
  late final int Function(Pointer<Void>, Pointer<Void>) attachAudioTransport;
  late final void Function(Pointer<Void>, int) updateSurface;
  late final int Function(Pointer<Void>, Pointer<OsmiumMobileStatsStruct>)
  getStats;
  late final int Function(Pointer<Void>, Pointer<OsmiumMobileSessionDiagnosticsStruct>)?
      getSessionDiagnostics = _lookupSessionDiagnostics();

  late final int Function(Pointer<Void>)? getStalledVideoRoute =
      _lookupStalledVideoRoute();

  late final void Function(Pointer<Void>)? enableIpv4Standby =
      _lookupEnableIpv4Standby();

  late final void Function(Pointer<Void>, int)? requestIpv4StandbySwitch =
      _lookupRequestIpv4StandbySwitch();

  late final void Function(Pointer<Void>, int)? setAutomaticRelayFallback =
      _lookupAutomaticRelayFallback();

  late final int Function(Pointer<Void>)? getDirectStandbyStatus =
      _lookupDirectStandbyStatus();

  late final void Function(Pointer<Void>)? requestRecoveryKeyframe =
      _lookupRecoveryKeyframe();
  late final int Function(
    Pointer<Void>,
    Pointer<OsmiumMobileEventStruct>,
    Pointer<Uint8>,
    int,
  )
  pollEvent;

  late final void Function(Pointer<Void>, int, double, double) sendMouseMove;
  late final void Function(Pointer<Void>, int, int) sendMouseButton;
  late final void Function(Pointer<Void>, int)? releaseHeldInput =
      _lib.providesSymbol('OsmiumMobile_ReleaseHeldInput')
      ? _lib.lookupFunction<
          Void Function(Pointer<Void>, Int32),
          void Function(Pointer<Void>, int)
        >('OsmiumMobile_ReleaseHeldInput')
      : null;
  late final void Function(Pointer<Void>, int, int, double, double)?
      sendMouseClick = _lookupSendMouseClick();
  late final void Function(Pointer<Void>, int, int) sendMouseWheel;
  late final void Function(Pointer<Void>, int, int, int, int) sendKey;
  late final void Function(Pointer<Void>, Pointer<Utf8>, int) sendUnicodeText;
  late final void Function(
    Pointer<Void>,
    Pointer<OsmiumMobileGamepadStateStruct>,
  )
  sendGamepad;
  late final void Function(Pointer<Void>, int, Pointer<Uint8>, int) sendTouch;
  late final void Function(Pointer<Void>, int) switchDisplay;
  late final int Function(Pointer<Void>)? presentedFrameId =
      _lib.providesSymbol('OsmiumMobile_PresentedFrameId')
      ? _lib.lookupFunction<Uint32 Function(Pointer<Void>), int Function(Pointer<Void>)>(
          'OsmiumMobile_PresentedFrameId',
        )
      : null;
  late final int Function(Pointer<Void>, int, int, int, int)? setSuperScreen =
      _lib.providesSymbol('OsmiumMobile_SetSuperScreen')
      ? _lib.lookupFunction<
          Int32 Function(Pointer<Void>, Uint32, Int32, Int32, Int32),
          int Function(Pointer<Void>, int, int, int, int)
        >('OsmiumMobile_SetSuperScreen')
      : null;
  late final int Function(Pointer<Void>, int, int, int)? setHostDisplayScale =
      _lookupSetHostDisplayScale();
  late final void Function(Pointer<Void>, int, int, int, int, int, int)
  updateVideoParams;
  late final void Function(Pointer<Void>, int, int) setMouseMode;
  late final void Function(Pointer<Void>, int)? setInputBackend =
      _lib.providesSymbol('OsmiumMobile_SetInputBackend')
      ? _lib.lookupFunction<
          Void Function(Pointer<Void>, Int32),
          void Function(Pointer<Void>, int)
        >('OsmiumMobile_SetInputBackend')
      : null;
  late final void Function(Pointer<Void>, int)? selectInputBackend =
      _lib.providesSymbol('OsmiumMobile_SelectInputBackend')
      ? _lib.lookupFunction<
          Void Function(Pointer<Void>, Int32),
          void Function(Pointer<Void>, int)
        >('OsmiumMobile_SelectInputBackend')
      : null;
  late final void Function(Pointer<Void>, int) setAudioMute;

  /// Local playback gain. Optional: engine builds that do not export it (the
  /// iOS library is built separately) keep working, the slider just does
  /// nothing there. Resolved lazily so it can never break [tryLoad].
  late final void Function(Pointer<Void>, double)? setAudioVolume =
      _lookupSetAudioVolume();

  int Function(Pointer<Void>, int, int, int)? _lookupSetHostDisplayScale() {
    try {
      return _lib.lookupFunction<
        Int32 Function(Pointer<Void>, Uint32, Int32, Int32),
        int Function(Pointer<Void>, int, int, int)
      >('OsmiumMobile_SetHostDisplayScale');
    } on ArgumentError {
      return null;
    }
  }

  int Function(Pointer<Void>, Pointer<OsmiumMobileSessionDiagnosticsStruct>)?
  _lookupSessionDiagnostics() {
    try {
      return _lib.lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<OsmiumMobileSessionDiagnosticsStruct>),
        int Function(Pointer<Void>, Pointer<OsmiumMobileSessionDiagnosticsStruct>)
      >('OsmiumMobile_GetSessionDiagnostics');
    } catch (_) {
      return null;
    }
  }

  int Function(Pointer<Void>)? _lookupStalledVideoRoute() {
    try {
      return _lib.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>(
        'OsmiumMobile_GetStalledVideoRoute',
      );
    } on ArgumentError {
      return null;
    }
  }

  void Function(Pointer<Void>)? _lookupEnableIpv4Standby() {
    try {
      return _lib.lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('OsmiumMobile_EnableIpv4Standby');
    } on ArgumentError {
      return null;
    }
  }

  void Function(Pointer<Void>, int)? _lookupRequestIpv4StandbySwitch() {
    try {
      return _lib.lookupFunction<
        Void Function(Pointer<Void>, Int32),
        void Function(Pointer<Void>, int)
      >('OsmiumMobile_RequestIpv4StandbySwitch');
    } on ArgumentError {
      return null;
    }
  }

  int Function(Pointer<Void>)? _lookupDirectStandbyStatus() {
    try {
      return _lib.lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('OsmiumMobile_GetDirectStandbyStatus');
    } on ArgumentError {
      return null;
    }
  }

  void Function(Pointer<Void>, int)? _lookupAutomaticRelayFallback() {
    try {
      return _lib.lookupFunction<
        Void Function(Pointer<Void>, Int32),
        void Function(Pointer<Void>, int)
      >('OsmiumMobile_SetAutomaticRelayFallback');
    } on ArgumentError {
      return null;
    }
  }

  int Function(Pointer<Void>)? _lookupTransportLossSample() {
    try {
      return _lib.lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('OsmiumMobile_GetTransportLossSample');
    } on ArgumentError {
      return null;
    }
  }

  void Function(Pointer<Void>)? _lookupRecoveryKeyframe() {
    try {
      return _lib.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>(
        'OsmiumMobile_RequestRecoveryKeyframe',
      );
    } on ArgumentError {
      return null;
    }
  }

  void Function(Pointer<Void>, int, int, double, double)? _lookupSendMouseClick() {
    try {
      return _lib.lookupFunction<
        Void Function(Pointer<Void>, Uint8, Int32, Float, Float),
        void Function(Pointer<Void>, int, int, double, double)
      >('OsmiumMobile_SendMouseClick');
    } catch (_) {
      return null;
    }
  }

  void Function(Pointer<Void>, double)? _lookupSetAudioVolume() {
    try {
      return _lib.lookupFunction<
        Void Function(Pointer<Void>, Float),
        void Function(Pointer<Void>, double)
      >('OsmiumMobile_SetAudioVolume');
    } catch (_) {
      return null;
    }
  }

  late final void Function(Pointer<Void>, int, int) setVirtualAudio;
  late final int Function(Pointer<Void>, int) setMicCaptureEnabled;
  late final void Function(Pointer<Void>, int) setTextFocusTracking;
  late final void Function(Pointer<Void>, int) sendSystemAction;
  int Function(Pointer<Void>, int, Pointer<Uint8>, int)? sendLockPin;
  late final void Function(Pointer<Void>) requestIdr;
  late final int Function(Pointer<Void>, Pointer<Uint8>, int) sendAuxData;
}
