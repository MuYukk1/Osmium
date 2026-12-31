#pragma once

#include <stdint.h>

#ifdef OSMIUM_NATIVE_EXPORTS
#define OSMIUM_API extern "C" __declspec(dllexport)
#else
#define OSMIUM_API extern "C" __declspec(dllimport)
#endif

#pragma pack(push, 8)

typedef struct OsmiumCapabilities
{
    int32_t hasHardwareDecoder;
    int32_t hasHardwareEncoder;
    int32_t decoderSupportsH264;
    int32_t decoderSupportsHevc;
    int32_t decoderSupportsAv1;
    int32_t encoderSupportsH264;
    int32_t encoderSupportsHevc;
    int32_t encoderSupportsAv1;
    int32_t supportsHdr;
    int32_t maxWidth;
    int32_t maxHeight;
    char preferredDecoderName[64];
    char preferredEncoderName[64];
} OsmiumCapabilities;

typedef struct OsmiumDisplayInfo
{
    int32_t index;
    int32_t width;
    int32_t height;
    int32_t refreshRate;
    int32_t left;
    int32_t top;
    int32_t isPrimary;
    char name[128];
    char deviceName[128];
} OsmiumDisplayInfo;

typedef struct OsmiumDesktopPairView
{
    float sourceX;
    float sourceY;
    float sourceWidth;
    float sourceHeight;
    float destinationX;
    float destinationY;
    float destinationWidth;
    float destinationHeight;
} OsmiumDesktopPairView;

typedef struct OsmiumVirtualDisplayInfo
{
    uint32_t slotId;
    int32_t displayIndex;
    int32_t width;
    int32_t height;
    int32_t refreshRate;
    int32_t left;
    int32_t top;
    char deviceName[128];
} OsmiumVirtualDisplayInfo;

typedef struct OsmiumVirtualDisplayPlacement
{
    int32_t left;
    int32_t top;
    int32_t width;
    int32_t height;
} OsmiumVirtualDisplayPlacement;

typedef struct OsmiumAudioDeviceInfo
{
    int32_t index;
    int32_t isDefault;
    char id[256];
    char name[256];
} OsmiumAudioDeviceInfo;

typedef struct OsmiumGpuInfo
{
    int32_t adapterIndex;
    uint32_t vendorId;
    uint32_t deviceId;
    uint32_t subSysId;
    uint32_t revision;
    uint32_t luidLow;
    int32_t luidHigh;
    uint32_t dedicatedVideoMemoryMb;
    int32_t supportsHardwareDecode;
    int32_t supportsHardwareEncode;
    int32_t isDefault;
    char id[96];
    char name[128];
} OsmiumGpuInfo;

typedef struct OsmiumGamepadInfo
{
    int32_t joystickIndex;
    int32_t instanceId;
    int32_t isGameController;
    int32_t buttonCount;
    int32_t axisCount;
    int32_t hatCount;
    char name[128];
    char guid[64];
} OsmiumGamepadInfo;

typedef struct OsmiumGamepadLiveState
{
    int32_t connected;
    int32_t buttonsMask;
    int16_t axes[8];
    uint8_t hats[4];
    int32_t lastPressedButton;
    int32_t lastMovedAxis;
    int32_t lastMovedAxisDirection;
} OsmiumGamepadLiveState;

typedef struct OsmiumClientStats
{
    uint32_t receivedFrames;
    uint32_t decodedFrames;
    uint32_t renderedFrames;
    uint32_t droppedFrames;
    double fps;
    double bitrateMbps;
    double decodeLatencyMs;
    uint32_t rttMs;
    int32_t videoWidth;
    int32_t videoHeight;
    int32_t nativeWidth;
    int32_t nativeHeight;
    int32_t transportRoute;
    int32_t localPort;
    double packetLossPercent;
    uint64_t receivedPackets;
    uint64_t lostPackets;
    int32_t activeDisplayIndex;
    int32_t mouseMode;
    int32_t virtualMouseEngaged;
    int32_t enableHdr;
    int32_t enableYuv444;
    char codecName[32];
    char decoderName[64];
    char peerEndpoint[64];
    char localEndpoint[64];
    int32_t linkSilentMs;
} OsmiumClientStats;

typedef struct OsmiumHostStats
{
    uint32_t encodedFrames;
    uint32_t droppedFrames;
    double fps;
    double bitrateMbps;
    double encodeLatencyMs;
    uint32_t rttMs;
    int32_t captureWidth;
    int32_t captureHeight;
    int32_t transportRoute;
    char codecName[32];
    char encoderName[64];
    char peerEndpoint[64];
} OsmiumHostStats;

typedef enum OsmiumHostAudioMode
{
    OSMIUM_HOST_AUDIO_DISABLED = 0,
    OSMIUM_HOST_AUDIO_MIXED = 1,
    OSMIUM_HOST_AUDIO_MUSIC = 2
} OsmiumHostAudioMode;

typedef struct OsmiumHostConfig
{
    int32_t displayIndex;
    int32_t maxWidth;
    int32_t maxHeight;
    int32_t maxFps;
    int32_t maxBitrateKbps;
    int32_t codecPreference;
    int32_t encoderPreference;
    int32_t captureAudio;
    int32_t allowInputControl;
    int32_t captureCursor;
    int32_t allowRemoteDriverMgmt;
    int32_t requireLocalDriverConfirm;
    const char* preferredEncoderGpuId;
    const char* targetDisplayDeviceName;
    int32_t isExtendedDisplay;
    int32_t relayMaxBitrateKbps;
    int32_t wakeDisplayOnConnect;
} OsmiumHostConfig;

typedef struct OsmiumClientConfig
{
    const char* windowTitle;
    int32_t targetWidth;
    int32_t targetHeight;
    int32_t fps;
    int32_t bitrateKbps;
    int32_t windowMode;
    int32_t codecPreference;
    int32_t decoderPreference;
    int32_t captureSysKeysMode;
    int32_t enableVsync;
    int32_t enableHdr;
    int32_t enableYuv444;
    int32_t showPerformanceOverlay;
    int32_t absoluteMouseMode;
    int32_t mouseMode;
    int32_t absoluteTouchMode;
    int32_t swapMouseButtons;
    int32_t reverseScrollDirection;
    int32_t multiController;
    int32_t swapFaceButtons;
    int32_t gamepadMouse;
    int32_t backgroundGamepad;
    int32_t muteOnFocusLoss;
    int32_t keepAwake;
    int32_t enableVirtualSpeaker;
    int32_t enableVirtualMic;
    const char* localMicDeviceId;
    const char* preferredDecoderGpuId;
} OsmiumClientConfig;

typedef void (*OsmiumLogCallback)(const char* message);
typedef void (*OsmiumClientStartedCallback)(int32_t width, int32_t height, const char* codecName,
                                            const char* decoderName);
typedef void (*OsmiumClientStatsCallback)(const OsmiumClientStats* stats);
typedef void (*OsmiumClientEndedCallback)(int32_t reasonCode, const char* reasonMessage);
typedef void (*OsmiumClientStatusJsonCallback)(const char* statusJson);
typedef void (*OsmiumClientCursorShapeCallback)(int32_t shapeId);
typedef void (*OsmiumClientCursorImageCallback)(int32_t shapeId, int32_t width, int32_t height, int32_t hotX,
                                               int32_t hotY, int32_t hasColor, const uint8_t* pixels, int32_t length);
typedef void (*OsmiumHostStatsCallback)(const OsmiumHostStats* stats);
typedef void (*OsmiumHostEndedCallback)(int32_t reasonCode, const char* reasonMessage);
typedef int32_t (*OsmiumHostDriverConfirmCallback)(int32_t actionType);
typedef void (*OsmiumAuxDataCallback)(const uint8_t* data, int32_t length);
typedef int32_t (*OsmiumRelaySendCallback)(const uint8_t* data, int32_t length, int32_t isDroppable);
typedef int32_t (*OsmiumHostVideoFrameCallback)(const uint8_t* data, int32_t length, int32_t codecId,
    int32_t isKeyFrame, int32_t width, int32_t height, int32_t colorFlags, uint64_t captureTimeUs);

typedef struct OsmiumClientCallbacks
{
    OsmiumClientStartedCallback onStarted;
    OsmiumClientStatsCallback onStatsUpdated;
    OsmiumClientEndedCallback onEnded;
    OsmiumLogCallback onLog;
    OsmiumClientStatusJsonCallback onStatusJson;
    OsmiumAuxDataCallback onAuxData;
} OsmiumClientCallbacks;

typedef struct OsmiumHostCallbacks
{
    OsmiumHostStatsCallback onStatsUpdated;
    OsmiumHostEndedCallback onEnded;
    OsmiumLogCallback onLog;
    OsmiumHostDriverConfirmCallback onConfirmDriverAction;
    OsmiumAuxDataCallback onAuxData;
    OsmiumHostVideoFrameCallback onVideoFrame;
} OsmiumHostCallbacks;

typedef struct OsmiumAdvancedTuning
{
    int32_t kcpIntervalMs;
    int32_t kcpMinRtoMs;
    int32_t kcpWndSize;
    int32_t swapChainBufferCount;
    int32_t presentSyncMode;
    int32_t swDecodeThreads;
    int32_t hostGpuZeroCopyEncode;
    int32_t hostFecMode;
    int32_t hostCaptureMode;
} OsmiumAdvancedTuning;

#pragma pack(pop)

OSMIUM_API int32_t Osmium_Init(const char* gameControllerDbPath, OsmiumLogCallback logCallback);
OSMIUM_API void Osmium_Shutdown(void);

OSMIUM_API int32_t Osmium_ProbeCapabilities(OsmiumCapabilities* outCaps);
OSMIUM_API int32_t Osmium_EnumDisplays(OsmiumDisplayInfo* outDisplays, int32_t maxCount);
OSMIUM_API int32_t Osmium_EnumMicDevices(OsmiumAudioDeviceInfo* outDevices, int32_t maxCount);
OSMIUM_API int32_t Osmium_EnumGpus(OsmiumGpuInfo* outGpus, int32_t maxCount);
OSMIUM_API void* Osmium_AcquireVideoWarmup(const char* preferredGpuId);
OSMIUM_API int32_t Osmium_GetDriverStatus(int32_t* outHasUsbIp, int32_t* outIsElevated, int32_t* outIsSystem);
OSMIUM_API int32_t Osmium_InstallUsbIpDriver(void);
OSMIUM_API int32_t Osmium_UninstallUsbIpDriver(void);
OSMIUM_API int32_t Osmium_InstallVirtualDrivers(void);
OSMIUM_API int32_t Osmium_UninstallVirtualDrivers(void);
OSMIUM_API int32_t Osmium_GetVirtualDisplayDriverStatus(int32_t* outInstalled, int32_t* outReady, int32_t* outActiveCount);
OSMIUM_API int32_t Osmium_InstallVirtualDisplayDriver(void);
OSMIUM_API int32_t Osmium_UninstallVirtualDisplayDriver(void);
OSMIUM_API int32_t Osmium_PlugVirtualDisplay(
    int32_t width,
    int32_t height,
    int32_t refreshHz,
    int32_t physicalWidthMm,
    int32_t physicalHeightMm,
    OsmiumVirtualDisplayInfo* outInfo);
OSMIUM_API int32_t Osmium_UnplugVirtualDisplay(uint32_t slotId);
OSMIUM_API void Osmium_UnplugAllVirtualDisplays(void);
OSMIUM_API int32_t Osmium_GetVirtualDisplayPlacement(uint32_t slotId, OsmiumVirtualDisplayPlacement* placement);
OSMIUM_API int32_t Osmium_RestoreVirtualDisplayPlacement(uint32_t slotId, const OsmiumVirtualDisplayPlacement* placement);
OSMIUM_API int32_t Osmium_BeginHostDisplayBehavior(
    int32_t behavior, int32_t width, int32_t height, int32_t refreshHz, OsmiumVirtualDisplayInfo* outInfo);
OSMIUM_API int32_t Osmium_EndHostDisplayBehavior(uint32_t slotId);
OSMIUM_API int32_t Osmium_RunDisplayRecovery(uintptr_t pipe, uintptr_t ready, uintptr_t owner);
OSMIUM_API int32_t Osmium_RunSystemService(void);
OSMIUM_API int32_t Osmium_RunOneShotSasService(void);
OSMIUM_API int32_t Osmium_RunInputAgent(void);
OSMIUM_API int32_t Osmium_InstallSystemService(void);
OSMIUM_API int32_t Osmium_UninstallSystemService(void);
OSMIUM_API int32_t Osmium_IsSystemServiceRunning(void);

OSMIUM_API int32_t Osmium_GetConnectedGamepads(OsmiumGamepadInfo* outGamepads, int32_t maxCount);
OSMIUM_API int32_t Osmium_PollGamepadState(int32_t joystickIndex, OsmiumGamepadLiveState* outState);
OSMIUM_API int32_t Osmium_GetGamepadMappingForId(int32_t instanceId, char* output, int32_t capacity);
OSMIUM_API int32_t Osmium_PollGamepadForId(int32_t instanceId, OsmiumGamepadLiveState* raw, OsmiumGamepadLiveState* mapped);
OSMIUM_API int32_t Osmium_AddGamepadMapping(const char* mappingString);


OSMIUM_API int32_t Osmium_CreateSessionTransport(
    const char* stunHost, uint16_t stunPort, int32_t interfaceOnly, int32_t enableIPv6Direct,
    void** outTransport, char* outLocalCandidatesJson, int32_t jsonBufLen);

OSMIUM_API int32_t Osmium_CreateSessionTransportWithPolicy(
    const char* stunHost, uint16_t stunPort, int32_t interfaceOnly, int32_t enableIPv6Direct,
    int32_t bypassLocalProxy, void** outTransport, char* outLocalCandidatesJson, int32_t jsonBufLen);

OSMIUM_API int32_t Osmium_CreateTransport(
    const char* stunHost,
    uint16_t stunPort,
    void** outTransport,
    char* outLocalCandidatesJson,
    int32_t jsonBufLen);


OSMIUM_API int32_t Osmium_CreateLocalTransport(
    void** outTransport, char* outLocalCandidatesJson, int32_t jsonBufLen);

OSMIUM_API int32_t Osmium_CreateLanTransport(uint32_t localAddress, void** outTransport, uint16_t* outPort);

OSMIUM_API int32_t Osmium_ConnectLanTransport(
    void* transport, uint32_t peerAddress, uint16_t peerPort, int32_t localRole, const uint8_t* key32,
    int32_t isVirtualLan = 0);

OSMIUM_API int32_t Osmium_ResolveRelayProbeIpv4Route(
    uint32_t destination, uint32_t* outInterfaceIndex, uint32_t* outSource);

OSMIUM_API void Osmium_SetNatPunchConservative(int32_t enabled);
OSMIUM_API void Osmium_SetAdvancedTuning(const OsmiumAdvancedTuning* tuning);
OSMIUM_API void Osmium_SetNetworkPreferences(
    int32_t packetSizeOverride, int32_t adapterPolicy, const char* preferredAdapterId);
OSMIUM_API void Osmium_SetDataDirectory(const char* dataDirectoryUtf8);


// enabled: 0 = off, 1 = all paths, 2 = direct standby only.
OSMIUM_API void Osmium_ConfigureTransportP2pUpgrade(
    void* transport, int32_t enabled, const char* stunHost, uint16_t stunPort,
    int32_t initialDelayMs, int32_t intervalMs);


OSMIUM_API int32_t Osmium_GetTransportRoute(void* transport);
OSMIUM_API int32_t Osmium_GetTransportLossSample(void* transport);
OSMIUM_API void Osmium_EnableVideoRecovery(void* transport);
OSMIUM_API void Osmium_SetAutomaticRelayFallback(void* transport, int32_t enabled);
OSMIUM_API int32_t Osmium_SetTransportRelayPreference(void* transport, int32_t enabled);
OSMIUM_API int32_t Osmium_GetDirectRecoveryState(void* transport);


OSMIUM_API void Osmium_ConfigureMainlandP2p(void* transport, int32_t hint);
OSMIUM_API void Osmium_SetTransportPunchHint(
    void* transport, int32_t punchDelayMs, int32_t samePublicNetwork);

// Stop initial direct negotiation. The owner must join ConnectPeerP2P before rebinding or destroying.
OSMIUM_API void Osmium_CancelDirectProbe(void* transport);
OSMIUM_API void Osmium_CloseTransport(void* transport);
OSMIUM_API void Osmium_DestroyTransport(void* transport);

OSMIUM_API int32_t Osmium_ConnectPeerP2P(
    void* transport,
    const uint8_t* sessionToken16,
    int32_t localRole,
    const char* peerCandidatesJson,
    int32_t punchTimeoutMs,
    int32_t* outTransportRoute,
    char* outActiveEndpoint,
    int32_t endpointBufLen);

OSMIUM_API int32_t Osmium_EnableTransportRelay(
    void* transport,
    const uint8_t* sessionToken16,
    int32_t localRole,
    OsmiumRelaySendCallback onSendRelay,
    const char* relayEndpointLabel);

OSMIUM_API int32_t Osmium_PushTransportRelayPacket(
    void* transport,
    const uint8_t* data,
    int32_t length);

OSMIUM_API int32_t Osmium_PushTransportRelayBatch(
    void* transport,
    const uint8_t* batchData,
    int32_t batchLength);

OSMIUM_API int32_t Osmium_SetTransportKey(void* transport, const uint8_t* aesKey32);
OSMIUM_API int32_t Osmium_SetTransportEncryption(void* transport, int32_t enableEncryption);
OSMIUM_API int32_t Osmium_SetTransportKcpEnabled(void* transport, int32_t enableKcp);
OSMIUM_API int32_t Osmium_TransportGetKcpWaitSnd(void* transport);
OSMIUM_API int32_t Osmium_TransportSendPacket(
    void* transport,
    uint8_t packetType,
    const uint8_t* payload,
    int32_t payloadLen);
OSMIUM_API int32_t Osmium_TransportReceivePacket(
    void* transport,
    uint8_t* outPacketType,
    uint8_t* outPayload,
    int32_t maxPayloadLen,
    int32_t timeoutMs,
    int32_t* outPayloadLen);

OSMIUM_API int32_t Osmium_AuthenticateClient(
    void* transport,
    const uint8_t* authTag32,
    const OsmiumClientConfig* requestedProfile,
    int32_t timeoutMs);

OSMIUM_API int32_t Osmium_WaitClientAuthHost(
    void* transport,
    const uint8_t* expectedTempTag32,
    const uint8_t* expectedFixedTag32,
    int32_t hasFixedCode,
    int32_t timeoutMs,
    OsmiumClientConfig* outNegotiatedProfile);

OSMIUM_API int32_t Osmium_StartHostSession(
    void* transport,
    const OsmiumHostConfig* config,
    const OsmiumClientConfig* negotiatedClientProfile,
    const OsmiumHostCallbacks* callbacks,
    void** outHostHandle);
OSMIUM_API int32_t Osmium_StartMirroredHostSession(
    void* transport, const OsmiumHostConfig* config, const OsmiumClientConfig* profile,
    const OsmiumHostCallbacks* callbacks, void** outHostHandle);

OSMIUM_API void Osmium_StopHostSession(void* hostHandle);
OSMIUM_API void Osmium_StopStalledHostSession(void* hostHandle);
OSMIUM_API int32_t Osmium_AttachHostAudioTransport(void* hostHandle, void* audioTransport);
OSMIUM_API void Osmium_HostSetFixedFrameRate(void* hostHandle, int32_t enabled);
OSMIUM_API void Osmium_HostAllowPrivacyScreen(void* hostHandle, const wchar_t* wallpaperPath);
OSMIUM_API void Osmium_HostSetVirtualKeyboardPermission(void* hostHandle, int32_t allowed);
typedef int32_t (*OsmiumHidMaestroCallback)(void* session, int32_t operation, int32_t first, int32_t second);
OSMIUM_API void Osmium_HostConfigureInputDrivers(void* hostHandle, OsmiumHidMaestroCallback callback);
OSMIUM_API void Osmium_LocalConsent(int32_t begin);
OSMIUM_API int32_t Osmium_HostSendAuxData(void* hostHandle, const uint8_t* data, int32_t length);

OSMIUM_API int32_t Osmium_StartClientEmbedded(
    void* transport,
    void* swapChainPanelIUnknown,
    int32_t initialWidth,
    int32_t initialHeight,
    float dpiScale,
    const OsmiumClientConfig* config,
    const OsmiumClientCallbacks* callbacks,
    void** outClientHandle);

// View-only is fixed before the first control packet or input worker can start.
OSMIUM_API int32_t Osmium_StartViewerEmbedded(
    void* transport, void* swapChainPanelIUnknown, int32_t initialWidth, int32_t initialHeight, float dpiScale,
    const OsmiumClientConfig* config, const OsmiumClientCallbacks* callbacks, void** outClientHandle);

OSMIUM_API void Osmium_StopClientEmbedded(void* clientHandle);
OSMIUM_API int32_t Osmium_AttachClientAudioTransport(void* clientHandle, void* audioTransport);
OSMIUM_API void Osmium_ClientResize(void* clientHandle, int32_t width, int32_t height, float dpiScale);

/// Picture placement inside the client surface (#9).
/// mode: 0 = fit (letterbox), 1 = stretch (fill), 2 = original (1:1 pixels).
OSMIUM_API void Osmium_ClientSetDisplayMode(void* clientHandle, int32_t mode);

/// Pan for the original-resolution mode; values are clamped to [-1, 1] and
/// describe how far the hidden overflow is scrolled (0 = centred).
OSMIUM_API void Osmium_ClientSetViewPan(void* clientHandle, float panX, float panY);
OSMIUM_API void Osmium_ClientSetViewRotation(void* clientHandle, int32_t quarterTurns);
OSMIUM_API uint32_t Osmium_ClientPresentedFrameId(void* clientHandle);
OSMIUM_API void Osmium_ClientSwitchDisplay(void* clientHandle, int32_t displayIndex);
OSMIUM_API void Osmium_ClientRequestDesktopPair(void* clientHandle, uint32_t requestId, int32_t enabled);
OSMIUM_API void Osmium_ClientSetDesktopPairViews(void* clientHandle, int32_t enabled,
                                               const OsmiumDesktopPairView* first, const OsmiumDesktopPairView* second);
OSMIUM_API int32_t Osmium_ClientIsDesktopPairDisplayed(void* clientHandle);
OSMIUM_API void Osmium_ClientSetSessionVirtualDisplay(
    void* clientHandle, uint32_t requestId, int32_t width, int32_t height, int32_t refreshRate);
OSMIUM_API int32_t Osmium_ClientSetSuperScreen(
    void* clientHandle, uint32_t requestId, int32_t width, int32_t height, int32_t refreshRate);
OSMIUM_API void Osmium_HostSetSessionVirtualDisplayPermission(void* hostHandle, int32_t allowed);
OSMIUM_API void Osmium_ClientSetHostDisplaySetting(void* clientHandle, uint32_t displayToken,
                                                  int32_t displayIndex, int32_t setting, int32_t value);
OSMIUM_API void Osmium_ClientUpdateVideoParams(
    void* clientHandle,
    int32_t targetWidth,
    int32_t targetHeight,
    int32_t fps,
    int32_t bitrateKbps,
    int32_t enableHdr,
    int32_t enableYuv444);
OSMIUM_API void Osmium_ClientSetMouseMode(void* clientHandle, int32_t mouseMode, int32_t hideHostCursor);
OSMIUM_API void Osmium_ClientSetCursorShapeCallback(void* clientHandle, OsmiumClientCursorShapeCallback cb);
OSMIUM_API void Osmium_ClientSetCursorImageCallback(void* clientHandle, OsmiumClientCursorImageCallback cb);
OSMIUM_API void Osmium_ClientSetVirtualAudio(
    void* clientHandle,
    int32_t virtualSpeaker,
    int32_t virtualMic,
    const char* localMicDeviceId);
// 0 = off, 1 = waiting for host or capture, 2 = capturing.
OSMIUM_API int32_t Osmium_ClientGetMicState(void* clientHandle);
OSMIUM_API void Osmium_ClientSendSystemAction(void* clientHandle, int32_t action);
OSMIUM_API int32_t Osmium_ClientSendLockPin(void* clientHandle, uint64_t readyAtMs, const uint8_t* digits, int32_t length);
OSMIUM_API void Osmium_ClientSendKey(void* clientHandle, uint16_t vkCode, uint16_t scanCode, int32_t isDown,
                                     int32_t isExtended);
OSMIUM_API void Osmium_ClientSendKeyboardKey(void* clientHandle, uint16_t scanCode, uint16_t vkCode, int32_t edge, int32_t mapping);
OSMIUM_API void Osmium_ClientResetKeyboard(void* clientHandle);
OSMIUM_API void Osmium_ClientPreferVirtualKeyboard(void* clientHandle, int32_t preferred);
OSMIUM_API void Osmium_ClientSetInputBackend(void* clientHandle, int32_t useDriver);
OSMIUM_API void Osmium_ClientSelectInputBackend(void* clientHandle, int32_t backend);
OSMIUM_API void Osmium_ClientSendUnicodeText(void* clientHandle, const uint8_t* text, int32_t length);
OSMIUM_API void Osmium_ClientSendMouseMove(void* clientHandle, int32_t isAbsolute, float xOrDeltaX, float yOrDeltaY);
OSMIUM_API void Osmium_ClientSetMouseMotionMode(void* clientHandle, int32_t isAbsolute);
OSMIUM_API void Osmium_ClientSendMouseButton(void* clientHandle, uint8_t button, int32_t isDown);

OSMIUM_API void Osmium_ClientReleaseHeldInput(void* clientHandle, int32_t includeKeys);
OSMIUM_API void Osmium_ClientSendMouseWheel(void* clientHandle, int16_t deltaX, int16_t deltaY);
// windowFocused: 1 foreground, 0 background, -1 modal (keep connected with neutral input).
OSMIUM_API void Osmium_ClientPollInput(void* clientHandle, int32_t windowFocused);
OSMIUM_API void Osmium_ClientSetOverlayVisible(void* clientHandle, int32_t visible);
OSMIUM_API void Osmium_ClientSetVsync(void* clientHandle, int32_t enableVsync);
/// Local playback volume in [0, 1]. It never reaches the host: the host keeps
/// capturing and sending audio exactly as before.
OSMIUM_API void Osmium_ClientSetOutputVolume(void* clientHandle, float volume);

OSMIUM_API void Osmium_ClientSetMute(void* clientHandle, int32_t muted);
OSMIUM_API void Osmium_ClientMarkInterrupted(void* clientHandle);
OSMIUM_API int32_t Osmium_ClientPollRecovery(void* clientHandle, int32_t visible);
OSMIUM_API int32_t Osmium_ClientSendAuxData(void* clientHandle, const uint8_t* data, int32_t length);

OSMIUM_API int32_t Osmium_RunClientSession(
    void* transport,
    const OsmiumClientConfig* config,
    const OsmiumClientCallbacks* callbacks);

OSMIUM_API void Osmium_StopClientSession(void);
OSMIUM_API void Osmium_ToggleClientOverlay(void);
