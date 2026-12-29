#pragma once

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(__GNUC__) || defined(__clang__)
#define OSMIUM_MOBILE_API __attribute__((visibility("default")))
#else
#define OSMIUM_MOBILE_API
#endif

typedef struct OsmiumMobileClientConfig
{
    int32_t desiredWidth;
    int32_t desiredHeight;
    int32_t desiredFps;
    int32_t desiredBitrateKbps;
    int32_t codecPreference; // 0=Auto, 1=H264, 2=HEVC, 3=AV1
    int32_t enableHdr;
    int32_t enableYuv444;
    int32_t enableAudio;
    int32_t mouseMode;
} OsmiumMobileClientConfig;

typedef struct OsmiumMobileStats
{
    uint32_t fps;
    uint32_t rttMs;
    uint32_t bitrateKbps;
    uint32_t packetLossPercentX100;
    uint32_t decodeTimeUs;
    uint32_t videoWidth;
    uint32_t videoHeight;
    uint32_t codecId;
    uint32_t colorFlags;
    int32_t transportRoute; // 0=Unknown, 1=LAN, 2=IPv6, 3=P2P, 4=Relay
    uint32_t receivedFrames;
    uint32_t droppedFrames;
    int32_t firstFrameRendered;
    int32_t sessionActive;
} OsmiumMobileStats;

typedef struct OsmiumMobileSessionDiagnostics
{
    uint32_t videoPackets;
    uint32_t parityPackets;
    uint32_t completedKeyframes;
    uint32_t framesPassedToDecoder;
    uint32_t renderedFrames;
    uint32_t idrRequests;
    uint32_t keyframeNacks;
    uint32_t pipelineRecoveries;
    uint32_t hardRecoveries;
    uint32_t queuedFrames;
    uint32_t waitingForKeyframe;
    uint32_t decoderWaitingForKeyframe;
    uint32_t surfaceReady;
    int32_t lastTrafficAgeMs;
    int32_t lastVideoPacketAgeMs;
    int32_t lastRenderAgeMs;
} OsmiumMobileSessionDiagnostics;

typedef struct OsmiumMobileGamepadState
{
    uint8_t controllerIndex;
    uint8_t connected;
    uint16_t buttonsMask;
    uint8_t leftTrigger;
    uint8_t rightTrigger;
    int16_t leftThumbX;
    int16_t leftThumbY;
    int16_t rightThumbX;
    int16_t rightThumbY;
} OsmiumMobileGamepadState;

// Event types polled safely from Dart via OsmiumMobile_PollEvent
// 1 = FirstFrameRendered (native-endian uint32_t[4] or [8], ms since session creation:
//     first video chunk, first complete keyframe, decode start, render. Android appends
//     codec create start, created, ready, first input queued. UINT32_MAX if unavailable.)
// 2 = HostStatusJson (UTF-8 JSON payload)
// 3 = AuxData (binary payload)
// 4 = SessionEnded (UTF-8 reason payload)
// 5 = RelayOutgoingPacket (wire packet to send over WSS relay; flags = isDroppable)
// 6 = HostTextFocus (u8 active, u8 hasRect, u16 serial, f32 x/y/w/h; little-endian)
// 7 = RequestSurfaceRebind (no payload)
// 8 = HostCursorShape (flags = Win32 IDC_* standard cursor id, 0 = hidden; no payload)
// 10 = HostDisplaySettings (UTF-8 JSON payload)
typedef struct OsmiumMobileEvent
{
    int32_t type;
    int32_t flags;
    int32_t payloadLen;
} OsmiumMobileEvent;

// ---------------------------------------------------------------------------
// Crypto (ECDH P-256 SPKI DER, HKDF-SHA256, AuthTag HMAC-SHA256)
// ---------------------------------------------------------------------------
OSMIUM_MOBILE_API int32_t OsmiumMobile_GenerateKeyPair(
    uint8_t* outPubSpkiDer,
    int32_t* ioPubLen,
    void** outKeyHandle);

OSMIUM_MOBILE_API int32_t OsmiumMobile_DeriveSessionMaterial(
    void* keyHandle,
    const uint8_t* peerPubSpkiDer,
    int32_t peerPubLen,
    const uint8_t* sessionToken16,
    const uint8_t* challengeNonce,
    int32_t nonceLen,
    const char* accessCodeUtf8,
    uint8_t* outAesKey32,
    uint8_t* outAuthTag32);

OSMIUM_MOBILE_API void OsmiumMobile_DestroyKeyPair(void* keyHandle);

OSMIUM_MOBILE_API int32_t OsmiumMobile_DeriveAudioKey(
    const uint8_t* aesKey32,
    uint8_t* outAudioKey32);

// ---------------------------------------------------------------------------
// Transport & Handshake
// ---------------------------------------------------------------------------
// A null STUN host and zero port create a relay-only transport without UDP sockets.
OSMIUM_MOBILE_API int32_t OsmiumMobile_CreateSessionTransport(
    const char* stunHost, uint16_t stunPort, int32_t interfaceOnly, int32_t enableIPv6Direct,
    void** outTransport, char* outCandidatesJson, int32_t jsonCap);

OSMIUM_MOBILE_API int32_t OsmiumMobile_CreateTransport(
    const char* stunHost,
    uint16_t stunPort,
    void** outTransport,
    char* outCandidatesJson,
    int32_t jsonCap);

OSMIUM_MOBILE_API int32_t OsmiumMobile_LanInterfaces(uint8_t* output, int32_t capacity);
#if defined(__ANDROID__) || defined(OSMIUM_OHOS_CLIENT) || defined(OSMIUM_IOS_CLIENT)
OSMIUM_MOBILE_API void OsmiumMobile_SetLanProxyBypass(int32_t enabled);
OSMIUM_MOBILE_API int32_t OsmiumMobile_NeedsLanRoute(uint32_t local);
OSMIUM_MOBILE_API int32_t OsmiumMobile_BindLanDatagram(int32_t fd, uint32_t local);
OSMIUM_MOBILE_API int32_t OsmiumMobile_OpenLanTcp(uint32_t local, uint32_t peer, uint16_t port,
                                                int32_t timeoutMs, const char* path);
#endif
OSMIUM_MOBILE_API int32_t OsmiumMobile_GenerateLanIdentity(uint8_t* output, int32_t capacity);
OSMIUM_MOBILE_API int32_t OsmiumMobile_CheckLanCertificate(const uint8_t* der, int32_t length);
OSMIUM_MOBILE_API void* OsmiumMobile_CreateLanTransport(uint32_t address, uint16_t* port);
OSMIUM_MOBILE_API int32_t OsmiumMobile_ConnectLanTransport(void* transport, uint32_t address, uint16_t port,
                                                          const uint8_t* key);

OSMIUM_MOBILE_API int32_t OsmiumMobile_CreateLocalTransport(
    void** outTransport,
    char* outCandidatesJson,
    int32_t jsonCap);

OSMIUM_MOBILE_API void OsmiumMobile_SetNatPunchConservative(
    int32_t enabled);

OSMIUM_MOBILE_API void OsmiumMobile_ConfigureTransportP2pUpgrade(
    void* transport,
    int32_t enabled,
    const char* stunHost,
    uint16_t stunPort,
    int32_t initialDelayMs,
    int32_t intervalMs);

OSMIUM_MOBILE_API int32_t OsmiumMobile_SetTransportRelayPreference(void* transport, int32_t preference);
OSMIUM_MOBILE_API int32_t OsmiumMobile_GetTransportRoute(
    void* transport);
OSMIUM_MOBILE_API int32_t OsmiumMobile_GetTransportLossSample(void* transport);

OSMIUM_MOBILE_API int32_t OsmiumMobile_ConnectPeerP2P(
    void* transport,
    const uint8_t* sessionToken16,
    const char* peerCandidatesJson,
    int32_t timeoutMs,
    int32_t* outRoute,
    char* outEndpoint,
    int32_t epCap);

OSMIUM_MOBILE_API int32_t OsmiumMobile_ReadPunchTiming(void* transport, char* output, int32_t capacity);
OSMIUM_MOBILE_API void OsmiumMobile_ConfigureMainlandP2p(void* transport, int32_t hint);
OSMIUM_MOBILE_API int32_t OsmiumMobile_GetMainlandP2pFailure(void* transport);
OSMIUM_MOBILE_API void OsmiumMobile_SetTransportPunchHint(
    void* transport,
    int32_t punchDelayMs,
    int32_t samePublicNetwork);

OSMIUM_MOBILE_API int32_t OsmiumMobile_EnableRelay(
    void* transport,
    const uint8_t* sessionToken16,
    const char* label);

OSMIUM_MOBILE_API int32_t OsmiumMobile_PushRelayBatch(
    void* transport,
    const uint8_t* batch,
    int32_t len);

OSMIUM_MOBILE_API int32_t OsmiumMobile_PollRelayOutgoing(
    void* transport,
    uint8_t* outBuf,
    int32_t bufCap,
    int32_t* outIsDroppable);

OSMIUM_MOBILE_API int32_t OsmiumMobile_SetTransportKey(
    void* transport,
    const uint8_t* aesKey32);

OSMIUM_MOBILE_API int32_t OsmiumMobile_SetTransportEncryption(
    void* transport,
    int32_t enabled);

OSMIUM_MOBILE_API int32_t OsmiumMobile_SetTransportKcpEnabled(
    void* transport,
    int32_t enabled);

OSMIUM_MOBILE_API void OsmiumMobile_SetTransportHostRole(
    void* transport);

OSMIUM_MOBILE_API void OsmiumMobile_CloseTransport(
    void* transport);

OSMIUM_MOBILE_API int32_t OsmiumMobile_TransportGetKcpWaitSnd(
    void* transport);

OSMIUM_MOBILE_API int32_t OsmiumMobile_TransportSendPacket(
    void* transport,
    uint8_t packetType,
    const uint8_t* payload,
    int32_t payloadLen);

OSMIUM_MOBILE_API int32_t OsmiumMobile_TransportReceivePacket(
    void* transport,
    uint8_t* outPacketType,
    uint8_t* outPayload,
    int32_t maxPayloadLen,
    int32_t timeoutMs,
    int32_t* outPayloadLen);

OSMIUM_MOBILE_API int32_t OsmiumMobile_AuthenticateClient(
    void* transport,
    const uint8_t* authTag32,
    const OsmiumMobileClientConfig* profile,
    int32_t timeoutMs,
    char* outErrorMsg,
    int32_t errorCap);

// Authenticate a desktop file transport without starting capture.
OSMIUM_MOBILE_API int32_t OsmiumMobile_WaitFileHostAuth(
    void* transport,
    const uint8_t* expectedTag32,
    int32_t timeoutMs);

OSMIUM_MOBILE_API void OsmiumMobile_DestroyTransport(void* transport);

// ---------------------------------------------------------------------------
// Streaming Session Lifecycle
// ---------------------------------------------------------------------------
OSMIUM_MOBILE_API int32_t OsmiumMobile_StartSession(
    void* transport,
    int64_t surfaceHandleId,
    const OsmiumMobileClientConfig* cfg,
    void** outSession);

OSMIUM_MOBILE_API void OsmiumMobile_StopSession(void* session);

OSMIUM_MOBILE_API int32_t OsmiumMobile_AttachAudioTransport(
    void* session,
    void* audioTransport);

OSMIUM_MOBILE_API void OsmiumMobile_UpdateSurface(
    void* session,
    int64_t surfaceHandleId);

OSMIUM_MOBILE_API int32_t OsmiumMobile_GetStats(
    void* session,
    OsmiumMobileStats* outStats);

OSMIUM_MOBILE_API int32_t OsmiumMobile_GetLanSilenceMs(void* session);
OSMIUM_MOBILE_API void OsmiumMobile_MarkInterrupted(void* session);
OSMIUM_MOBILE_API int32_t OsmiumMobile_PollRecovery(void* session, int32_t visible);

#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
OSMIUM_MOBILE_API void OsmiumMobile_EnableIpv4Standby(void* transport);
OSMIUM_MOBILE_API void OsmiumMobile_SetAutomaticRelayFallback(void* transport, int32_t enabled);
OSMIUM_MOBILE_API void OsmiumMobile_RequestIpv4StandbySwitch(void* transport, int32_t enabled);
OSMIUM_MOBILE_API int32_t OsmiumMobile_GetDirectStandbyStatus(void* transport);
OSMIUM_MOBILE_API int32_t OsmiumMobile_GetStalledVideoRoute(void* session);
OSMIUM_MOBILE_API void OsmiumMobile_RequestRecoveryKeyframe(void* session);
#endif

// Returns >0 if event written, 0 if queue empty, -1 if buffer too small (outEvent->payloadLen set)
OSMIUM_MOBILE_API int32_t OsmiumMobile_GetSessionDiagnostics(
    void* session,
    OsmiumMobileSessionDiagnostics* outDiagnostics);

OSMIUM_MOBILE_API int32_t OsmiumMobile_PollEvent(
    void* session,
    OsmiumMobileEvent* outEvent,
    uint8_t* outPayloadBuf,
    int32_t payloadCap);

// ---------------------------------------------------------------------------
// Hot-path Input & Control
// ---------------------------------------------------------------------------
OSMIUM_MOBILE_API void OsmiumMobile_SendMouseMove(
    void* session,
    int32_t isAbsolute,
    float xOrDx,
    float yOrDy);

OSMIUM_MOBILE_API void OsmiumMobile_SendMouseButton(
    void* session,
    uint8_t button,
    int32_t isDown);

OSMIUM_MOBILE_API void OsmiumMobile_SendMouseClick(
    void* session,
    uint8_t button,
    int32_t hasPosition,
    float x,
    float y);

OSMIUM_MOBILE_API void OsmiumMobile_SendMouseWheel(
    void* session,
    int16_t dx,
    int16_t dy);

OSMIUM_MOBILE_API void OsmiumMobile_SendKey(
    void* session,
    uint16_t vk,
    uint16_t scan,
    int32_t isDown,
    int32_t isExtended);

// Sends a release for every mouse button (and, with includeKeys, every key) still held down.
OSMIUM_MOBILE_API void OsmiumMobile_ReleaseHeldInput(
    void* session,
    int32_t includeKeys);

OSMIUM_MOBILE_API void OsmiumMobile_SendUnicodeText(
    void* session,
    const char* utf8Text,
    int32_t len);

OSMIUM_MOBILE_API void OsmiumMobile_SendGamepad(
    void* session,
    const OsmiumMobileGamepadState* state);

// `contacts` holds `count` (0..10) records laid out as protocol
// InputTouchContact: u8 id, u8 phase (1 down, 2 move, 3 up, 4 cancel),
// u16 reserved, f32 x, f32 y normalized to the streamed display.
OSMIUM_MOBILE_API void OsmiumMobile_SendTouch(
    void* session,
    uint16_t seq,
    const uint8_t* contacts,
    int32_t count);

OSMIUM_MOBILE_API void OsmiumMobile_SwitchDisplay(
    void* session,
    int32_t displayIndex);

OSMIUM_MOBILE_API uint32_t OsmiumMobile_PresentedFrameId(void* session);

OSMIUM_MOBILE_API int32_t OsmiumMobile_SetHostDisplayScale(
    void* session,
    uint32_t displayToken,
    int32_t displayIndex,
    int32_t scale);

OSMIUM_MOBILE_API int32_t OsmiumMobile_SetHostDisplaySetting(
    void* session,
    uint32_t displayToken,
    int32_t displayIndex,
    int32_t setting,
    int32_t value);

OSMIUM_MOBILE_API int32_t OsmiumMobile_SetSuperScreen(
    void* session, uint32_t requestId, int32_t width, int32_t height, int32_t refreshRate);

OSMIUM_MOBILE_API int32_t OsmiumMobile_SetSessionVirtualDisplay(
    void* session,
    uint32_t requestId,
    int32_t width,
    int32_t height,
    int32_t refreshRate);

OSMIUM_MOBILE_API void OsmiumMobile_UpdateVideoParams(
    void* session,
    int32_t w,
    int32_t h,
    int32_t fps,
    int32_t bitrateKbps,
    int32_t hdr,
    int32_t yuv444);

OSMIUM_MOBILE_API void OsmiumMobile_SetInputBackend(void* session, int32_t useDriver);
OSMIUM_MOBILE_API void OsmiumMobile_SelectInputBackend(void* session, int32_t backend);

OSMIUM_MOBILE_API void OsmiumMobile_SetMouseMode(
    void* session,
    int32_t mouseMode,
    int32_t hideHostCursor);

OSMIUM_MOBILE_API void OsmiumMobile_SetAudioMute(
    void* session,
    int32_t muted);

// Local playback gain of the received audio, 0.0 = silent, 1.0 = unity. This
// only scales what the controller hears; it is not sent to the host.
OSMIUM_MOBILE_API void OsmiumMobile_SetAudioVolume(
    void* session,
    float volume);

OSMIUM_MOBILE_API void OsmiumMobile_SetVirtualAudio(
    void* session,
    int32_t virtualSpeaker,
    int32_t virtualMic);

OSMIUM_MOBILE_API int32_t OsmiumMobile_SetMicCaptureEnabled(
    void* session,
    int32_t enabled);

// Asks the host to report which control has keyboard focus (event 6).
OSMIUM_MOBILE_API void OsmiumMobile_SetTextFocusTracking(
    void* session,
    int32_t enabled);

OSMIUM_MOBILE_API void OsmiumMobile_SendSystemAction(
    void* session,
    int32_t action);

OSMIUM_MOBILE_API void OsmiumMobile_RequestIdr(void* session);
OSMIUM_MOBILE_API int32_t OsmiumMobile_SendLockPin(void* session, uint64_t readyAtMs, const uint8_t* digits, int32_t length);

OSMIUM_MOBILE_API int32_t OsmiumMobile_SendAuxData(
    void* session,
    const uint8_t* data,
    int32_t len);

#ifdef __cplusplus
}
#endif
