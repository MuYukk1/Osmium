#pragma once

#include <stddef.h>
#include <stdint.h>

namespace osmium::proto
{
    constexpr uint8_t kMagic[4] = {'O', 'S', 'M', '1'};
    constexpr uint8_t kVersion = 2;

    enum class WireMsgType : uint8_t
    {
        StunReq = 0x01,
        StunResp = 0x02,
        Punch = 0x06,
        PunchAck = 0x07,
        EncryptedData = 0x10,
        PlainData = 0x11
    };

    enum class PeerRole : uint8_t
    {
        Client = 1,
        Host = 2
    };

    enum class AppPacketType : uint8_t
    {
        AuthRequest = 0x10,
        AuthResponse = 0x11,
        Ping = 0x12,
        Pong = 0x13,
        Disconnect = 0x14,

        VideoChunk = 0x20,
        VideoIdrRequest = 0x21,
        AudioFrame = 0x22,
        ClientMicAudioFrame = 0x23,
        AudioPing = 0x24,
        AudioPong = 0x25,
        AudioControl = 0x26,
        VideoKeyChunkNack = 0x27,
        VideoFecChunk = 0x28,

        InputKey = 0x30,
        InputMouseMove = 0x31,
        InputMouseButton = 0x32,
        InputMouseWheel = 0x33,
        InputUnicodeText = 0x34,
        InputGamepad = 0x35,
        ControlFeedback = 0x36,
        InputTouch = 0x37,

        ControlSwitchDisplay = 0x38,
        ControlVideoParams = 0x39,
        ControlMouseMode = 0x3A,
        ControlTextFocus = 0x3B,
        ControlVirtualAudio = 0x3C,
        ControlSystemAction = 0x3D,
        HostTextFocus = 0x3E,
        HostStatusJson = 0x3F,
        AuxData = 0x40,
        InputStateSync = 0x41,
        HostCursorShape = 0x42,
        HostGamepadRumble = 0x43,
        ControlDisplaySettings = 0x45,
        HostDisplaySettings = 0x46,
        InputKeyboardKey = 0x47,
        InputKeyboardState = 0x48,
        ControlKeyboard = 0x49,
        InputMouseClick = 0x4A,
        ControlSessionVirtualDisplay = 0x4B,
        HostCursorImage = 0x4C,
        ClientCursorImageState = 0x4D,
        ControlDesktopPair = 0x4E,
        InputLockPin = 0x4F,
        KcpSegment = 0x50,
        P2pUpgradeControl = 0x51,
        P2pPathProbe = 0x52,
        ControlSuperScreen = 0x53,
        ControlNativeMouseCursor = 0x54,
        // OsmiumX private extension range (0xE0+) to avoid colliding with upstream opcodes.
        MtuProbe = 0xE0,
        MtuProbeAck = 0xE1
    };

    enum class VideoCodecId : uint8_t
    {
        H264 = 1,
        HEVC = 2,
        AV1 = 3
    };

    constexpr uint8_t kVideoFlagHdr = 0x01;
    constexpr uint8_t kVideoFlagYuv444 = 0x02;
    constexpr uint8_t kVideoFlagDesktopPair = 0x04;
    constexpr uint8_t kAppFlagHasActionSeq = 0x01;
    constexpr uint8_t kKeyboardFlagHasNumLock = 0x02;
    constexpr uint8_t kKeyboardFlagNumLockOn = 0x04;
    // HostStatusJson echoes the completed ControlVirtualAudio sequence in reserved.
    constexpr uint8_t kHostStatusFlagMicActive = 0x02;
    constexpr uint8_t kVideoIdrFlagDecoderFailure = 0x02;
    constexpr uint8_t kVideoIdrFlagHdrPlaybackFailure = 0x04;
    constexpr uint8_t kMouseMotionFlagModeChange = 0x01;
    // Absolute moves only. hdr.reserved is a wrapping position sequence,
    // independent of the action sequence used for reliable input.
    constexpr uint8_t kMouseMotionFlagPositionSeq = 0x02;
    constexpr uint8_t kMouseButtonCount = 8;
    constexpr size_t kKeyboardKeyCount = 1024;
    constexpr size_t kKeyboardStateBytes = kKeyboardKeyCount / 8;
    constexpr size_t kMaxKeyboardTextBytes = 4096;

    enum class KeyboardEdge : uint8_t { Down = 1, Up = 2, Repeat = 3 };
    enum class KeyboardMapping : uint8_t { Physical = 0, Layout = 1 };
    enum class InputBackend : uint8_t { UserMode = 0, VirtualKeyboard = 1, VirtualHid = 2, HidMaestro = 3 };

    constexpr bool IsVirtualKeyboardMouse(InputBackend backend)
    {
        return backend == InputBackend::VirtualHid || backend == InputBackend::HidMaestro;
    }

    constexpr bool IsSelectableInputBackend(int32_t backend)
    {
        return backend == static_cast<int32_t>(InputBackend::UserMode) ||
            backend == static_cast<int32_t>(InputBackend::VirtualHid) ||
            backend == static_cast<int32_t>(InputBackend::HidMaestro);
    }


    constexpr uint8_t kPingFlagHasTelemetry = 0x80;
    constexpr uint32_t kPingMaxLossSteps = 0x3F;
    constexpr uint32_t kPingLossStepPermille = 2;
    constexpr uint32_t kPingMaxLossPermille = kPingMaxLossSteps * kPingLossStepPermille;


    constexpr uint8_t kPeerCapVideoFec = 0x80;
    constexpr uint8_t kPeerCapInputStateSync = 0x40;
    constexpr uint8_t kPeerCapP2pUpgrade = 0x20;
    constexpr uint8_t kPeerCapGamepadRumble = 0x10;
    constexpr uint8_t kPeerCapAdaptiveRoute = 0x08;
    constexpr uint8_t kPeerCapDirectRecovery = 0x04;
    constexpr uint8_t kPeerCapSystemDisplaySettings = 0x02;
    constexpr uint8_t kPeerCapPersistentRoutes = 0x01;
    constexpr uint8_t kLocalPeerCaps = kPeerCapVideoFec | kPeerCapInputStateSync | kPeerCapP2pUpgrade |
        kPeerCapAdaptiveRoute | kPeerCapPersistentRoutes;
    constexpr uint8_t kP2pUpgradeFlagIpv4Standby = 0x01;
    constexpr uint8_t kP2pUpgradeFlagStayOnRelay = 0x02;
    // Set on offers after the user asks to leave the relay; clears an earlier decline.
    constexpr uint8_t kP2pUpgradeFlagResumeDirect = 0x04;

    enum class P2pUpgradeOp : uint8_t
    {
        Offer = 1,
        Answer = 2,
        Decline = 3,
        RelayKeepalive = 4,
        ReturnToRelay = 5,
        ProbeReady = 6,
        DirectCommitted = 7
    };

    constexpr uint8_t kAudioFlagStreamStart = 0x01;
    constexpr uint8_t kAudioFlagSilenceEnd = 0x02;
    constexpr uint8_t kAudioFlagHasPrevRedundant = 0x04;
    constexpr uint8_t kAudioFlagHasEarlierRedundant = 0x08;

    constexpr uint8_t kAudioCodecFlagOpusAudioMode = 0x01;

    constexpr uint8_t kAudioPingFlagHasTelemetry = 0x01;
    constexpr uint8_t kMtuFlagBlackholeHint = 0x01;

    enum class MouseModeId : int32_t
    {
        HostMouse = 0,
        VirtualMouse = 1,
        SmartMode = 2
    };

    enum class SystemActionId : int32_t
    {
        SendCtrlAltDel = 1,
        OpenTaskManager = 2,
        InstallVirtualDrivers = 4,
        UninstallVirtualDrivers = 5,
        EnablePrivacyScreen = 6,
        DisablePrivacyScreen = 7,
        PrepareLockPin = 8
    };

#pragma pack(push, 1)

    struct EncryptedFrameHeader
    {
        uint8_t magic[4];
        uint8_t version;
        uint8_t msgType;
        uint16_t flags;
        uint32_t sequence;
        uint8_t nonce[12];
        uint8_t tag[16];
    };

    struct AppPacketHeader
    {
        uint8_t type;
        uint8_t flags;
        uint16_t reserved;
    };

    struct VideoDecoderFailurePayload
    {
        AppPacketHeader hdr;
        uint32_t frameId;
        uint16_t width;
        uint16_t height;
    };

    struct AuthRequestPayload
    {
        AppPacketHeader hdr;
        uint8_t authTag[32];
        int32_t desiredWidth;
        int32_t desiredHeight;
        int32_t desiredFps;
        int32_t desiredBitrateKbps;
        int32_t codecPreference;
        int32_t enableHdr;
    };

    struct AuthResponsePayload
    {
        AppPacketHeader hdr;
        int32_t accepted;
        int32_t errorCode;
        char message[96];
    };

    struct PingPongPayload
    {
        AppPacketHeader hdr;
        uint64_t timestampUs;
        uint64_t hostTimeUs;
    };

    struct VideoChunkHeader
    {
        AppPacketHeader hdr;
        uint32_t frameId;
        uint16_t chunkIndex;
        uint16_t totalChunks;
        uint8_t codecId;
        uint8_t isKeyFrame;
        uint16_t width;
        uint16_t height;
        uint8_t colorFlags;
        uint8_t reserved3;
        uint64_t captureTimeUs;
    };

    constexpr uint16_t kMaxNackChunksPerPacket = 64;

    struct VideoKeyChunkNackPayload
    {
        AppPacketHeader hdr;
        uint32_t frameId;
        uint16_t totalChunks;
        uint16_t missingCount;
        uint16_t missingIndices[kMaxNackChunksPerPacket];
    };

    constexpr size_t kVideoKeyChunkNackHeaderSize = sizeof(AppPacketHeader) + 8;


    struct VideoFecHeader
    {
        AppPacketHeader hdr;
        uint32_t frameId;
        uint16_t totalChunks;
        uint16_t blockStart;
        uint8_t blockDataCount;
        uint8_t blockParityCount;
        uint8_t parityIndex;
        uint8_t codecId;
        uint8_t isKeyFrame;
        uint8_t colorFlags;
        uint16_t width;
        uint16_t height;
        uint16_t shardBytes;
        uint32_t frameBytes;
        uint64_t captureTimeUs;
    };

    struct AudioFrameHeader
    {
        AppPacketHeader hdr;
        uint32_t sequence;
        uint64_t captureTimeUs;
        uint16_t sampleRate;
        uint8_t channels;
        uint8_t codecFlags;
        uint16_t sampleCount;
        uint16_t payloadBytes;
        uint16_t redundantBytes;
        uint16_t earlierBytes;
    };

    struct AudioPingPongPayload
    {
        AppPacketHeader hdr;
        uint64_t clientTimeUs;
        uint64_t hostTimeUs;
        uint16_t audioLossPermille;
        uint16_t playoutBufferMs;
    };

    struct AudioControlPayload
    {
        AppPacketHeader hdr;
        uint8_t muted;
        uint8_t qualityPreset;
        uint16_t targetBitrateKbps;
    };

    struct InputKeyPayload
    {
        AppPacketHeader hdr;
        uint16_t vkCode;
        uint16_t scanCode;
        uint8_t isDown;
        uint8_t isExtended;
        uint16_t reserved2;
    };

    struct InputKeyboardKeyPayload
    {
        AppPacketHeader hdr;
        uint32_t generation;
        uint32_t ordinal;
        uint16_t scanCode;
        uint16_t virtualKey;
        KeyboardEdge edge;
        KeyboardMapping mapping;
    };

    struct InputKeyboardStatePayload
    {
        AppPacketHeader hdr;
        uint32_t generation;
        uint32_t ordinal;
        uint8_t held[kKeyboardStateBytes];
    };

    struct ControlKeyboardPayload
    {
        AppPacketHeader hdr;
        uint32_t request;
        InputBackend backend;
    };

    struct InputMouseMovePayload
    {
        AppPacketHeader hdr;
        uint8_t isAbsolute;
        uint8_t motionFlags;
        uint16_t motionEpoch;
        float xOrDeltaX;
        float yOrDeltaY;
    };

    struct InputMouseButtonPayload
    {
        AppPacketHeader hdr;
        uint8_t button;
        uint8_t isDown;
        uint16_t pressId;
    };

    struct InputMouseClickPayload
    {
        AppPacketHeader hdr;
        uint8_t button;
        uint8_t hasPosition;
        uint16_t reserved;
        float x;
        float y;
    };

    struct InputMouseWheelPayload
    {
        AppPacketHeader hdr;
        int16_t deltaX;
        int16_t deltaY;
    };


    struct InputStateSyncPayload
    {
        AppPacketHeader hdr;
        uint16_t lastActionSeq;
        uint8_t mouseButtons;
        uint8_t reserved2;
        uint8_t heldKeys[32];
    };


    struct P2pUpgradeHeader
    {
        AppPacketHeader hdr;
        uint8_t op;
        uint8_t flags;
        uint16_t roundId;
        uint8_t probeToken[16];
        uint16_t jsonLen;
    };

    struct P2pPathProbePayload
    {
        AppPacketHeader hdr;
        uint16_t sample;
        uint8_t ready;
        uint8_t padding[1093];
    };

    struct P2pStandbyPayload
    {
        AppPacketHeader hdr;
        uint8_t ready;
    };

    struct MtuProbeHeader
    {
        AppPacketHeader hdr;
        uint32_t probeId;
        uint16_t payloadSize;
        uint16_t reserved2;
    };

    struct MtuProbeAckPayload
    {
        AppPacketHeader hdr;
        uint32_t probeId;
        uint16_t payloadSize;
        uint16_t reserved2;
    };

    struct InputGamepadPayload
    {
        AppPacketHeader hdr;
        uint8_t controllerIndex;
        uint8_t connected;
        uint16_t buttonsMask;
        uint8_t leftTrigger;
        uint8_t rightTrigger;
        int16_t leftThumbX;
        int16_t leftThumbY;
        int16_t rightThumbX;
        int16_t rightThumbY;
    };

    enum class TouchPhase : uint8_t
    {
        Down = 1,
        Move = 2,
        Up = 3,
        Cancel = 4,
        Tap = 5
    };

    constexpr uint8_t kMaxTouchContacts = 10;

    struct InputTouchContact
    {
        uint8_t id;
        uint8_t phase;
        uint16_t reserved;
        float x;
        float y;
    };

    struct InputTouchPayload
    {
        AppPacketHeader hdr;
        uint8_t count;
        uint8_t reserved2;
        uint16_t seq;
        InputTouchContact contacts[kMaxTouchContacts];
    };

    constexpr size_t kInputTouchHeaderSize = sizeof(AppPacketHeader) + 4;

    struct ControlSwitchDisplayPayload
    {
        AppPacketHeader hdr;
        int32_t displayIndex;
    };

    struct ControlDesktopPairPayload
    {
        AppPacketHeader hdr;
        uint32_t requestId;
        uint8_t enabled;
    };

    struct ControlDisplaySettingsPayload
    {
        AppPacketHeader hdr;
        uint32_t displayToken;
        int32_t displayIndex;
        int32_t setting;
        int32_t value;
    };

    struct ControlSessionVirtualDisplayPayload
    {
        AppPacketHeader hdr;
        uint32_t requestId;
        int32_t width;
        int32_t height;
        int32_t refreshRate;
    };

    struct ControlVideoParamsPayload
    {
        AppPacketHeader hdr;
        int32_t targetWidth;
        int32_t targetHeight;
        int32_t fps;
        int32_t bitrateKbps;
        int32_t enableHdr;
        int32_t enableYuv444;
    };

    constexpr int32_t kHideHostCursorOff = 0;
    constexpr int32_t kHideHostCursorNormal = 1;
    constexpr int32_t kHideHostCursorAlways = 2;

    struct ControlMouseModePayload
    {
        AppPacketHeader hdr;
        int32_t mouseMode;
        int32_t hideHostCursor;
        int32_t reserved2;
    };

    struct ControlVirtualAudioPayload
    {
        AppPacketHeader hdr;
        int32_t virtualSpeakerEnabled;
        int32_t virtualMicEnabled;
    };

    struct ControlSystemActionPayload
    {
        AppPacketHeader hdr;
        int32_t action;
    };

    constexpr uint64_t kLockPinLifetimeMs = 5000;
    constexpr int kMaxLockPinDigits = 127;

    inline bool ValidLockPin(const uint8_t* digits, int length)
    {
        if (!digits || length < 4 || length > kMaxLockPinDigits) return false;
        for (int i = 0; i < length; ++i)
            if (digits[i] < '0' || digits[i] > '9') return false;
        return true;
    }

    struct InputLockPinPayload
    {
        AppPacketHeader hdr;
        uint64_t readyAtMs;
        uint8_t length;
        uint8_t digits[kMaxLockPinDigits];
    };

    struct ControlTextFocusPayload
    {
        AppPacketHeader hdr;
        int32_t enabled;
    };

    struct HostTextFocusPayload
    {
        AppPacketHeader hdr;
        uint8_t active;
        uint8_t hasRect;
        uint16_t serial;
        float x;
        float y;
        float w;
        float h;
    };

    constexpr uint16_t kCursorShapeHidden = 0;
    constexpr uint16_t kCursorShapeArrow = 32512;
    constexpr uint16_t kCursorShapePin = 32671;
    constexpr uint16_t kCursorShapePerson = 32672;

    struct ControlNativeMouseCursorPayload
    {
        AppPacketHeader hdr;
        int32_t enabled;
    };

    struct HostCursorShapePayload
    {
        AppPacketHeader hdr;
        uint16_t shapeId;
        uint16_t reserved2;
    };

    constexpr uint16_t kMaxCursorImageSide = 512;
    constexpr size_t kCursorImageChunkBytes = 1024;
    constexpr uint8_t kCursorImageHasColor = 0x01;
    constexpr uint8_t kCursorImageCompressed = 0x02;
    // Set on both the state request and its image chunks. Unflagged peers only
    // support bitmap cursors in controller mode, even after a mode switch.
    constexpr uint8_t kCursorImageSmartMode = 0x04;

    struct HostCursorImageHeader
    {
        AppPacketHeader hdr;
        uint64_t revision;
        uint32_t encodedBytes;
        uint16_t shapeId;
        uint16_t width;
        uint16_t height;
        uint16_t hotX;
        uint16_t hotY;
        uint16_t chunkIndex;
    };

    struct ClientCursorImageStatePayload
    {
        AppPacketHeader hdr;
        uint64_t receivedRevision;
    };

    struct HostGamepadRumblePayload
    {
        AppPacketHeader hdr;
        uint32_t sequence;
        uint8_t controllerIndex;
        uint8_t leftMotor;
        uint8_t rightMotor;
    };

#pragma pack(pop)

    constexpr int kMaxAudioOpusBytes = 1080;
    static_assert(kMaxAudioOpusBytes + sizeof(AudioFrameHeader) + sizeof(EncryptedFrameHeader) + 48 <= 1200);
    static_assert(kCursorImageChunkBytes + sizeof(HostCursorImageHeader) + sizeof(EncryptedFrameHeader) + 48 <= 1200);

    inline uint16_t EarlierAudioRepairBytes(const AudioFrameHeader& frame, size_t packetBytes)
    {
        if ((frame.hdr.flags & kAudioFlagHasEarlierRedundant) == 0 || frame.redundantBytes == 0)
            return 0;
        const auto end = sizeof(AudioFrameHeader) + frame.payloadBytes + frame.redundantBytes;
        return end <= packetBytes && frame.earlierBytes <= packetBytes - end ? frame.earlierBytes : 0;
    }

    constexpr size_t kMaxVideoChunkPayload = 1240;
    constexpr size_t kMaxLanVideoChunkPayload = 1380;
    constexpr size_t kMaxWanVideoChunkPayload = 1072;
    constexpr size_t kMaxWanCongestedVideoChunkPayload = 912;
    constexpr size_t kMaxRelayVideoChunkPayload = 16384;
    static_assert(kMaxWanVideoChunkPayload + sizeof(EncryptedFrameHeader) + sizeof(VideoChunkHeader) + 48 <= 1200,
                  "WAN video datagrams must fit the 1200-byte QUIC/cellular safe MTU");
    static_assert(kMaxWanVideoChunkPayload + sizeof(EncryptedFrameHeader) + sizeof(VideoFecHeader) + 48 <= 1200,
                  "WAN FEC parity datagrams must fit the 1200-byte QUIC/cellular safe MTU");
    static_assert(kMaxWanCongestedVideoChunkPayload < kMaxWanVideoChunkPayload,
                  "Congested WAN chunk size must step down below default WAN chunk size");
    static_assert(kMaxLanVideoChunkPayload + sizeof(EncryptedFrameHeader) + sizeof(VideoFecHeader) + 28 <= 1500,
                  "LAN FEC parity datagrams must fit a 1500-byte IPv4 MTU");
    constexpr size_t kMaxAuxDataPayload = 1240;

    constexpr uint32_t kKcpConvControl = 1;
    constexpr uint32_t kKcpConvAux = 2;
    constexpr uint32_t kKcpMtu = 1180;

    // Wallpaper and raw clipboard chunks already have CRCs, ACKs and retransmission.
    // Queuing their retries in KCP can delay the next clipboard start past its timeout.
    // Track the two outgoing transfers under the transport's KCP lock.
    class AuxChunkRoute
    {
    public:
        bool ShouldSendDirect(const uint8_t* packet, size_t size)
        {
            constexpr uint8_t kStart = 10, kChunk = 12;
            constexpr uint8_t kWallpaper = 4, kRawClipboard = 10;
            constexpr size_t kChunkHeader = 13, kChunkPayload = 1160;
            if (!packet || size < sizeof(AppPacketHeader) + 5 ||
                packet[0] != static_cast<uint8_t>(AppPacketType::AuxData)) return false;

            const auto* aux = packet + sizeof(AppPacketHeader);
            const size_t len = size - sizeof(AppPacketHeader);
            const uint32_t id = uint32_t(aux[1]) | (uint32_t(aux[2]) << 8) |
                (uint32_t(aux[3]) << 16) | (uint32_t(aux[4]) << 24);
            if (!id) return false;

            if (aux[0] == kStart && len >= 24)
            {
                Track(wallpaper_, id, aux[5] == kWallpaper);
                Track(clipboard_, id, aux[5] == kRawClipboard);
            }
            return aux[0] == kChunk && len > kChunkHeader && len <= kChunkHeader + kChunkPayload &&
                (id == wallpaper_ || id == clipboard_);
        }

    private:
        static void Track(uint32_t& current, uint32_t id, bool matches)
        {
            // Ignore late starts across sequence wrap and clear IDs reused by other types.
            if (current == id) current = 0;
            if (matches && (!current || id - current < 0x80000000u)) current = id;
        }

        uint32_t wallpaper_ = 0;
        uint32_t clipboard_ = 0;
    };

    inline uint32_t SelectKcpChannel(AppPacketType type, const void* payload, size_t len)
    {
        switch (type)
        {
        case AppPacketType::InputKey:
        case AppPacketType::InputKeyboardKey:
        case AppPacketType::InputKeyboardState:
        case AppPacketType::ControlKeyboard:
        case AppPacketType::InputMouseButton:
        case AppPacketType::InputMouseClick:
        case AppPacketType::InputMouseWheel:
        case AppPacketType::InputUnicodeText:
        case AppPacketType::ControlSwitchDisplay:
        case AppPacketType::ControlDesktopPair:
        case AppPacketType::ControlDisplaySettings:
        case AppPacketType::ControlSessionVirtualDisplay:
        case AppPacketType::ControlSuperScreen:
        case AppPacketType::HostDisplaySettings:
        case AppPacketType::ControlVideoParams:
        case AppPacketType::ControlMouseMode:
        case AppPacketType::ControlTextFocus:
        case AppPacketType::AudioControl:
        case AppPacketType::ControlVirtualAudio:
        case AppPacketType::ControlSystemAction:
        case AppPacketType::ControlNativeMouseCursor:
        case AppPacketType::HostTextFocus:
        case AppPacketType::HostStatusJson:
        case AppPacketType::HostCursorShape:
        case AppPacketType::VideoIdrRequest:
        case AppPacketType::VideoKeyChunkNack:
            return kKcpConvControl;

        case AppPacketType::InputMouseMove:
            return payload && len >= sizeof(InputMouseMovePayload) &&
                (reinterpret_cast<const InputMouseMovePayload*>(payload)->motionFlags & kMouseMotionFlagModeChange)
                ? kKcpConvControl : 0;

        case AppPacketType::InputTouch:
            if (payload && len >= kInputTouchHeaderSize)
            {
                const auto* tp = reinterpret_cast<const InputTouchPayload*>(payload);
                if (tp->count == 0)
                {
                    return kKcpConvControl;
                }
                const size_t maxContacts =
                    (len - kInputTouchHeaderSize) / sizeof(InputTouchContact);
                const size_t n = tp->count < maxContacts ? tp->count : maxContacts;
                for (size_t i = 0; i < n; ++i)
                {
                    if (tp->contacts[i].phase != static_cast<uint8_t>(TouchPhase::Move))
                    {
                        return kKcpConvControl;
                    }
                }
            }
            return 0;

        case AppPacketType::AuxData:
            return kKcpConvAux;

        default:
            return 0;
        }
    }

    inline bool IsDroppableStalePress(AppPacketType type, const void* payload, size_t len)
    {
        if (!payload) return false;
        if (type == AppPacketType::InputKey && len >= sizeof(InputKeyPayload))
        {
            return reinterpret_cast<const InputKeyPayload*>(payload)->isDown != 0;
        }
        if (type == AppPacketType::InputKeyboardKey && len >= sizeof(InputKeyboardKeyPayload))
        {
            return reinterpret_cast<const InputKeyboardKeyPayload*>(payload)->edge == KeyboardEdge::Repeat;
        }
        if (type == AppPacketType::InputMouseButton && len >= sizeof(InputMouseButtonPayload))
        {
            return reinterpret_cast<const InputMouseButtonPayload*>(payload)->isDown != 0;
        }
        if (type == AppPacketType::InputMouseWheel)
        {
            return true;
        }
        return false;
    }
}
