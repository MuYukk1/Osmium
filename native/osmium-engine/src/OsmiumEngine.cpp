#include "OsmiumNative.h"
#include "OsmiumCommon.h"
#include <roapi.h>
#include "AdvancedTuning.h"
#include "OsmiumProtocol.h"
#include "SessionHealth.h"
#include "VideoDecodeGate.h"
#include "VideoKeyframeRepair.h"
#include "WanVideoPolicy.h"
#include "PathMtuProbe.h"
#include "EncoderGuard.h"
#include "VideoStreamLimits.h"
#include "OsmiumFec.h"
#include "VideoFecPolicy.h"
#include "OsmiumTransport.h"
#include "DriverSetupHelper.h"
#include "GpuAdapterHelper.h"
#include "UsbIpVirtualDevices.h"
#include "VirtualDisplayManager.h"
#include "VirtualDisplayPolicy.h"
#include "DisplayRecovery.h"
#include "HostDisplayMirror.h"
#include "HostSystemAgent.h"
#include "HostInk.h"
#include "LocalConsent.h"
#include "HostCapture.h"
#include "WindowsCursor.h"
#include "HostDisplaySettings.h"
#include "HostPrivacyScreen.h"
#include "HostSmartMouse.h"
#include "HostVideoEncoder.h"
#include "VideoStage.h"
#include "HostAudioCapture.h"
#include "HostInputInjector.h"
#include "HostTextFocus.h"
#include "KeyboardInput.h"
#include "MouseInput.h"
#include "ClientVideoDecoder.h"
#include "ClientAudioPlayer.h"
#include "ClientMicCapture.h"
#include "ClientInputCapture.h"

#include <SDL3/SDL.h>

extern "C" {
#include <libavutil/log.h>
#include <libavcodec/avcodec.h>
}

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <condition_variable>
#include <cstring>
#include <deque>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <objbase.h>
#include <sstream>
#include <thread>
#include <timeapi.h>
#include <utility>
#include <vector>

#pragma comment(lib, "winmm.lib")

using namespace osmium;

namespace
{
    constexpr uint8_t kWindowsPeerCaps = proto::kLocalPeerCaps | proto::kPeerCapDirectRecovery |
                                        proto::kPeerCapSystemDisplaySettings;
#ifndef CREATE_WAITABLE_TIMER_HIGH_RESOLUTION
#define CREATE_WAITABLE_TIMER_HIGH_RESOLUTION 0x00000002
#endif

    class ScopedHighResTimer
    {
    public:
        ScopedHighResTimer()
        {
            m_PeriodActive = (timeBeginPeriod(1) == TIMERR_NOERROR);
            m_Timer = CreateWaitableTimerExW(
                nullptr, nullptr, CREATE_WAITABLE_TIMER_HIGH_RESOLUTION, TIMER_ALL_ACCESS);
            if (!m_Timer)
            {
                m_Timer = CreateWaitableTimerExW(nullptr, nullptr, 0, TIMER_ALL_ACCESS);
            }
        }

        ~ScopedHighResTimer()
        {
            if (m_Timer)
            {
                CloseHandle(m_Timer);
                m_Timer = nullptr;
            }
            if (m_PeriodActive)
            {
                timeEndPeriod(1);
                m_PeriodActive = false;
            }
        }

        ScopedHighResTimer(const ScopedHighResTimer&) = delete;
        ScopedHighResTimer& operator=(const ScopedHighResTimer&) = delete;

        void WaitUntilUs(uint64_t targetUs) const
        {
            uint64_t nowUs = NowMicros();
            if (nowUs >= targetUs) return;

            uint64_t remUs = targetUs - nowUs;
            if (m_Timer && remUs > 250ULL)
            {
                // Keep spin-wait tail tight (~150us) so high-bitrate WAN pacing does not burn
                // a full CPU core on laptops while preserving sub-millisecond pacing precision.
                uint64_t sleepUs = remUs - 150ULL;
                LARGE_INTEGER due{};
                due.QuadPart = -static_cast<LONGLONG>(sleepUs * 10ULL);
                if (SetWaitableTimer(m_Timer, &due, 0, nullptr, nullptr, FALSE))
                {
                    WaitForSingleObject(m_Timer, static_cast<DWORD>(sleepUs / 1000ULL + 5ULL));
                }
            }
            else if (!m_Timer && remUs > 1500ULL)
            {
                DWORD ms = static_cast<DWORD>((remUs - 500ULL) / 1000ULL);
                if (ms > 0) Sleep(ms);
            }

            while (NowMicros() < targetUs)
            {
                YieldProcessor();
            }
        }

    private:
        HANDLE m_Timer = nullptr;
        bool m_PeriodActive = false;
    };

    class ScopedDisplayKeepAlive
    {
    public:
        explicit ScopedDisplayKeepAlive(bool active) : m_Active(active)
        {
            if (!m_Active) return;

            REASON_CONTEXT ctx{};
            ctx.Version = POWER_REQUEST_CONTEXT_VERSION;
            ctx.Flags = POWER_REQUEST_CONTEXT_SIMPLE_STRING;
            ctx.Reason.SimpleReasonString = const_cast<wchar_t*>(L"Osmium remote host session");
            m_PowerRequest = PowerCreateRequest(&ctx);
            if (m_PowerRequest != INVALID_HANDLE_VALUE && m_PowerRequest != nullptr)
            {
                m_SystemSet = (PowerSetRequest(m_PowerRequest, PowerRequestSystemRequired) != FALSE);
                m_DisplaySet = (PowerSetRequest(m_PowerRequest, PowerRequestDisplayRequired) != FALSE);
                if (m_DisplaySet)
                {
                    return;
                }
                if (m_SystemSet)
                {
                    PowerClearRequest(m_PowerRequest, PowerRequestSystemRequired);
                    m_SystemSet = false;
                }
                CloseHandle(m_PowerRequest);
                m_PowerRequest = INVALID_HANDLE_VALUE;
            }

            m_ExecutionFallback = true;
            SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED);
        }

        ~ScopedDisplayKeepAlive()
        {
            if (!m_Active) return;
            if (m_PowerRequest != INVALID_HANDLE_VALUE && m_PowerRequest != nullptr)
            {
                if (m_DisplaySet) PowerClearRequest(m_PowerRequest, PowerRequestDisplayRequired);
                if (m_SystemSet) PowerClearRequest(m_PowerRequest, PowerRequestSystemRequired);
                CloseHandle(m_PowerRequest);
                m_PowerRequest = INVALID_HANDLE_VALUE;
            }
            if (m_ExecutionFallback)
            {
                SetThreadExecutionState(ES_CONTINUOUS);
            }
        }

        ScopedDisplayKeepAlive(const ScopedDisplayKeepAlive&) = delete;
        ScopedDisplayKeepAlive& operator=(const ScopedDisplayKeepAlive&) = delete;

    private:
        bool m_Active = false;
        HANDLE m_PowerRequest = INVALID_HANDLE_VALUE;
        bool m_SystemSet = false;
        bool m_DisplaySet = false;
        bool m_ExecutionFallback = false;
    };

    bool g_Initialized = false;
    std::atomic<bool> g_ClientStopRequested{false};
    std::atomic<bool> g_ClientOverlayToggleRequested{false};

    void FfmpegLogBridge(void*, int level, const char* fmt, va_list vl)
    {
        if (level > AV_LOG_WARNING) return;
        char buf[1024];
        vsnprintf(buf, sizeof(buf), fmt, vl);
        size_t len = strlen(buf);
        while (len > 0 && (buf[len - 1] == '\n' || buf[len - 1] == '\r'))
        {
            buf[--len] = '\0';
        }
        if (len > 0)
        {
            OSM_LOG_WARN("[FFmpeg] %s", buf);
        }
    }

    std::string EscapeJson(const char* raw)
    {
        if (!raw) return {};
        std::string out;
        out.reserve(strlen(raw) + 8);
        for (const unsigned char* p = reinterpret_cast<const unsigned char*>(raw); *p; ++p)
        {
            char c = static_cast<char>(*p);
            if (c == '\\') out += "\\\\";
            else if (c == '"') out += "\\\"";
            else if (c == '\n') out += "\\n";
            else if (c == '\r') out += "\\r";
            else if (c == '\t') out += "\\t";
            else if (*p >= 0x20) out.push_back(c);
        }
        return out;
    }

    class ActionSeqDeduplicator
    {
    public:
        bool Accept(uint16_t seq)
        {
            if (seq == 0) return true;
            if (!m_HasSeq)
            {
                m_HasSeq = true;
                m_MaxSeq = seq;
                m_Window[0] = 1ULL;
                m_Window[1] = 0ULL;
                m_Window[2] = 0ULL;
                m_Window[3] = 0ULL;
                return true;
            }

            const int16_t diff = static_cast<int16_t>(seq - m_MaxSeq);
            if (diff == 0) return false;
            if (diff > 0)
            {
                const uint32_t shift = static_cast<uint32_t>(diff);
                m_Position += shift;
                if (shift >= 256U)
                {
                    m_Window[0] = 1ULL;
                    m_Window[1] = 0ULL;
                    m_Window[2] = 0ULL;
                    m_Window[3] = 0ULL;
                }
                else
                {
                    const uint32_t wordShift = shift / 64U;
                    const uint32_t bitShift = shift % 64U;
                    uint64_t next[4]{};
                    for (uint32_t i = 0; i < 4U; ++i)
                    {
                        if (i + wordShift < 4U)
                        {
                            next[i + wordShift] |= (m_Window[i] << bitShift);
                        }
                        if (bitShift > 0U && i + wordShift + 1U < 4U)
                        {
                            next[i + wordShift + 1U] |= (m_Window[i] >> (64U - bitShift));
                        }
                    }
                    memcpy(m_Window, next, sizeof(m_Window));
                    m_Window[0] |= 1ULL;
                }
                m_MaxSeq = seq;
                return true;
            }

            const uint32_t age = static_cast<uint32_t>(-static_cast<int32_t>(diff));
            if (age >= 256U) return false;
            const uint32_t wordIdx = age / 64U;
            const uint64_t mask = 1ULL << (age % 64U);
            if ((m_Window[wordIdx] & mask) != 0ULL) return false;
            m_Window[wordIdx] |= mask;
            return true;
        }


        // Only for accepted actions. The shared sequence can wrap many times
        // between audio requests, so compare positions within the receive stream.
        uint64_t PositionOf(uint16_t seq) const
        {
            return m_Position - static_cast<uint16_t>(m_MaxSeq - seq);
        }

        bool IsNotNewerThan(uint16_t seq) const
        {
            return !m_HasSeq || static_cast<int16_t>(seq - m_MaxSeq) >= 0;
        }

    private:
        bool m_HasSeq = false;
        uint16_t m_MaxSeq = 0;
        uint64_t m_Position = 256; // Leave room for packets preceding the first arrival.
        uint64_t m_Window[4]{};
    };

    struct HostVideoSettings
    {
        int32_t width = 0;
        int32_t height = 0;
        int32_t fps = 60;
        int32_t bitrateKbps = 20000;
        bool hdr = false;
        bool yuv444 = false;

        bool operator==(const HostVideoSettings&) const = default;
    };

    int32_t GetConfiguredHostFpsLimit(const OsmiumHostConfig& config)
    {
        return std::clamp(config.maxFps > 0 ? config.maxFps : video::kMaxStreamFps, 10, video::kMaxStreamFps);
    }

    std::optional<int32_t> GetCaptureRefreshLimit(const HostCapture& capture)
    {
        const int32_t refreshRate = capture.GetRefreshRate();
        if (capture.HasDesktopDuplication() && refreshRate >= 24) return refreshRate;
        return std::nullopt;
    }

    HostVideoSettings ApplyHostVideoLimits(const OsmiumHostConfig& config, HostVideoSettings settings,
                                           int32_t route)
    {
        constexpr int32_t supportedRelayMaxBitrateKbps = 16000;
        const int32_t supportedMaxBitrateKbps =
            route == static_cast<int32_t>(TransportRoute::CloudRelay)
                ? std::clamp(config.relayMaxBitrateKbps > 0 ? config.relayMaxBitrateKbps : supportedRelayMaxBitrateKbps,
                             500, supportedRelayMaxBitrateKbps)
                : 500000;
        const int32_t maxFps = GetConfiguredHostFpsLimit(config);
        const int32_t maxBitrateKbps = std::clamp(
            config.maxBitrateKbps > 0 ? config.maxBitrateKbps : supportedMaxBitrateKbps, 500, supportedMaxBitrateKbps);

        settings.width = std::max(0, settings.width);
        settings.height = std::max(0, settings.height);
        settings.fps = std::clamp(settings.fps > 0 ? settings.fps : HostVideoSettings{}.fps, 10, maxFps);
        settings.bitrateKbps = std::clamp(
            settings.bitrateKbps > 0 ? settings.bitrateKbps : HostVideoSettings{}.bitrateKbps,
            500, maxBitrateKbps);
        return settings;
    }

    enum class VirtualInputStatus { Off, Preparing, Active, Unavailable };

    struct HostInputSelection
    {
        bool allowed = false;
        proto::InputBackend failed = proto::InputBackend::UserMode;
        proto::InputBackend requested = proto::InputBackend::UserMode;
        VirtualInputStatus status = VirtualInputStatus::Off;
    };

    std::atomic<unsigned> g_StalledQsvStops{0};

    struct HostVideoDelivery
    {
        int32_t route = 0;
        uint32_t migration = 0;
        int32_t bitrateKbps = 0;
        uint32_t lossPermille = 0;
        int frameDisplay = 0;
        uint16_t width = 0;
        uint16_t height = 0;
        uint8_t colorFlags = 0;
        bool updated = false;
        bool privacyActive = false;
        bool prefetchedGdi = false;
        uint64_t captureTimeUs = 0;
        uint64_t captureStartUs = 0;
        uint64_t captureEndUs = 0;
        uint64_t encodeStartUs = 0;
        uint64_t preparedUs = 0;
        uint64_t encodedUs = 0;
        std::vector<EncodedPacket> packets;
    };

    class HostVideoPipeline;

    void SetVideoPriority()
    {
        SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_ABOVE_NORMAL);
    }

    struct HostEncodeWorker
    {
        void Encode(HostVideoDelivery& job);

        HostVideoEncoder codec;
        std::atomic<HostVideoPipeline*> recipient{nullptr};
        video::VideoStage<HostVideoDelivery> stage{[this](HostVideoDelivery& job) { Encode(job); }, SetVideoPriority};
    };

    struct HostSessionContext
    {
        const uint64_t sessionStartUs = NowMicros();
        OsmiumTransport* transport = nullptr;
        std::atomic<OsmiumTransport*> audioTransport{nullptr};
        std::mutex audioAttachMutex;
        OsmiumHostConfig config{};
        std::string preferredEncoderGpuId;
        std::wstring targetDisplayDeviceName;
        bool isExtendedDisplay = false;
        std::atomic<bool> allowMirroring{false};
        std::atomic<int> mirroredIndex{-1};
        OsmiumClientConfig clientProfile{};
        OsmiumHostCallbacks callbacks{};

        HostCapture capture;
        HostInputInjector injector;
        HostPrivacyScreen privacyScreen{injector};
        ink::HostInk annotation;
        HostEncodeWorker primaryWorker;
        std::array<std::unique_ptr<HostEncodeWorker>, 2> recoveryWorkers;
        std::atomic<HostEncodeWorker*> activeWorker{&primaryWorker};
        HostVideoEncoder& Encoder() const { return activeWorker.load(std::memory_order_acquire)->codec; }
        HostVideoProgress videoLoopProgress;
        HostVideoProgress videoSendProgress;
        std::atomic<bool> sharedNvencDevice{false};
        HostAudioCapture audio;
        HostTextFocus textFocus;
        UsbIpVirtualDevices virtualUsb;
        HostSystemAgent systemAgent;
        ActionSeqDeduplicator actionDedup;


        std::mutex cfgMutex;
        int32_t activeDisplayIndex = 0;
        std::atomic<int32_t> captureDisplayIndex{-1};
        uint32_t displayFirstFrameId = 0; // cfgMutex, paired with captureDisplayIndex
        uint32_t desktopPairRequestId = 0;
        bool desktopPairRequested = false;
        std::atomic<bool> desktopPairActive{false};
        HostVideoSettings requestedVideoSettings;
        HostVideoSettings videoSettings;
        int32_t captureFpsLimit = 0;
        struct SessionVirtualDisplay
        {
            OsmiumVirtualDisplayInfo info;
            std::wstring name;
            std::wstring restoreName;
            bool streamFailed = false;
            bool exclusive = false;
        };
        std::optional<SessionVirtualDisplay> sessionVirtualDisplay;
        std::optional<proto::ControlSessionVirtualDisplayPayload> pendingSessionVirtualDisplay;
        std::atomic<bool> virtualDisplayWork{false};
        bool virtualDisplayBusy = false;
        bool privacyScreenStarting = false;
        std::atomic<bool> superOutputLost{false};
        bool allowSuperScreen = false;
        DisplayRecovery superRecovery;
        uint64_t superScreenCheckMs = 0;
        uint64_t superScreenDeadlineMs = 0;
        uint64_t superScreenLastChangeMs = 0;
        display::SuperScreenModeGuard superScreenModeGuard;
        bool superScreenFailed = false;
        std::wstring sessionDisplayName;
        bool allowSessionVirtualDisplay = false;
        uint32_t sessionVirtualDisplayRequestId = 0;
        int32_t sessionVirtualDisplayResult = 0;
        bool lastHostHdr = false;
        int32_t mouseMode = 0;
        bool hideHostCursorInHostMode = true;
        bool hideHostCursorOnSecureDesktop = false;
        bool webNativeMouseCursor = false;
        uint64_t cursorImageReceived = 0;
        int32_t cursorImageMode = -1;
        bool refreshControllerCursor = false;
        SmartMouseStatus smartMouse;
        SmartMouseInput smartMouseInput;
        int32_t smartMouseDisplayIndex = -1;
        uint64_t smartMouseSequence = 0;
        uint64_t smartMouseGeneration = 0;
        bool sessionLocked = false;
        bool secureDesktopActive = false;
        bool lockPinRequested = false;
        std::atomic<int64_t> lockPinReadyAt{0};
        std::atomic<bool> desktopInputResetPending{false};
        std::atomic<bool> driverInputResetPending{false};
        HostInputSelection inputSelection;
        bool virtualSpeakerRequested = false;
        uint16_t virtualAudioSeq = 0;
        bool virtualMicAccepted = false;
        std::string lastActionMsg;
        uint32_t lastActionSeq = 0;
        std::optional<proto::ControlDisplaySettingsPayload> pendingDisplaySetting;
        std::vector<std::wstring> displayGdiNames;
        std::atomic<uint64_t> lastDisplaySettingsPushMs{0};
        int32_t lastSystemDisplayIndex = -1;
        std::string fatalEndReason;
        std::wstring privacyWallpaperPath;

        std::atomic<bool> allowPrivacyScreen{false};
        std::atomic<bool> captureUsesDuplication{false};
        std::atomic<bool> fixedFrameRate{false};
        std::atomic<bool> reconfigNeeded{false};
        std::atomic<bool> statusDirty{true};
        std::atomic<bool> displayCacheDirty{true};
        std::atomic<bool> driverCacheDirty{true};
        std::atomic<bool> idrRecoveryPending{true};
        struct StreamSize
        {
            uint16_t width = 0;
            uint16_t height = 0;
            bool operator==(const StreamSize&) const = default;
        };
        std::atomic<StreamSize> h264DecoderRecoverySize{};
        std::atomic<StreamSize> hdrDecoderRecoverySize{};
        std::atomic<uint64_t> lastKeyFrameEmitMs{0};
        std::atomic<bool> emergencyIdrShrinkPending{false};
        std::atomic<bool> clientSupportsFec{false};
        video::VideoFecPolicy videoFec;
        std::mutex pathMtuMutex;
        video::PathMtuProber pathMtu;
        std::atomic<uint32_t> mtuProbeIdCounter{1};
        std::atomic<uint32_t> mtuBaselineRttMs{0};
        std::atomic<uint32_t> clientFeedbackRttMs{0};
        std::atomic<uint32_t> clientFeedbackLossPermille{0};
        std::atomic<uint64_t> clientFeedbackSeq{0};
        std::atomic<bool> bitrateLimitChanged{false};
        std::atomic<int32_t> encoderBitrateKbps{0};
        std::atomic<int32_t> congestionLevel{0};
        std::atomic<uint64_t> lastBandwidthDropMs{0};
        std::atomic<bool> stopFlag{false};

        struct CachedKeyFrame
        {
            uint32_t frameId = 0;
            proto::VideoCodecId codecId = proto::VideoCodecId::H264;
            uint16_t width = 0;
            uint16_t height = 0;
            uint8_t colorFlags = 0;
            uint64_t captureTimeUs = 0;
            size_t maxChunkPayload = proto::kMaxWanVideoChunkPayload;
            uint16_t totalChunks = 0;
            uint32_t totalRetransmittedChunks = 0;
            std::vector<uint8_t> data;
        };

        struct PendingKeyNackRequest
        {
            uint32_t frameId = 0;
            std::vector<uint16_t> chunkIndices;
        };

        std::mutex keyNackMutex;
        CachedKeyFrame lastKeyCache;
        std::deque<PendingKeyNackRequest> pendingKeyNacks;

        std::atomic<uint32_t> frameIdCounter{1};
        std::atomic<uint32_t> audioSeqCounter{1};
        std::atomic<bool> audioOnPrimary{false};
        std::atomic<uint64_t> bytesSentWindow{0};
        std::atomic<uint32_t> framesEncodedWindow{0};
        std::atomic<uint32_t> totalEncodedFrames{0};
        std::atomic<uint32_t> droppedFrames{0};

        std::atomic<int32_t> cachedNativeW{1920};
        std::atomic<int32_t> cachedNativeH{1080};
        std::atomic<int32_t> cachedStreamW{1920};
        std::atomic<int32_t> cachedStreamH{1080};
        std::atomic<bool> cachedHostHdr{false};
        std::atomic<bool> cachedPqHdr{false};
        std::atomic<bool> cachedYuv444{false};

        std::vector<OsmiumDisplayInfo> cachedDisplays;
        bool retryDisplayEnumeration = false;
        bool cachedHasUsb = false;
        uint64_t lastDisplayEnumMs = 0;
        uint64_t lastDriverProbeMs = 0;

        std::mutex statusMutex;
        std::condition_variable statusCv;

        std::mutex sysActionMutex;
        std::condition_variable sysActionCv;
        std::deque<int32_t> sysActionQueue;
        proto::InputLockPinPayload pendingLockPin{};

        std::thread videoThread;
        std::thread recvThread;
        std::thread audioRecvThread;
        std::thread sysActionThread;
        std::thread statusThread;
    };

    void NotifyHostStatusDirty(HostSessionContext* ctx, bool refreshDisplays = false, bool refreshDriver = false)
    {
        if (!ctx) return;
        if (refreshDisplays) ctx->displayCacheDirty.store(true, std::memory_order_release);
        if (refreshDriver) ctx->driverCacheDirty.store(true, std::memory_order_release);
        ctx->statusDirty.store(true, std::memory_order_release);
        ctx->statusCv.notify_one();
    }

    constexpr uint64_t bandwidthRecoveryMs = 6000;

    void RecordBandwidthDrop(HostSessionContext* ctx)
    {
        const auto nowMs = NowMillis();
        const auto last = ctx->lastBandwidthDropMs.exchange(nowMs, std::memory_order_relaxed);
        if (!last || nowMs - last >= bandwidthRecoveryMs) NotifyHostStatusDirty(ctx);
    }

    enum class SessionVirtualDisplayResult : int32_t
    {
        Created = 1,
        Removed,
        InvalidMode,
        DriverUnavailable,
        Failed,
        Restricted
    };

    bool CanUseLockPin(const HostSessionContext* ctx)
    {
        return ctx->config.allowInputControl && !ctx->isExtendedDisplay && ctx->transport &&
            ctx->transport->IsEncryptionEnabled() && !ctx->stopFlag.load();
    }

    bool IsSessionVirtualDisplaySelected(const HostSessionContext* ctx)
    {
        return ctx->sessionVirtualDisplay && ctx->sessionDisplayName == ctx->sessionVirtualDisplay->name;
    }

    bool IsSuperScreen(const HostSessionContext* ctx)
    {
        return ctx->sessionVirtualDisplay && ctx->sessionVirtualDisplay->exclusive;
    }

    bool CanManageSessionVirtualDisplay(const HostSessionContext* ctx, bool exclusive = false)
    {
        return (exclusive ? ctx->allowSuperScreen : ctx->allowSessionVirtualDisplay) &&
            ctx->config.allowInputControl && !ctx->isExtendedDisplay && !ctx->stopFlag &&
            ctx->transport->IsEncryptionEnabled() && !ctx->sessionLocked && !ctx->secureDesktopActive;
    }

    HostVideoSettings GetRequestedSessionVideoSettings(const HostSessionContext* ctx)
    {
        auto settings = ctx->requestedVideoSettings;
        if (IsSessionVirtualDisplaySelected(ctx))
        {
            const auto& display = ctx->sessionVirtualDisplay->info;
            settings.width = display.width;
            settings.height = display.height;
            settings.fps = display.refreshRate;
        }
        return settings;
    }

    HostVideoSettings GetSessionVideoSettings(const HostSessionContext* ctx, int32_t route)
    {
        return ApplyHostVideoLimits(ctx->config, GetRequestedSessionVideoSettings(ctx), route);
    }

    void SelectSessionDisplay(HostSessionContext* ctx, int32_t index, const std::wstring& name)
    {
        ctx->annotation.Clear();
        ctx->activeDisplayIndex = index;
        ctx->sessionDisplayName = name;
        ctx->captureFpsLimit = 0;
        ctx->videoSettings = GetSessionVideoSettings(ctx, ctx->transport->GetTransportRoute());
        ctx->smartMouse = {};
        ctx->smartMouseDisplayIndex = -1;
        ctx->smartMouseInput.timeMs = 0;
        ++ctx->smartMouseGeneration;
        ctx->reconfigNeeded.store(true);
    }

    int FindSessionDisplay(const std::vector<std::wstring>& names, const std::wstring& name)
    {
        const auto position = std::find(names.begin(), names.end(), name);
        return position == names.end() ? -1 : static_cast<int>(position - names.begin());
    }

    int FindSessionRestoreDisplay(const std::vector<std::wstring>& names,
                                  const HostSessionContext::SessionVirtualDisplay& display)
    {
        const int preferred = FindSessionDisplay(names, display.restoreName);
        if (preferred >= 0 && names[preferred] != display.name) return preferred;
        const auto alternate = std::find_if(names.begin(), names.end(),
            [&](const auto& name) { return !name.empty() && name != display.name; });
        return alternate == names.end() ? -1 : static_cast<int>(alternate - names.begin());
    }

    SessionVirtualDisplayResult RemoveSessionVirtualDisplay(HostSessionContext* ctx, bool revoked)
    {
        if (!revoked && (HostSystemAgent::IsSessionLocked() || HostSystemAgent::IsInputDesktopSecure()))
            return SessionVirtualDisplayResult::Restricted;
        std::vector<std::wstring> names;
        HostCapture::EnumerateDisplays(&names);
        std::unique_lock<std::mutex> lock(ctx->cfgMutex);
        if (!ctx->sessionVirtualDisplay) return SessionVirtualDisplayResult::Removed;
        if (!revoked && !CanManageSessionVirtualDisplay(ctx)) return SessionVirtualDisplayResult::Restricted;
        const auto display = *ctx->sessionVirtualDisplay;
        const bool selected = IsSessionVirtualDisplaySelected(ctx);
        int fallback = selected ? FindSessionRestoreDisplay(names, display)
            : FindSessionDisplay(names, ctx->sessionDisplayName);
        const int active = ctx->activeDisplayIndex;
        if (!selected && fallback < 0 && active >= 0 &&
            static_cast<size_t>(active) < names.size() && names[active] != display.name)
            fallback = active;
        if (selected && fallback < 0 && !revoked) return SessionVirtualDisplayResult::Failed;
        ctx->sessionVirtualDisplay.reset();
        if (selected || fallback >= 0)
            SelectSessionDisplay(ctx, fallback >= 0 ? fallback : 0, fallback >= 0 ? names[fallback] : std::wstring{});
        lock.unlock();

        if (VirtualDisplayManager::Instance().UnplugDisplay(display.info.slotId, revoked) || revoked)
            return SessionVirtualDisplayResult::Removed;

        lock.lock();
        ctx->sessionVirtualDisplay = display;
        return SessionVirtualDisplayResult::Failed;
    }

    bool IsSessionVirtualDisplayMode(int width, int height, int refreshRate)
    {
        return std::min(width, height) >= 320 && std::min(width, height) <= 2160 &&
            std::max(width, height) <= 3840 && width % 2 == 0 && height % 2 == 0 &&
            refreshRate >= 30 && refreshRate <= 240;
    }

    SessionVirtualDisplayResult CreateSessionVirtualDisplay(HostSessionContext* ctx,
        const proto::ControlSessionVirtualDisplayPayload& command)
    {
        if (!IsSessionVirtualDisplayMode(command.width, command.height, command.refreshRate))
            return SessionVirtualDisplayResult::InvalidMode;
        if (HostSystemAgent::IsSessionLocked() || HostSystemAgent::IsInputDesktopSecure())
            return SessionVirtualDisplayResult::Restricted;
        auto& manager = VirtualDisplayManager::Instance();
        if (!manager.IsDriverReady()) return SessionVirtualDisplayResult::DriverUnavailable;

        std::vector<std::wstring> names;
        HostCapture::EnumerateDisplays(&names);
        HostSessionContext::SessionVirtualDisplay display{};
        {
            std::lock_guard<std::mutex> lock(ctx->cfgMutex);
            if (!CanManageSessionVirtualDisplay(ctx)) return SessionVirtualDisplayResult::Restricted;
            const auto& previous = ctx->sessionVirtualDisplay;
            if (previous && previous->info.width == command.width && previous->info.height == command.height &&
                previous->info.refreshRate == command.refreshRate)
            {
                const int current = FindSessionDisplay(names, previous->name);
                if (current >= 0)
                {
                    SelectSessionDisplay(ctx, current, previous->name);
                    return SessionVirtualDisplayResult::Created;
                }
            }
            const int active = ctx->activeDisplayIndex;
            if (IsSessionVirtualDisplaySelected(ctx))
                display.restoreName = previous->restoreName;
            else if (!ctx->sessionDisplayName.empty())
                display.restoreName = ctx->sessionDisplayName;
            else if (active >= 0 && static_cast<size_t>(active) < names.size())
                display.restoreName = names[active];
        }

        if (!manager.PlugDisplay(command.width, command.height, command.refreshRate, 0, 0, display.info))
            return SessionVirtualDisplayResult::Failed;

        const auto& info = display.info;
        display.name.assign(info.deviceName, info.deviceName + std::strlen(info.deviceName));
        if (display.name.empty())
        {
            manager.UnplugDisplay(info.slotId);
            return SessionVirtualDisplayResult::Failed;
        }
        std::optional<HostSessionContext::SessionVirtualDisplay> previous;
        const bool desktopRestricted = HostSystemAgent::IsSessionLocked() || HostSystemAgent::IsInputDesktopSecure();
        {
            std::unique_lock<std::mutex> lock(ctx->cfgMutex);
            if (desktopRestricted || !CanManageSessionVirtualDisplay(ctx) ||
                ctx->stopFlag.load(std::memory_order_acquire))
            {
                lock.unlock();
                manager.UnplugDisplay(info.slotId);
                return SessionVirtualDisplayResult::Restricted;
            }
            previous = std::exchange(ctx->sessionVirtualDisplay, display);
            SelectSessionDisplay(ctx, info.displayIndex, display.name);
        }
        if (previous) manager.UnplugDisplay(previous->info.slotId);
        return SessionVirtualDisplayResult::Created;
    }

    SessionVirtualDisplayResult EndSuperScreen(HostSessionContext* ctx, bool failed)
    {
        HostSessionContext::SessionVirtualDisplay display{};
        {
            std::lock_guard lock(ctx->cfgMutex);
            if (!IsSuperScreen(ctx)) return SessionVirtualDisplayResult::Removed;
            display = *ctx->sessionVirtualDisplay;
        }

        auto& manager = VirtualDisplayManager::Instance();
        const bool restored = manager.EndHostDisplayBehavior(display.info.slotId);
        ctx->superRecovery.Stop();
        ctx->superScreenCheckMs = ctx->superScreenDeadlineMs = 0;
        std::vector<std::wstring> names;
        HostCapture::EnumerateDisplays(&names);
        const int index = FindSessionDisplay(names, display.restoreName);
        {
            std::lock_guard lock(ctx->cfgMutex);
            ctx->sessionVirtualDisplay.reset();
            ctx->superScreenFailed = failed || !restored;
            ctx->superOutputLost.store(false);
            SelectSessionDisplay(ctx, index >= 0 ? index : 0, index >= 0 ? names[index] : std::wstring{});
            if (ctx->superScreenFailed)
                ctx->sessionVirtualDisplayResult = static_cast<int32_t>(SessionVirtualDisplayResult::Failed);
        }
        ctx->lastDisplaySettingsPushMs = 0;
        NotifyHostStatusDirty(ctx, true);
        return restored ? SessionVirtualDisplayResult::Removed : SessionVirtualDisplayResult::Failed;
    }

    SessionVirtualDisplayResult SetSuperScreen(HostSessionContext* ctx,
        const proto::ControlSessionVirtualDisplayPayload& command, const std::function<void()>& prepare)
    {
        const bool remove = !command.width && !command.height && !command.refreshRate;
        if (!remove && (!IsSessionVirtualDisplayMode(command.width, command.height, command.refreshRate) ||
            int64_t(command.width) * command.height * command.refreshRate > 3840LL * 2160 * 144))
            return SessionVirtualDisplayResult::InvalidMode;
        HostSessionContext::SessionVirtualDisplay display{};
        bool active;
        {
            std::lock_guard lock(ctx->cfgMutex);
            active = IsSuperScreen(ctx);
            if (!ctx->allowSuperScreen || (ctx->sessionVirtualDisplay && !active))
                return SessionVirtualDisplayResult::Restricted;
            if (remove && !active) return SessionVirtualDisplayResult::Removed;
            if (!remove)
            {
                if (!CanManageSessionVirtualDisplay(ctx, true) || ctx->desktopPairRequested ||
                    ctx->desktopPairActive || ctx->privacyScreenStarting || ctx->privacyScreen.IsActive())
                    return SessionVirtualDisplayResult::Restricted;
                if (active) display = *ctx->sessionVirtualDisplay;
            }
        }

        auto& manager = VirtualDisplayManager::Instance();
        auto& info = display.info;
        const auto matchesRequest = [&]
        {
            return info.width == command.width && info.height == command.height && info.refreshRate == command.refreshRate;
        };
        if (!remove)
        {
            if (HostSystemAgent::IsSessionLocked() || HostSystemAgent::IsInputDesktopSecure())
                return SessionVirtualDisplayResult::Restricted;
            if (active && matchesRequest() && manager.ExclusiveModeMatches(info))
                return SessionVirtualDisplayResult::Created;
            if (ctx->superScreenLastChangeMs && NowMillis() - ctx->superScreenLastChangeMs < 1000)
                return SessionVirtualDisplayResult::Restricted;
            if (!manager.IsDriverReady()) return SessionVirtualDisplayResult::DriverUnavailable;
        }
        prepare();
        if (remove) return EndSuperScreen(ctx, false);
        ctx->superScreenLastChangeMs = NowMillis();
        if (!active || !manager.TryExclusiveMode(command.width, command.height, command.refreshRate, info))
        {
            if (active && EndSuperScreen(ctx, false) != SessionVirtualDisplayResult::Removed)
                return SessionVirtualDisplayResult::Failed;
            std::vector<std::wstring> names;
            HostCapture::EnumerateDisplays(&names);
            display.exclusive = true;
            {
                std::lock_guard lock(ctx->cfgMutex);
                if (!CanManageSessionVirtualDisplay(ctx, true)) return SessionVirtualDisplayResult::Restricted;
                const int index = ctx->activeDisplayIndex;
                if (!ctx->sessionDisplayName.empty()) display.restoreName = ctx->sessionDisplayName;
                else if (index >= 0 && static_cast<size_t>(index) < names.size()) display.restoreName = names[index];
            }
            if (!ctx->superRecovery.Start()) return SessionVirtualDisplayResult::Failed;
            if (!manager.BeginHostDisplayBehavior(HostDisplayBehavior::Only, command.width, command.height,
                                                  command.refreshRate, info, &ctx->superRecovery))
            {
                ctx->superRecovery.Stop();
                return SessionVirtualDisplayResult::Failed;
            }
        }
        if (!matchesRequest() && ctx->superRecovery.Alive() &&
            !HostSystemAgent::IsSessionLocked() && !HostSystemAgent::IsInputDesktopSecure())
            manager.TryExclusiveMode(command.width, command.height, command.refreshRate, info);
        display.name.assign(info.deviceName, info.deviceName + std::strlen(info.deviceName));
        const bool valid = !display.name.empty() && matchesRequest() && ctx->superRecovery.Alive() &&
            manager.IsExclusiveOutput(info.slotId);
        const bool restricted = HostSystemAgent::IsSessionLocked() || HostSystemAgent::IsInputDesktopSecure();
        {
            std::lock_guard lock(ctx->cfgMutex);
            ctx->sessionVirtualDisplay = display;
            if (valid && !restricted && CanManageSessionVirtualDisplay(ctx, true) && !ctx->privacyScreen.IsActive())
            {
                ctx->superOutputLost.store(false);
                SelectSessionDisplay(ctx, info.displayIndex, display.name);
                const auto now = NowMillis();
                ctx->superScreenCheckMs = now + 250;
                ctx->superScreenDeadlineMs = now + 8000;
                ctx->superScreenModeGuard.Start(now);
                return SessionVirtualDisplayResult::Created;
            }
        }
        EndSuperScreen(ctx, true);
        return valid ? SessionVirtualDisplayResult::Restricted : SessionVirtualDisplayResult::Failed;
    }

    bool CheckSuperScreenMode(HostSessionContext* ctx, uint64_t now)
    {
        if (!ctx->superScreenModeGuard.Active(now)) return false;
        OsmiumVirtualDisplayInfo mode{};
        {
            std::lock_guard lock(ctx->cfgMutex);
            if (!IsSuperScreen(ctx) || !CanManageSessionVirtualDisplay(ctx, true) ||
                ctx->pendingSessionVirtualDisplay || ctx->virtualDisplayBusy ||
                ctx->privacyScreenStarting || ctx->privacyScreen.IsActive()) return false;
            mode = ctx->sessionVirtualDisplay->info;
        }
        auto& manager = VirtualDisplayManager::Instance();
        if (manager.ExclusiveModeMatches(mode) || HostSystemAgent::IsSessionLocked() ||
            HostSystemAgent::IsInputDesktopSecure()) return false;

        ctx->superScreenModeGuard.Attempted();
        const bool corrected = manager.TryExclusiveMode(mode.width, mode.height, mode.refreshRate, mode);
        OSM_LOG_WARN("Virtual desktop mode reverted during startup, reapply slot=%u %dx%d@%d result=%d",
                     mode.slotId, mode.width, mode.height, mode.refreshRate, corrected ? 1 : 0);
        if (corrected)
        {
            ctx->displayCacheDirty.store(true);
            ctx->lastDisplaySettingsPushMs = 0;
            NotifyHostStatusDirty(ctx, true);
        }
        return corrected;
    }

    void ApplyPendingSessionVirtualDisplay(HostSessionContext* ctx, const std::function<void()>& prepare)
    {
        std::optional<proto::ControlSessionVirtualDisplayPayload> command;
        bool revoke = false;
        bool exclusive = false;
        {
            std::lock_guard lock(ctx->cfgMutex);
            command.swap(ctx->pendingSessionVirtualDisplay);
            exclusive = IsSuperScreen(ctx);
            revoke = ctx->sessionVirtualDisplay && !(exclusive ? ctx->allowSuperScreen : ctx->allowSessionVirtualDisplay);
            ctx->virtualDisplayBusy = true;
            ctx->superScreenFailed = false;
        }
        if (revoke && exclusive)
        {
            prepare();
            EndSuperScreen(ctx, false);
        }
        else if (revoke) RemoveSessionVirtualDisplay(ctx, true);

        auto result = SessionVirtualDisplayResult::Restricted;
        if (command && !revoke)
        {
            if (command->hdr.type == static_cast<uint8_t>(proto::AppPacketType::ControlSuperScreen))
                result = SetSuperScreen(ctx, *command, prepare);
            else if (!exclusive)
                result = !command->width && !command->height && !command->refreshRate
                    ? RemoveSessionVirtualDisplay(ctx, false) : CreateSessionVirtualDisplay(ctx, *command);
        }
        {
            std::lock_guard lock(ctx->cfgMutex);
            ctx->virtualDisplayBusy = false;
            if (command)
            {
                ctx->sessionVirtualDisplayRequestId = command->requestId;
                ctx->sessionVirtualDisplayResult = static_cast<int32_t>(result);
            }
        }
        ctx->lastDisplaySettingsPushMs = 0;
        NotifyHostStatusDirty(ctx, true);
    }

    void PushHostDisplaySettings(HostSessionContext* ctx, int index)
    {
        if ((ctx->transport->GetPeerCaps() & proto::kPeerCapSystemDisplaySettings) == 0) return;
        displaysettings::Settings settings;
        bool exclusive;
        bool available;
        {
            std::lock_guard<std::mutex> lock(ctx->cfgMutex);
            exclusive = IsSuperScreen(ctx);
            available = !ctx->virtualDisplayBusy && (!IsSessionVirtualDisplaySelected(ctx) || exclusive);
        }
        if (available && ctx->config.allowInputControl && !ctx->isExtendedDisplay && index >= 0 &&
            static_cast<size_t>(index) < ctx->displayGdiNames.size())
            settings = displaysettings::Read(ctx->displayGdiNames[index]);
        if (exclusive)
        {
            settings.refreshRates.clear();
            settings.orientations.clear();
            settings.hdr = {};
        }
        std::ostringstream response;
        auto writeList = [&response](const char* key, const std::vector<int>& values)
        {
            response << ",\"" << key << "\":[";
            for (size_t i = 0; i < values.size(); ++i)
            {
                if (i != 0) response << ',';
                response << values[i];
            }
            response << ']';
        };
        response << "{\"systemDisplay\":{\"index\":" << index << ",\"token\":" << settings.token
                 << ",\"scale\":" << settings.scale << ",\"refreshRate\":" << settings.refreshRate
                 << ",\"orientation\":" << settings.orientation
                 << ",\"hdrSupported\":" << (settings.hdr.supported ? "true" : "false")
                 << ",\"hdrEnabled\":" << (settings.hdr.enabled ? "true" : "false");
        writeList("scales", settings.scales);
        writeList("refreshRates", settings.refreshRates);
        writeList("orientations", settings.orientations);
        response << "}}";
        const std::string json = response.str();
        std::vector<uint8_t> packet(sizeof(proto::AppPacketHeader) + json.size(), 0);
        memcpy(packet.data() + sizeof(proto::AppPacketHeader), json.data(), json.size());
        ctx->transport->SendEncrypted(proto::AppPacketType::HostDisplaySettings, packet.data(), packet.size());
    }

    void ApplyPendingDisplaySetting(HostSessionContext* ctx)
    {
        std::optional<proto::ControlDisplaySettingsPayload> command;
        {
            std::lock_guard<std::mutex> lock(ctx->cfgMutex);
            command.swap(ctx->pendingDisplaySetting);
        }
        if (!command) return;
        std::vector<std::wstring> names;
        HostCapture::EnumerateDisplays(&names);
        bool applied = false;
        const auto index = command->displayIndex;
        if (index >= 0 && static_cast<size_t>(index) < names.size())
        {
            const auto settings = displaysettings::Read(names[index]);
            bool permitted;
            {
                std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                permitted = ctx->config.allowInputControl && !ctx->isExtendedDisplay &&
                            !ctx->sessionLocked && !ctx->secureDesktopActive &&
                            ctx->activeDisplayIndex == command->displayIndex &&
                            !ctx->virtualDisplayBusy && ctx->mirroredIndex.load() < 0 &&
                            (!IsSessionVirtualDisplaySelected(ctx) ||
                             (IsSuperScreen(ctx) && ctx->allowSuperScreen &&
                              ctx->sessionVirtualDisplay->name == names[index] &&
                              command->setting == static_cast<int>(displaysettings::Setting::Scale)));
            }
            if (permitted && settings.token != 0 && settings.token == command->displayToken)
            {
                applied = displaysettings::Apply(settings, static_cast<displaysettings::Setting>(command->setting),
                                                 command->value);
            }
        }
        {
            std::lock_guard<std::mutex> lock(ctx->cfgMutex);
            ctx->lastActionMsg = applied ? "DISPLAY_SETTING_UPDATED" : "DISPLAY_SETTING_FAILED";
            ++ctx->lastActionSeq;
        }
        ctx->lastDisplaySettingsPushMs = 0;
        ctx->displayCacheDirty.store(true);
        if (applied && command->setting != static_cast<int32_t>(displaysettings::Setting::Scale))
            ctx->reconfigNeeded.store(true);
    }

    void ApplyHostMouseModeLocked(HostSessionContext* ctx);

    bool UpdateHostSmartMouse(HostSessionContext* ctx, HostSmartMouse& sampler, uint64_t& sampledGeneration, uint64_t nowMs)
    {
        int32_t displayIndex;
        uint64_t generation;
        SmartMouseInput input;
        bool restricted;
        {
            std::lock_guard<std::mutex> lock(ctx->cfgMutex);
            displayIndex = ctx->activeDisplayIndex;
            generation = ctx->smartMouseGeneration;
            input = ctx->smartMouseInput;
            restricted = ctx->sessionLocked || ctx->secureDesktopActive;
        }

        if (sampledGeneration != generation)
        {
            sampler.Reset();
            sampledGeneration = generation;
        }

        SmartMouseStatus status;
        if (ctx->captureDisplayIndex.load() != displayIndex) displayIndex = -1;
        if (displayIndex >= 0 && !restricted && !ctx->capture.OnSecureDesktop() &&
            !HostSystemAgent::IsInputDesktopSecure())
        {
            status = sampler.Sample(ctx->injector.GetTargetDisplayRect(), input, nowMs);
        }
        else
        {
            sampler.Reset();
        }

        std::lock_guard<std::mutex> lock(ctx->cfgMutex);
        if (ctx->smartMouseGeneration != generation) return false;
        if (!restricted && (ctx->sessionLocked || ctx->secureDesktopActive)) status = {};
        const bool changed = ctx->smartMouseDisplayIndex != displayIndex || ctx->smartMouse.mode != status.mode ||
            ctx->smartMouse.visibility != status.visibility;
        ctx->smartMouse = status;
        ctx->smartMouseDisplayIndex = displayIndex;
        ++ctx->smartMouseSequence;
        if (changed) ApplyHostMouseModeLocked(ctx);
        return changed;
    }

    void PushHostStatusJson(HostSessionContext* ctx)
    {
        if (!ctx || !ctx->transport || ctx->stopFlag.load()) return;

        const uint64_t nowMs = NowMillis();
        const auto displayInterval = ctx->retryDisplayEnumeration ? 1000ULL : 10000ULL;
        if (ctx->displayCacheDirty.exchange(false, std::memory_order_acq_rel) ||
            ctx->lastDisplayEnumMs == 0 || (nowMs - ctx->lastDisplayEnumMs) >= displayInterval)
        {
            std::vector<std::wstring> names;
            auto next = HostCapture::EnumerateDisplays(&names);
            const bool empty = next.empty();
            if (!empty || ctx->retryDisplayEnumeration)
            {
                ctx->cachedDisplays = std::move(next);
                ctx->displayGdiNames = std::move(names);
            }
            ctx->retryDisplayEnumeration = empty;
            ctx->lastDisplayEnumMs = nowMs;
        }
        if (ctx->driverCacheDirty.exchange(false, std::memory_order_acq_rel) ||
            ctx->lastDriverProbeMs == 0 || (nowMs - ctx->lastDriverProbeMs) >= 30000ULL)
        {
            ctx->cachedHasUsb = UsbIpVirtualDevices::IsDriverAvailable();
            ctx->lastDriverProbeMs = nowMs;
        }

        const auto& displays = ctx->cachedDisplays;
        int32_t activeIdx = 0;
        uint32_t displayFirstFrameId = 0;
        int32_t nativeW = ctx->cachedNativeW.load(std::memory_order_relaxed);
        int32_t nativeH = ctx->cachedNativeH.load(std::memory_order_relaxed);
        int32_t streamW = ctx->cachedStreamW.load(std::memory_order_relaxed);
        int32_t streamH = ctx->cachedStreamH.load(std::memory_order_relaxed);
        HostVideoSettings video;
        int32_t requestedFps = 0;
        int32_t maxFps = 0;
        bool hostHdrEnabled = ctx->cachedHostHdr.load(std::memory_order_relaxed);
        bool hdr = ctx->cachedPqHdr.load(std::memory_order_relaxed);
        bool yuv444 = ctx->cachedYuv444.load(std::memory_order_relaxed);
        int32_t mMode = 0;
        SmartMouseStatus smartMouse;
        int32_t smartMouseDisplayIndex = -1;
        uint64_t smartMouseSequence = 0;
        HostInputSelection inputSelection;
        bool vSpk = ctx->virtualUsb.IsVirtualSpeakerActive();
        bool vMic = false;
        uint16_t virtualAudioSeq = 0;
        bool locked = false;
        bool secureDesktop = false;
        bool hasUsb = ctx->cachedHasUsb;
        std::string lastAct;
        uint32_t lastActSeq = 0;
        std::optional<OsmiumVirtualDisplayInfo> sessionVirtual;
        bool allowSessionVirtual = false;
        bool allowSuperScreen = false;
        bool exclusive = false;
        bool sessionVirtualStreamFailed = false;
        uint32_t sessionVirtualRequest = 0;
        int32_t sessionVirtualResult = 0;
        uint32_t desktopPairRequestId = 0;
        bool desktopPairAllowed = false;

        {
            std::lock_guard<std::mutex> lock(ctx->cfgMutex);
            if (ctx->virtualDisplayBusy) return;
            // A requested display is not active until its capture has produced a video packet.
            activeIdx = ctx->desktopPairActive.load() ? ctx->activeDisplayIndex : ctx->captureDisplayIndex.load();
            displayFirstFrameId = ctx->displayFirstFrameId;
            video = ctx->videoSettings;
            requestedFps = GetRequestedSessionVideoSettings(ctx).fps;
            if (ctx->desktopPairRequested == ctx->desktopPairActive.load(std::memory_order_relaxed))
                maxFps = ctx->captureFpsLimit;
            mMode = ctx->mouseMode;
            inputSelection = ctx->inputSelection;
            smartMouse = ctx->smartMouse;
            smartMouseDisplayIndex = ctx->smartMouseDisplayIndex;
            smartMouseSequence = ctx->smartMouseSequence;
            locked = ctx->sessionLocked;
            secureDesktop = ctx->secureDesktopActive;
            desktopPairRequestId = ctx->desktopPairRequestId;
            desktopPairAllowed = !ctx->isExtendedDisplay && !locked && !secureDesktop &&
                !IsSessionVirtualDisplaySelected(ctx) && !ctx->privacyScreen.IsActive() && ctx->mirroredIndex.load() < 0;
            lastAct = ctx->lastActionMsg;
            lastActSeq = ctx->lastActionSeq;
            virtualAudioSeq = ctx->virtualAudioSeq;
            vMic = ctx->virtualMicAccepted && ctx->virtualUsb.IsVirtualMicActive();
            allowSessionVirtual = ctx->allowSessionVirtualDisplay;
            allowSuperScreen = ctx->allowSuperScreen;
            exclusive = IsSuperScreen(ctx);
            sessionVirtualStreamFailed = ctx->superScreenFailed;
            sessionVirtualRequest = ctx->sessionVirtualDisplayRequestId;
            sessionVirtualResult = ctx->sessionVirtualDisplayResult;
            if (ctx->sessionVirtualDisplay)
            {
                auto& display = *ctx->sessionVirtualDisplay;
                display.info.displayIndex = FindSessionDisplay(ctx->displayGdiNames, display.name);
                sessionVirtual = display.info;
                sessionVirtualStreamFailed = display.streamFailed;
                if (activeIdx >= 0 && activeIdx == ctx->activeDisplayIndex && IsSessionVirtualDisplaySelected(ctx))
                    activeIdx = display.info.displayIndex;
            }
        }

        for (const auto& d : displays)
        {
            if (d.index == activeIdx)
            {
                nativeW = d.width;
                nativeH = d.height;
                break;
            }
        }

        const bool canInjectTouch = !locked && !secureDesktop && HostTouchInjector::IsSupported();
        std::ostringstream oss;
        oss << "{\"activeDisplayIndex\":" << activeIdx
            << ",\"displayFirstFrameId\":" << displayFirstFrameId
            << ",\"transportRoute\":" << ctx->transport->GetTransportRoute()
            << ",\"nativeWidth\":" << nativeW
            << ",\"nativeHeight\":" << nativeH
            << ",\"streamWidth\":" << streamW
            << ",\"streamHeight\":" << streamH
            << ",\"fps\":" << video.fps
            << ",\"bitrateKbps\":" << video.bitrateKbps
            << ",\"mouseMode\":" << mMode
            << ",\"virtualMicActive\":" << (vMic ? "true" : "false")
            << ",\"allowRemoteDriverMgmt\":" << (ctx->config.allowRemoteDriverMgmt ? "true" : "false");
        const auto flag = [&oss](const char* name, bool enabled)
        {
            if (enabled) oss << ",\"" << name << "\":true";
        };
        flag("hostHdrEnabled", hostHdrEnabled);
        flag("hdr", hdr);
        flag("yuv444", yuv444);
        flag("virtualMouseEngaged", mMode == 1);
        flag("virtualMouseHardware", proto::IsVirtualKeyboardMouse(inputSelection.requested) &&
            inputSelection.status == VirtualInputStatus::Active);
        flag("virtualSpeakerActive", vSpk);
        flag("screenLocked", locked);
        flag("secureDesktopActive", secureDesktop);
        flag("lockPinSupported", CanUseLockPin(ctx));
        if (locked && secureDesktop) oss << ",\"lockPinReadyAt\":" << ctx->lockPinReadyAt.load();
        flag("hasUsbIpDriver", hasUsb);
        flag("allowPrivacyScreen", ctx->allowPrivacyScreen.load() && !ctx->isExtendedDisplay && !exclusive);
        flag("privacyScreenActive", ctx->privacyScreen.IsActive());
        flag("touchInput", canInjectTouch);
        flag("touchTap", canInjectTouch);
        flag("mouseClick", !locked && !secureDesktop);
        flag("extendedDisplay", ctx->isExtendedDisplay);

        RECT pairBounds{};
        const bool desktopPairActive = ctx->desktopPairActive.load(std::memory_order_relaxed);
        const bool desktopPairAvailable = desktopPairAllowed && HostCapture::GetDesktopPairBounds(displays, pairBounds);
        if (desktopPairAvailable || desktopPairActive || desktopPairRequestId != 0)
        {
            oss << ",\"desktopPair\":{\"available\":" << (desktopPairAvailable ? "true" : "false");
            flag("active", desktopPairActive);
            if (desktopPairRequestId != 0) oss << ",\"requestId\":" << desktopPairRequestId;
            oss << '}';
        }

        if (allowSessionVirtual || allowSuperScreen)
        {
            oss << ",\"sessionVirtualDisplay\":{\"ready\":"
                << (VirtualDisplayManager::Instance().IsDriverReady() ? "true" : "false")
                << ",\"standardSupported\":" << (allowSessionVirtual ? "true" : "false");
            flag("superSupported", allowSuperScreen);
            flag("exclusive", exclusive);
            flag("streamFailed", sessionVirtualStreamFailed);
            if (sessionVirtualRequest != 0) oss << ",\"requestId\":" << sessionVirtualRequest;
            if (sessionVirtualResult != 0) oss << ",\"result\":" << sessionVirtualResult;
            if (sessionVirtual)
                oss << ",\"index\":" << sessionVirtual->displayIndex << ",\"width\":" << sessionVirtual->width
                    << ",\"height\":" << sessionVirtual->height << ",\"refreshRate\":" << sessionVirtual->refreshRate;
            oss << '}';
        }

        oss << ",\"keyboard\":{\"protocol\":1,\"inputAllowed\":" << (ctx->config.allowInputControl ? "true" : "false")
            << ",\"virtualAllowed\":" << (inputSelection.allowed ? "true" : "false")
            << ",\"hidMaestroAvailable\":" << (ctx->injector.HasHidMaestro() ? "true" : "false")
            << ",\"failedBackend\":" << static_cast<int>(inputSelection.failed)
            << ",\"inputBackend\":" << static_cast<int>(inputSelection.requested)
            << ",\"virtualStatus\":" << static_cast<int>(inputSelection.status) << '}';

        if (mMode == 2 && ctx->config.allowInputControl && !ctx->isExtendedDisplay)
        {
            oss << ",\"smartMouse\":{\"sequence\":" << smartMouseSequence
                << ",\"displayIndex\":" << smartMouseDisplayIndex
                << ",\"mode\":" << static_cast<int>(smartMouse.mode)
                << ",\"visibility\":" << static_cast<int>(smartMouse.visibility);
            if (smartMouse.x && smartMouse.y) oss << ",\"x\":" << *smartMouse.x << ",\"y\":" << *smartMouse.y;
            oss << '}';
        }
        constexpr size_t maxDisplays = 8;
        std::array<const OsmiumDisplayInfo*, maxDisplays> reported{};
        std::array<std::string, maxDisplays> entries;
        size_t count = 0;
        size_t active = 0;
        for (const auto& d : displays)
        {
            if (ctx->isExtendedDisplay && d.index != activeIdx) continue;
            if (count < maxDisplays) reported[count++] = &d;
            else if (d.index == activeIdx) reported[count - 1] = &d;
            if (d.index == activeIdx) active = count - 1;
        }

        std::string json = oss.str();
        constexpr char displayPrefix[] = ",\"displays\":[";
        size_t used = sizeof(proto::AppPacketHeader) + json.size() + sizeof(displayPrefix) - 1 + 2;
        for (size_t i = 0; i < count; ++i)
        {
            const auto& d = *reported[i];
            auto& item = entries[i];
            item = (i == 0 ? "{\"index\":" : ",{\"index\":") + std::to_string(d.index);
            if (d.isPrimary) item += ",\"isPrimary\":true";
            if (count == 2 && (desktopPairAvailable || desktopPairActive))
                item += ",\"left\":" + std::to_string(d.left) + ",\"top\":" + std::to_string(d.top);
            used += item.size() + 1;
        }
        const auto append = [&used](std::string& destination, const std::string& fields)
        {
            if (used + fields.size() > proto::kMaxVideoChunkPayload) return;
            destination += fields;
            used += fields.size();
        };
        const auto dropMs = ctx->lastBandwidthDropMs.load(std::memory_order_relaxed);
        if (dropMs && (dropMs > nowMs || nowMs - dropMs < bandwidthRecoveryMs))
            append(json, ",\"bandwidthDrop\":true");
        if (!lastAct.empty())
            append(json, ",\"lastAction\":\"" + EscapeJson(lastAct.c_str()) +
                "\",\"lastActionSeq\":" + std::to_string(lastActSeq));
        if (maxFps > 0 && requestedFps > maxFps)
            append(json, ",\"windowsFpsLimit\":{\"requested\":" + std::to_string(requestedFps) +
                ",\"max\":" + std::to_string(maxFps) + '}');
        for (size_t offset = 0; offset < count; ++offset)
        {
            const size_t i = (active + offset) % count;
            const auto& d = *reported[i];
            append(entries[i], ",\"width\":" + std::to_string(d.width) + ",\"height\":" + std::to_string(d.height) +
                ",\"refreshRate\":" + std::to_string(d.refreshRate));
        }
        append(json, ",\"encoderBitrateKbps\":" + std::to_string(ctx->encoderBitrateKbps.load(std::memory_order_relaxed)));
        json += displayPrefix;
        for (size_t i = 0; i < count; ++i)
        {
            const auto& d = *reported[i];
            if (d.deviceName[0]) append(entries[i], ",\"deviceName\":\"" + EscapeJson(d.deviceName) + '"');
        }
        for (size_t i = 0; i < count; ++i)
        {
            const auto& d = *reported[i];
            if (d.name[0]) append(entries[i], ",\"name\":\"" + EscapeJson(d.name) + '"');
            json += entries[i];
            json += '}';
        }
        json += "]}";

        std::vector<uint8_t> pkt(sizeof(proto::AppPacketHeader) + json.size());
        memset(pkt.data(), 0, sizeof(proto::AppPacketHeader));
        memcpy(pkt.data() + sizeof(proto::AppPacketHeader), json.data(), json.size());
        // Echo only completed audio actions, including in periodic status updates.
        auto* header = reinterpret_cast<proto::AppPacketHeader*>(pkt.data());
        if (virtualAudioSeq)
        {
            header->reserved = virtualAudioSeq;
            header->flags = proto::kAppFlagHasActionSeq | (vMic ? proto::kHostStatusFlagMicActive : 0);
        }
        ctx->transport->SendEncrypted(proto::AppPacketType::HostStatusJson, pkt.data(), pkt.size());
        if (ctx->lastDisplaySettingsPushMs == 0 || activeIdx != ctx->lastSystemDisplayIndex ||
            (nowMs - ctx->lastDisplaySettingsPushMs) >= 2000)
        {
            ctx->lastDisplaySettingsPushMs = nowMs;
            ctx->lastSystemDisplayIndex = activeIdx;
            PushHostDisplaySettings(ctx, activeIdx);
        }
    }

    bool CheckHostVideoProgress(HostSessionContext* ctx, uint64_t nowMs, bool stopping)
    {
        const auto loop = ctx->videoLoopProgress.Read(nowMs);
        const auto capture = ctx->capture.Progress(nowMs);
        auto& encoder = ctx->Encoder();
        const auto codec = encoder.Progress(nowMs);
        const auto send = ctx->videoSendProgress.Read(nowMs);
        const bool shared = ctx->sharedNvencDevice.load(std::memory_order_relaxed);
        if (!stopping && std::max({loop.elapsedMs, capture.elapsedMs, codec.elapsedMs, send.elapsedMs}) < 500)
            return false;
        OSM_LOG_WARN("[diag] host video %s loop=%s/%llums capture=%s/%llums encoder=%s/%llums send=%s/%llums "
                     "sharedNvenc=%d frames=%u",
                     stopping ? "stop timeout" : "slow stage", loop.name, loop.elapsedMs,
                     capture.name, capture.elapsedMs, codec.name, codec.elapsedMs, send.name, send.elapsedMs,
                     shared ? 1 : 0, ctx->totalEncodedFrames.load(std::memory_order_relaxed));
        if (codec.elapsedMs >= 2000) encoder.ReportNvencStall(false);
        else if (shared && capture.elapsedMs >= 2000) encoder.ReportNvencStall(true);
        return true;
    }

    void HostStatusLoop(HostSessionContext* ctx)
    {
        SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_BELOW_NORMAL);
        SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        HRESULT hrCom = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
        uint64_t lastPushMs = 0;
        bool lastPrivacyActive = false;
        bool trackSmartMouse = false;
        HostSmartMouse smartMouse;
        uint64_t sampledGeneration = 0;
        uint64_t lastSmartMouseSampleMs = 0;
        uint64_t lastOutputCheckMs = 0;
        uint64_t lastVideoWarningMs = 0;

        while (!ctx->stopFlag.load(std::memory_order_acquire))
        {
            {
                std::unique_lock<std::mutex> lock(ctx->statusMutex);
                ctx->statusCv.wait_for(lock, std::chrono::milliseconds(trackSmartMouse ? HostSmartMouse::SampleIntervalMs : 500), [ctx]
                {
                    return ctx->stopFlag.load(std::memory_order_acquire) ||
                        ctx->statusDirty.load(std::memory_order_acquire);
                });
            }
            if (ctx->stopFlag.load(std::memory_order_acquire)) break;

            const auto checkMs = NowMillis();
            if (checkMs - lastVideoWarningMs >= 1000 && CheckHostVideoProgress(ctx, checkMs, false))
                lastVideoWarningMs = checkMs;
            ApplyPendingDisplaySetting(ctx);
            const uint64_t nowMs = NowMillis();
            std::optional<uint32_t> exclusiveSlot;
            {
                std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                trackSmartMouse = ctx->mouseMode == 2 && ctx->config.allowInputControl && !ctx->isExtendedDisplay;
                if (nowMs - lastOutputCheckMs >= 1000 && IsSuperScreen(ctx) && !ctx->virtualDisplayBusy)
                {
                    lastOutputCheckMs = nowMs;
                    exclusiveSlot = ctx->sessionVirtualDisplay->info.slotId;
                }
            }
            if (exclusiveSlot && !VirtualDisplayManager::Instance().IsExclusiveOutput(*exclusiveSlot))
            {
                std::lock_guard lock(ctx->cfgMutex);
                if (!ctx->virtualDisplayBusy && IsSuperScreen(ctx) &&
                    ctx->sessionVirtualDisplay->info.slotId == *exclusiveSlot)
                    ctx->superOutputLost.store(true);
            }
            bool smartMouseChanged = false;
            if (trackSmartMouse && nowMs - lastSmartMouseSampleMs >= HostSmartMouse::SampleIntervalMs)
            {
                lastSmartMouseSampleMs = nowMs;
                smartMouseChanged = UpdateHostSmartMouse(ctx, smartMouse, sampledGeneration, nowMs);
            }
            const bool privacyActive = ctx->privacyScreen.IsActive();
            if (ctx->statusDirty.exchange(false, std::memory_order_acq_rel) ||
                smartMouseChanged ||
                privacyActive != lastPrivacyActive ||
                lastPushMs == 0 ||
                (nowMs - lastPushMs) >= 2000ULL)
            {
                lastPrivacyActive = privacyActive;
                lastPushMs = nowMs;
                PushHostStatusJson(ctx);
            }
        }

        if (SUCCEEDED(hrCom)) CoUninitialize();
    }

    struct HostCursorSilhouette
    {
        int w = 0;
        int h = 0;
        int hotX = 0;
        int hotY = 0;
        int minX = 0;
        int maxX = -1;
        int minY = 0;
        int maxY = -1;
        std::vector<uint8_t> visible;
    };

    bool ExtractHostCursorSilhouette(HCURSOR hCursor, HostCursorSilhouette& out)
    {
        if (!hCursor) return false;
        ICONINFO ii{};
        if (!GetIconInfo(hCursor, &ii)) return false;

        int w = 0;
        int h = 0;
        BITMAP bm{};
        if (ii.hbmColor)
        {
            if (GetObjectW(ii.hbmColor, sizeof(bm), &bm) > 0)
            {
                w = bm.bmWidth;
                h = std::abs(bm.bmHeight);
            }
        }
        else if (ii.hbmMask)
        {
            if (GetObjectW(ii.hbmMask, sizeof(bm), &bm) > 0)
            {
                w = bm.bmWidth;
                h = std::abs(bm.bmHeight) / 2;
            }
        }

        if (ii.hbmColor) DeleteObject(ii.hbmColor);
        if (ii.hbmMask) DeleteObject(ii.hbmMask);

        if (w <= 0 || h <= 0 || w > 256 || h > 256) return false;

        HDC hdcScreen = GetDC(nullptr);
        HDC hdcBlack = CreateCompatibleDC(hdcScreen);
        HDC hdcWhite = CreateCompatibleDC(hdcScreen);

        BITMAPINFO bmi{};
        bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
        bmi.bmiHeader.biWidth = w;
        bmi.bmiHeader.biHeight = -h;
        bmi.bmiHeader.biPlanes = 1;
        bmi.bmiHeader.biBitCount = 32;
        bmi.bmiHeader.biCompression = BI_RGB;

        uint32_t* bitsBlack = nullptr;
        uint32_t* bitsWhite = nullptr;
        HBITMAP dibBlack = hdcBlack
            ? CreateDIBSection(hdcBlack, &bmi, DIB_RGB_COLORS, reinterpret_cast<void**>(&bitsBlack), nullptr, 0)
            : nullptr;
        HBITMAP dibWhite = hdcWhite
            ? CreateDIBSection(hdcWhite, &bmi, DIB_RGB_COLORS, reinterpret_cast<void**>(&bitsWhite), nullptr, 0)
            : nullptr;

        bool ok = false;
        if (hdcBlack && hdcWhite && dibBlack && dibWhite && bitsBlack && bitsWhite)
        {
            HGDIOBJ oldB = SelectObject(hdcBlack, dibBlack);
            HGDIOBJ oldW = SelectObject(hdcWhite, dibWhite);

            const size_t n = static_cast<size_t>(w) * static_cast<size_t>(h);
            std::fill(bitsBlack, bitsBlack + n, 0x00000000u);
            std::fill(bitsWhite, bitsWhite + n, 0x00FFFFFFu);

            const BOOL d1 = DrawIconEx(hdcBlack, 0, 0, hCursor, w, h, 0, nullptr, DI_NORMAL);
            const BOOL d2 = DrawIconEx(hdcWhite, 0, 0, hCursor, w, h, 0, nullptr, DI_NORMAL);
            GdiFlush();

            if (d1 && d2)
            {
                out.w = w;
                out.h = h;
                out.hotX = static_cast<int>(ii.xHotspot);
                out.hotY = static_cast<int>(ii.yHotspot);
                out.visible.assign(n, 0);
                out.minX = w;
                out.minY = h;
                out.maxX = -1;
                out.maxY = -1;
                for (int y = 0; y < h; ++y)
                {
                    for (int x = 0; x < w; ++x)
                    {
                        const uint32_t pb = bitsBlack[static_cast<size_t>(y) * w + x];
                        const uint32_t pw = bitsWhite[static_cast<size_t>(y) * w + x];
                        const int dr = static_cast<int>((pw >> 16) & 0xFF) - static_cast<int>((pb >> 16) & 0xFF);
                        const int dg = static_cast<int>((pw >> 8) & 0xFF) - static_cast<int>((pb >> 8) & 0xFF);
                        const int db = static_cast<int>(pw & 0xFF) - static_cast<int>(pb & 0xFF);

                        const bool inverted = (dr < -64) || (dg < -64) || (db < -64);
                        const int avgDiff = (std::max(0, dr) + std::max(0, dg) + std::max(0, db)) / 3;
                        const int alpha = 255 - std::clamp(avgDiff, 0, 255);

                        if (inverted || alpha >= 96)
                        {
                            out.visible[static_cast<size_t>(y) * w + x] = 1;
                            out.minX = std::min(out.minX, x);
                            out.maxX = std::max(out.maxX, x);
                            out.minY = std::min(out.minY, y);
                            out.maxY = std::max(out.maxY, y);
                            ok = true;
                        }
                    }
                }
            }

            SelectObject(hdcBlack, oldB);
            SelectObject(hdcWhite, oldW);
        }

        if (dibBlack) DeleteObject(dibBlack);
        if (dibWhite) DeleteObject(dibWhite);
        if (hdcBlack) DeleteDC(hdcBlack);
        if (hdcWhite) DeleteDC(hdcWhite);
        if (hdcScreen) ReleaseDC(nullptr, hdcScreen);
        return ok;
    }

    double ComputeCursorBoxIoU(const HostCursorSilhouette& a, const HostCursorSilhouette& b)
    {
        const int aBw = a.maxX - a.minX + 1;
        const int aBh = a.maxY - a.minY + 1;
        const int bBw = b.maxX - b.minX + 1;
        const int bBh = b.maxY - b.minY + 1;
        if (aBw <= 0 || aBh <= 0 || bBw <= 0 || bBh <= 0) return 0.0;

        constexpr int kGrid = 24;
        int inter = 0;
        int uni = 0;
        for (int gy = 0; gy < kGrid; ++gy)
        {
            const int ay = a.minY + (gy * aBh) / kGrid;
            const int by = b.minY + (gy * bBh) / kGrid;
            for (int gx = 0; gx < kGrid; ++gx)
            {
                const int ax = a.minX + (gx * aBw) / kGrid;
                const int bx = b.minX + (gx * bBw) / kGrid;
                const bool va = a.visible[static_cast<size_t>(ay) * a.w + ax] != 0;
                const bool vb = b.visible[static_cast<size_t>(by) * b.w + bx] != 0;
                if (va && vb) ++inter;
                if (va || vb) ++uni;
            }
        }
        return uni > 0 ? static_cast<double>(inter) / static_cast<double>(uni) : 0.0;
    }

    HCURSOR QueryCurrentCursor()
    {
        CURSORINFO ci{sizeof(CURSORINFO)};
        return GetCursorInfo(&ci) && (ci.flags & CURSOR_SHOWING) && !(ci.flags & CURSOR_SUPPRESSED) ? ci.hCursor : nullptr;
    }

    // Only peers without bitmap support need approximate matches for private copies.
    uint16_t LegacyCursorShapeId(HCURSOR handle)
    {
        if (auto id = cursor::SystemShapeId(handle)) return *id;
        const HCURSOR hStdArrow = LoadCursorW(nullptr, IDC_ARROW);
        using cursor::kStdCursorIds;

        struct CustomCursorCacheEntry
        {
            HCURSOR handle = nullptr;
            HCURSOR stdArrow = nullptr;
            uint64_t cachedAtMs = 0;
            uint16_t shapeId = proto::kCursorShapeArrow;
        };
        struct CachedStdSilhouette
        {
            HCURSOR handle = nullptr;
            uint16_t id = proto::kCursorShapeArrow;
            bool valid = false;
            HostCursorSilhouette sil;
        };

        static std::mutex s_CursorCacheMutex;
        static CustomCursorCacheEntry s_CustomCache[8]{};
        static size_t s_CustomCacheNext = 0;
        static CachedStdSilhouette s_StdSilhouettes[std::size(kStdCursorIds)]{};
        static uint64_t s_StdSilhouettesRefreshedAtMs = 0;

        std::lock_guard<std::mutex> lock(s_CursorCacheMutex);
        const uint64_t nowMs = GetTickCount64();
        for (const auto& e : s_CustomCache)
        {
            if (e.handle == handle &&
                e.stdArrow == hStdArrow &&
                (nowMs - e.cachedAtMs) < 5000ULL)
            {
                return e.shapeId;
            }
        }

        uint16_t classified = proto::kCursorShapeArrow;
        HostCursorSilhouette cand{};
        if (ExtractHostCursorSilhouette(handle, cand))
        {
            // Lazily refresh standard cursor silhouettes whenever handles change or cache ages out.
            const bool stdStale = (s_StdSilhouettesRefreshedAtMs == 0) ||
                                  ((nowMs - s_StdSilhouettesRefreshedAtMs) >= 10000ULL);
            for (size_t i = 0; i < std::size(kStdCursorIds); ++i)
            {
                HCURSOR hStd = LoadCursorW(nullptr, MAKEINTRESOURCEW(kStdCursorIds[i]));
                if (stdStale || s_StdSilhouettes[i].handle != hStd)
                {
                    s_StdSilhouettes[i].handle = hStd;
                    s_StdSilhouettes[i].id = kStdCursorIds[i];
                    s_StdSilhouettes[i].valid = hStd && ExtractHostCursorSilhouette(hStd, s_StdSilhouettes[i].sil);
                }
            }
            if (stdStale) s_StdSilhouettesRefreshedAtMs = nowMs;

            // Also recognize private/copied clones of standard cursors (e.g. CopyCursor / non-shared LoadImage).
            const int cBw = cand.maxX - cand.minX + 1;
            const int cBh = cand.maxY - cand.minY + 1;
            const double cRelX = static_cast<double>(cand.hotX - cand.minX) / std::max(1, cBw - 1);
            const double cRelY = static_cast<double>(cand.hotY - cand.minY) / std::max(1, cBh - 1);
            const double cAspect = static_cast<double>(cBw) / std::max(1, cBh);

            double bestIoU = 0.88;
            for (const auto& stdItem : s_StdSilhouettes)
            {
                if (!stdItem.valid) continue;
                const int sBw = stdItem.sil.maxX - stdItem.sil.minX + 1;
                const int sBh = stdItem.sil.maxY - stdItem.sil.minY + 1;
                const double sRelX = static_cast<double>(stdItem.sil.hotX - stdItem.sil.minX) / std::max(1, sBw - 1);
                const double sRelY = static_cast<double>(stdItem.sil.hotY - stdItem.sil.minY) / std::max(1, sBh - 1);
                const double sAspect = static_cast<double>(sBw) / std::max(1, sBh);
                const double aspectRatio = cAspect / std::max(1e-6, sAspect);

                if (std::abs(cRelX - sRelX) > 0.15 || std::abs(cRelY - sRelY) > 0.15) continue;
                if (aspectRatio < 0.75 || aspectRatio > 1.33) continue;

                const double iou = ComputeCursorBoxIoU(cand, stdItem.sil);
                if (iou >= bestIoU)
                {
                    bestIoU = iou;
                    classified = stdItem.id;
                }
            }
        }

        s_CustomCache[s_CustomCacheNext] = {handle, hStdArrow, nowMs, classified};
        s_CustomCacheNext = (s_CustomCacheNext + 1) % std::size(s_CustomCache);
        return classified;
    }

    bool ShouldCaptureHostCursor(const HostSessionContext* ctx)
    {
        if (ctx->webNativeMouseCursor) return true;
        if (ctx->isExtendedDisplay) return ctx->config.captureCursor != 0;
        if (ctx->desktopPairActive.load(std::memory_order_relaxed)) return false;
        if (!ctx->config.allowInputControl) return ctx->config.captureCursor != 0;
        if (ctx->sessionLocked || ctx->secureDesktopActive)
        {
            return ctx->mouseMode == 1 || !ctx->hideHostCursorOnSecureDesktop;
        }
        return ctx->mouseMode == 1 || !ctx->hideHostCursorInHostMode || (ctx->mouseMode == 2 &&
            ctx->smartMouseDisplayIndex == ctx->activeDisplayIndex && ctx->smartMouse.mode == SmartMouseMode::Confined);
    }

    bool CanUseDriverInputLocked(const HostSessionContext* ctx)
    {
        return ctx->inputSelection.allowed && !ctx->sessionLocked && !ctx->secureDesktopActive &&
            !ctx->desktopPairActive.load(std::memory_order_relaxed);
    }

    void SelectInputBackendLocked(HostSessionContext* ctx, proto::InputBackend backend)
    {
        auto& selection = ctx->inputSelection;
        selection.failed = proto::InputBackend::UserMode;
        selection.requested = backend;
        selection.status = backend == proto::InputBackend::UserMode
            ? VirtualInputStatus::Off : VirtualInputStatus::Preparing;
        ctx->injector.SetInputBackend(proto::InputBackend::UserMode);
    }

    void ApplyHostMouseModeLocked(HostSessionContext* ctx)
    {
        ctx->injector.SetInputBackend(CanUseDriverInputLocked(ctx) &&
            ctx->inputSelection.status == VirtualInputStatus::Active
            ? ctx->inputSelection.requested : proto::InputBackend::UserMode);
        ctx->capture.SetCaptureCursor(ShouldCaptureHostCursor(ctx));
    }

    void DetachHostInput(HostSessionContext* ctx, proto::InputBackend& attached)
    {
        if (attached == proto::InputBackend::HidMaestro)
            ctx->injector.HidMaestro(HidMaestroOp::Stop);
        else if (attached != proto::InputBackend::UserMode)
            ctx->virtualUsb.StopVirtualInput();
        attached = proto::InputBackend::UserMode;
    }

    void UpdateHostInputDevices(HostSessionContext* ctx, proto::InputBackend& attached, uint64_t& readyDeadline)
    {
        using enum proto::InputBackend;
        proto::InputBackend target;
        {
            std::lock_guard lock(ctx->cfgMutex);
            target = ctx->inputSelection.requested;
            if (target != UserMode && !CanUseDriverInputLocked(ctx))
            {
                ctx->injector.SetInputBackend(UserMode);
                if (ctx->inputSelection.status != VirtualInputStatus::Unavailable)
                {
                    ctx->inputSelection.status = VirtualInputStatus::Unavailable;
                    NotifyHostStatusDirty(ctx);
                }
                target = UserMode;
            }
        }

        if (attached != target) DetachHostInput(ctx, attached);
        if (target == UserMode) return;

        bool ready = false;
        if (target == HidMaestro)
        {
            const auto state = attached == HidMaestro
                ? static_cast<HidMaestroState>(ctx->injector.HidMaestro(HidMaestroOp::Status))
                : HidMaestroState::Detached;
            if (state == HidMaestroState::Detached)
            {
                const bool started = ctx->injector.HidMaestro(HidMaestroOp::Start) > 0;
                attached = started ? target : UserMode;
                readyDeadline = started ? NowMillis() + 15000 : 0;
            }
            if (state == HidMaestroState::Failed) readyDeadline = 0;
            ready = state == HidMaestroState::Ready;
        }
        else
        {
            if (attached == UserMode)
            {
                const bool started = ctx->virtualUsb.StartVirtualInput(target == VirtualHid);
                attached = started ? target : UserMode;
                readyDeadline = started ? NowMillis() + 3000 : 0;
            }
            ready = attached == target && ctx->virtualUsb.HasActiveKeyboardConsumer() &&
                (target != VirtualHid || ctx->virtualUsb.HasActiveHidConsumer());
        }
        if (ready) readyDeadline = 0;
        const auto status = ready ? VirtualInputStatus::Active :
            NowMillis() < readyDeadline ? VirtualInputStatus::Preparing : VirtualInputStatus::Unavailable;
        {
            std::lock_guard lock(ctx->cfgMutex);
            auto& selection = ctx->inputSelection;
            if (selection.requested != target || !CanUseDriverInputLocked(ctx) || ctx->stopFlag) return;
            if (selection.status == status && status != VirtualInputStatus::Unavailable) return;
            if (status == VirtualInputStatus::Unavailable)
            {
                if (selection.status == VirtualInputStatus::Active) ctx->driverInputResetPending.store(true);
                SelectInputBackendLocked(ctx, UserMode);
                selection.failed = target;
                selection.status = status;
                OSM_LOG_WARN("Host input backend %d unavailable, falling back to %d",
                             static_cast<int>(target), static_cast<int>(selection.requested));
            }
            else
            {
                selection.status = status;
                ctx->injector.SetInputBackend(ready ? target : UserMode);
            }
        }
        if (status == VirtualInputStatus::Unavailable) DetachHostInput(ctx, attached);
        NotifyHostStatusDirty(ctx, false, status == VirtualInputStatus::Unavailable);
    }

    void HostSysActionLoop(HostSessionContext* ctx)
    {
        auto attached = proto::InputBackend::UserMode;
        uint64_t inputReadyDeadline = 0;
        while (!ctx->stopFlag.load())
        {
            int32_t action = 0;
            proto::InputLockPinPayload pin{};
            {
                std::unique_lock<std::mutex> lock(ctx->sysActionMutex);
                ctx->sysActionCv.wait_for(lock, std::chrono::milliseconds(150), [&]()
                {
                    return ctx->stopFlag.load() || ctx->pendingLockPin.length || !ctx->sysActionQueue.empty();
                });
                if (ctx->stopFlag.load()) break;
                if (ctx->pendingLockPin.length)
                {
                    pin = ctx->pendingLockPin;
                    SecureZeroMemory(&ctx->pendingLockPin, sizeof(ctx->pendingLockPin));
                }
                else if (!ctx->sysActionQueue.empty())
                {
                    action = ctx->sysActionQueue.front();
                    ctx->sysActionQueue.pop_front();
                }
            }

            if (pin.length)
            {
                const bool sent = CanUseLockPin(ctx) && NowMillis() - pin.readyAtMs <= proto::kLockPinLifetimeMs &&
                    HostSystemAgent::FillLockPin(pin.digits, pin.length);
                SecureZeroMemory(&pin, sizeof(pin));
                if (!sent)
                {
                    ctx->lockPinReadyAt.store(-1);
                    NotifyHostStatusDirty(ctx);
                }
                continue;
            }
            if (action == static_cast<int32_t>(proto::SystemActionId::PrepareLockPin))
            {
                const bool ready = CanUseLockPin(ctx) && HostSystemAgent::PrepareLockPin();
                ctx->lockPinReadyAt.store(ready ? static_cast<int64_t>(NowMillis()) : -1);
                NotifyHostStatusDirty(ctx);
                continue;
            }

            UpdateHostInputDevices(ctx, attached, inputReadyDeadline);

            if (action == static_cast<int32_t>(proto::SystemActionId::EnablePrivacyScreen) ||
                action == static_cast<int32_t>(proto::SystemActionId::DisablePrivacyScreen))
            {
                if (!ctx->allowPrivacyScreen.load()) continue;
                std::string result;
                if (action == static_cast<int32_t>(proto::SystemActionId::DisablePrivacyScreen))
                {
                    ctx->privacyScreen.Hide();
                }
                else if (!ctx->privacyScreen.IsActive())
                {
                    std::wstring path;
                    {
                        std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                        if (IsSuperScreen(ctx) || ctx->virtualDisplayBusy) continue;
                        ctx->privacyScreenStarting = true;
                        path = ctx->privacyWallpaperPath;
                    }
                    if (!ctx->captureUsesDuplication.load() || !ctx->privacyScreen.
                                                                     Show(std::move(path), &ctx->stopFlag))
                    {
                        result = "PRIVACY_SCREEN_UNAVAILABLE";
                    }
                }
                std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                ctx->privacyScreenStarting = false;
                ctx->lastActionMsg = std::move(result);
                ctx->statusDirty.store(true);
            }
            else if (action == static_cast<int32_t>(proto::SystemActionId::SendCtrlAltDel))
            {
                bool ok = ctx->systemAgent.SendCtrlAltDel();
                std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                ctx->lastActionMsg = ok ? "SAS_SENT" : "SAS_NEEDS_ADMIN";
                ctx->statusDirty.store(true);
            }
            else if (action == static_cast<int32_t>(proto::SystemActionId::OpenTaskManager))
            {
                bool ok = ctx->systemAgent.OpenTaskManager();
                std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                ctx->lastActionMsg = ok ? "TASKMGR_OPENED" : "TASKMGR_FAILED";
                ctx->statusDirty.store(true);
            }
            else if (action == static_cast<int32_t>(proto::SystemActionId::InstallVirtualDrivers) ||
                action == static_cast<int32_t>(proto::SystemActionId::UninstallVirtualDrivers))
            {
                const bool isInstall = (action == static_cast<int32_t>(proto::SystemActionId::InstallVirtualDrivers));

                if (ctx->config.allowRemoteDriverMgmt == 0)
                {
                    std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                    ctx->lastActionMsg = "DRIVER_MGMT_DISABLED";
                    ctx->statusDirty.store(true);
                    continue;
                }

                if (ctx->config.requireLocalDriverConfirm != 0 && ctx->callbacks.onConfirmDriverAction)
                {
                    int32_t allowed = ctx->callbacks.onConfirmDriverAction(isInstall ? 1 : 2);
                    if (allowed == 0)
                    {
                        std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                        ctx->lastActionMsg = "DRIVER_MGMT_DENIED";
                        ctx->statusDirty.store(true);
                        continue;
                    }
                }

                if (!isInstall)
                {
                    {
                        std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                        SelectInputBackendLocked(ctx, proto::InputBackend::UserMode);
                        ctx->virtualSpeakerRequested = false;
                        ctx->virtualMicAccepted = false;
                    }
                    DetachHostInput(ctx, attached);
                    ctx->virtualUsb.StopAll();
                }

                bool ok = false;
                if (DriverSetupHelper::IsProcessElevated())
                {
                    ok = isInstall
                             ? (Osmium_InstallVirtualDrivers() != 0)
                             : (Osmium_UninstallVirtualDrivers() != 0);
                }
                else
                {
                    ok = DriverSetupHelper::RunElevatedSelfDriverOp(isInstall, 60000);
                }

                std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                if (isInstall)
                {
                    ctx->lastActionMsg = ok ? "DRIVER_INSTALLED" : "DRIVER_INSTALL_FAILED";
                }
                else
                {
                    ctx->lastActionMsg = ok ? "DRIVER_UNINSTALLED" : "DRIVER_UNINSTALL_FAILED";
                }
                NotifyHostStatusDirty(ctx, false, true);
            }
        }
        ctx->injector.SetInputBackend(proto::InputBackend::UserMode);
        DetachHostInput(ctx, attached);
        ctx->privacyScreen.Hide();
    }

    struct HostVideoSender
    {
        explicit HostVideoSender(HostSessionContext* session) : ctx(session)
        {
            chunkBuf.reserve(sizeof(proto::VideoChunkHeader) + proto::kMaxRelayVideoChunkPayload);
        }

        struct Stats
        {
            video::StageTiming send;
            video::StageTiming queued;
            uint32_t idrCount = 0;
            uint32_t keyNackRetx = 0;
            uint32_t sendFailures = 0;
            uint32_t fecParity = 0;
            uint64_t videoBytes = 0;
            uint64_t parityBytes = 0;
            size_t maxFrameBytes = 0;
            size_t maxKeyBytes = 0;
        };

        Stats TakeStats()
        {
            std::lock_guard lock(statsMutex);
            return std::exchange(stats, Stats{});
        }

        void Reset()
        {
            {
                std::lock_guard lock(ctx->keyNackMutex);
                ctx->pendingKeyNacks.clear();
                ctx->lastKeyCache = {};
            }
            waitingForPipelineKeyframe = true;
            lastRelayResyncMs = 0;
            ctx->videoFec.Reset();
            wanPacer.nextSendUs = 0;
            cancel.store(false, std::memory_order_release);
        }

        bool OnPath(const HostVideoDelivery& job) const
        {
            return !cancel.load(std::memory_order_acquire) && !ctx->stopFlag.load(std::memory_order_relaxed) &&
                ctx->privacyScreen.IsActive() == job.privacyActive &&
                ctx->transport->GetTransportRoute() == job.route &&
                ctx->transport->GetPathMigrationCount() == job.migration;
        }

        void Deliver(HostVideoDelivery& job)
        {
            HostVideoProgress::Scope step(ctx->videoSendProgress, job.packets.empty() ? "repair" : "deliver");
            if (!OnPath(job)) return;
            failures = 0;
            if (job.packets.empty())
            {
                Repair(job);
                return;
            }
            const uint64_t sendStartUs = NowMicros();
            const bool isRelayRoute = job.route == static_cast<int32_t>(TransportRoute::CloudRelay);
            const bool isLanRoute = job.route == static_cast<int32_t>(TransportRoute::LanIPv4);
            const bool ipv6 = job.route == static_cast<int32_t>(TransportRoute::PublicIPv6);
            const int32_t congLevelNow = ctx->congestionLevel.load(std::memory_order_relaxed);
            const int32_t manualPacketSize = GetNetworkPreferences().packetSizeOverride.load(std::memory_order_relaxed);
            const bool congestedWan = !isLanRoute && (congLevelNow >= 2 && job.lossPermille >= 80U);
            const bool useFec = !isRelayRoute &&
                ctx->clientSupportsFec.load(std::memory_order_relaxed) &&
                GetAdvancedTuning().hostFecMode.load(std::memory_order_relaxed) != 1;
            size_t activeChunkPayload = proto::kMaxWanVideoChunkPayload;
            if (!isRelayRoute)
            {
                std::lock_guard<std::mutex> ml(ctx->pathMtuMutex);
                if (ctx->pathMtu.NeedsReset(job.route, job.migration))
                {
                    ctx->pathMtu.Reset(job.route, job.migration, sendStartUs / 1000,
                                       ctx->mtuProbeIdCounter.load(std::memory_order_relaxed));
                    ctx->mtuBaselineRttMs.store(0, std::memory_order_relaxed);
                }
                activeChunkPayload = ctx->pathMtu.ActiveChunkPayload(congestedWan, manualPacketSize, ipv6 && useFec);
            }
            const size_t chunkLimit = isRelayRoute ? proto::kMaxRelayVideoChunkPayload : activeChunkPayload;

            const uint32_t firstFrameId = ctx->frameIdCounter.load();
            bool sentAnyPacket = false;
            uint64_t firstFrameSentUs = 0;
            uint64_t firstChunkSentUs = 0;
            for (const auto& ep : job.packets)
            {
                if (!OnPath(job)) break;
                const auto payload = ep.Bytes();
                if (payload.empty()) continue;
                if (waitingForPipelineKeyframe && !ep.isKeyFrame)
                {
                    if (!isRelayRoute || !lastRelayResyncMs || NowMillis() - lastRelayResyncMs >= 100)
                        ctx->Encoder().ForceKeyFrame();
                    continue;
                }
                uint32_t frameId = ctx->frameIdCounter.fetch_add(1);
                const size_t totalChunks = (payload.size() + chunkLimit - 1) / chunkLimit;
                if (totalChunks > 65535) continue;

                const int32_t congLevel = ctx->congestionLevel.load(std::memory_order_relaxed);

                const bool skipIdleCongestedFec =
                    !isLanRoute && !ep.isKeyFrame && !job.updated &&
                    congLevel >= 2 && totalChunks == 1;
                if (useFec && !skipIdleCongestedFec)
                {
                    const auto protection = ctx->videoFec.Select(sendStartUs / 1000, isLanRoute,
                        job.lossPermille, ep.isKeyFrame, congLevel, totalChunks);
                    fecPlan.Build(payload.data(), payload.size(), totalChunks, protection);
                }
                else
                {
                    fecPlan.Clear();
                }
                const size_t parityTotal = fecPlan.parityTotal;
                const size_t maxChunkPayload = parityTotal ? fecPlan.shardBytes : chunkLimit;

                const video::InitialLanFramePacer startup(isLanRoute, frameId, ep.isKeyFrame,
                    payload.size(), totalChunks + parityTotal);
                const bool paceWan = !isLanRoute && (!isRelayRoute || (totalChunks > 1 && job.bitrateKbps >= 3000));
                const int32_t activeEncKbps = ctx->encoderBitrateKbps.load(std::memory_order_relaxed);
                // Under severe congestion (congLevel >= 2), strictly obey the congestion-controlled
                // network budget so we never flood an already-congested router/hotspot queue.
                // Under normal/mild links, allow bounded headroom for non-runtime encoder lag and FEC parity.
                const int32_t pacingBaseKbps = (!isRelayRoute && congLevel < 2 && activeEncKbps > job.bitrateKbps)
                    ? (std::min)(activeEncKbps, (job.bitrateKbps * 5) / 4)
                    : job.bitrateKbps;
                uint64_t wanRateKbps = isRelayRoute
                                           ? (std::max)(uint64_t{6000}, static_cast<uint64_t>(job.bitrateKbps) * 2)
                                           : paceWan
                                           ? video::WanPacingRateKbps(pacingBaseKbps, congLevel)
                                           : 0ULL;
                if (wanRateKbps > 0 && !isRelayRoute && congLevel < 2 && parityTotal > 0 && totalChunks > 0)
                {
                    const uint64_t fecAdjusted = (wanRateKbps * static_cast<uint64_t>(totalChunks + parityTotal) +
                                                  static_cast<uint64_t>(totalChunks) - 1ULL) /
                                                 static_cast<uint64_t>(totalChunks);
                    wanRateKbps = (std::min)(fecAdjusted, (wanRateKbps * 5ULL) / 4ULL);
                }
                const bool sendKeyRedundantPass = (!useFec && !isRelayRoute && ep.isKeyFrame &&
                    totalChunks <= 36 && congLevel <= 1 &&
                    ctx->idrRecoveryPending.exchange(false, std::memory_order_acq_rel));
                if (ep.isKeyFrame && !sendKeyRedundantPass)
                {
                    ctx->idrRecoveryPending.store(false, std::memory_order_relaxed);
                }
                const int passCount = sendKeyRedundantPass ? 2 : 1;

                if (ep.isKeyFrame && !isRelayRoute)
                {
                    std::lock_guard<std::mutex> kl(ctx->keyNackMutex);
                    auto& key = ctx->lastKeyCache;
                    key.frameId = frameId;
                    key.codecId = ep.codecId;
                    key.width = job.width;
                    key.height = job.height;
                    key.colorFlags = job.colorFlags;
                    key.captureTimeUs = job.captureTimeUs;
                    key.maxChunkPayload = maxChunkPayload;
                    key.totalChunks = static_cast<uint16_t>(totalChunks);
                    key.totalRetransmittedChunks = 0;
                    if (totalChunks >= 2) key.data.assign(payload.begin(), payload.end());
                    else key.data.clear();
                    ctx->pendingKeyNacks.clear();
                    ctx->lastKeyFrameEmitMs.store(NowMillis(), std::memory_order_relaxed);
                }

                for (int pass = 0; pass < passCount && OnPath(job); ++pass)
                {
                    const auto failuresBeforePass = failures;
                    for (size_t ci = 0; ci < totalChunks; ++ci)
                    {
                        if (!OnPath(job)) break;
                        size_t offset = ci * maxChunkPayload;
                        size_t sliceLen = std::min(maxChunkPayload, payload.size() - offset);

                        startup.Wait(ci);
                        if (paceWan)
                        {
                            Pace(sizeof(proto::VideoChunkHeader) + sliceLen,
                                          wanRateKbps, ipv6);
                        }

                        chunkBuf.resize(sizeof(proto::VideoChunkHeader) + sliceLen);
                        auto* hdr = reinterpret_cast<proto::VideoChunkHeader*>(chunkBuf.data());
                        memset(hdr, 0, sizeof(*hdr));
                        hdr->frameId = frameId;
                        hdr->chunkIndex = static_cast<uint16_t>(ci);
                        hdr->totalChunks = static_cast<uint16_t>(totalChunks);
                        hdr->codecId = static_cast<uint8_t>(ep.codecId);
                        hdr->isKeyFrame = ep.isKeyFrame ? 1 : 0;
                        hdr->width = job.width;
                        hdr->height = job.height;
                        hdr->colorFlags = job.colorFlags;
                        hdr->captureTimeUs = job.captureTimeUs;
                        memcpy(chunkBuf.data() + sizeof(proto::VideoChunkHeader), payload.data() + offset,
                               sliceLen);

                        const bool accepted = SendPacket(job, proto::AppPacketType::VideoChunk);
                        if (accepted && ci == 0 && waitingForPipelineKeyframe && !firstFrameLogged)
                            firstChunkSentUs = NowMicros();
                        if (!accepted && isRelayRoute)
                        {
                            waitingForPipelineKeyframe = true;
                            ctx->idrRecoveryPending.store(true, std::memory_order_release);
                            const auto now = NowMillis();
                            if (!lastRelayResyncMs || now - lastRelayResyncMs >= 100)
                            {
                                lastRelayResyncMs = now;
                                ctx->Encoder().ForceKeyFrame();
                                OSM_LOG_WARN("Relay video frame %u rejected at chunk %zu/%zu, requesting local IDR",
                                             frameId, ci + 1, totalChunks);
                            }
                            break;
                        }
                    }
                    if (waitingForPipelineKeyframe && failures == failuresBeforePass &&
                        OnPath(job))
                    {
                        waitingForPipelineKeyframe = false;
                        // All data chunks were accepted. Exclude optional parity
                        // and redundant passes from time to the first keyframe.
                        if (!firstFrameLogged && !firstFrameSentUs) firstFrameSentUs = NowMicros();
                    }

                    size_t pi = 0;
                    for (const auto& blk : fecPlan.blocks)
                    {
                        if (pi >= parityTotal || !OnPath(job)) break;
                        for (uint8_t j = 0; j < blk.parityCount; ++j, ++pi)
                        {
                            if (!OnPath(job)) break;
                            const size_t shardBytes = fecPlan.shardBytes;
                            startup.Wait(totalChunks + pi);
                            if (paceWan)
                            {
                                Pace(sizeof(proto::VideoFecHeader) + shardBytes, wanRateKbps, ipv6);
                            }

                            chunkBuf.resize(sizeof(proto::VideoFecHeader) + shardBytes);
                            auto* fh = reinterpret_cast<proto::VideoFecHeader*>(chunkBuf.data());
                            memset(fh, 0, sizeof(*fh));
                            fh->frameId = frameId;
                            fh->totalChunks = static_cast<uint16_t>(totalChunks);
                            fh->blockStart = blk.start;
                            fh->blockDataCount = blk.dataCount;
                            fh->blockParityCount = blk.parityCount;
                            fh->parityIndex = j;
                            fh->codecId = static_cast<uint8_t>(ep.codecId);
                            fh->isKeyFrame = ep.isKeyFrame ? 1 : 0;
                            fh->colorFlags = job.colorFlags;
                            fh->width = job.width;
                            fh->height = job.height;
                            fh->shardBytes = static_cast<uint16_t>(shardBytes);
                            fh->frameBytes = static_cast<uint32_t>(payload.size());
                            fh->captureTimeUs = job.captureTimeUs;
                            memcpy(chunkBuf.data() + sizeof(proto::VideoFecHeader),
                                   fecPlan.parity.data() + pi * shardBytes, shardBytes);

                            SendPacket(job, proto::AppPacketType::VideoFecChunk);
                        }
                    }
                    if (pass + 1 < passCount && OnPath(job))
                    {
                        const uint64_t passGapEndUs = NowMicros() + (isLanRoute ? 600ULL : 8000ULL);
                        timer.WaitUntilUs(passGapEndUs);
                    }
                }

                if (!OnPath(job)) break;
                if (isRelayRoute && waitingForPipelineKeyframe)
                {
                    ctx->droppedFrames.fetch_add(1, std::memory_order_relaxed);
                    continue;
                }
                if (waitingForPipelineKeyframe) ctx->Encoder().ForceKeyFrame();
                if (job.updated && !sentAnyPacket) ctx->framesEncodedWindow.fetch_add(1);
                ctx->totalEncodedFrames.fetch_add(1);
                {
                    std::lock_guard lock(statsMutex);
                    stats.fecParity += static_cast<uint32_t>(parityTotal);
                    stats.videoBytes += payload.size();
                    stats.parityBytes += parityTotal * fecPlan.shardBytes;
                    stats.maxFrameBytes = std::max(stats.maxFrameBytes, payload.size());
                    if (ep.isKeyFrame)
                    {
                        ++stats.idrCount;
                        stats.maxKeyBytes = std::max(stats.maxKeyBytes, payload.size());
                    }
                }
                if (ep.isKeyFrame)
                {
                    ctx->lastKeyFrameEmitMs.store(NowMillis(), std::memory_order_relaxed);
                    if (qsvRecoveryPending && !waitingForPipelineKeyframe)
                    {
                        qsvRecoveryPending = false;
                        {
                            std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                            ctx->lastActionMsg = "VIDEO_ENCODER_RECOVERED";
                            ++ctx->lastActionSeq;
                        }
                        NotifyHostStatusDirty(ctx);
                        OSM_LOG_INFO("Host video encoding recovered on %s",
                                     ctx->Encoder().GetEncoderName().c_str());
                    }
                }
                sentAnyPacket = true;
            }
            if (firstFrameSentUs)
            {
                firstFrameLogged = true;
                OSM_LOG_INFO("Host first keyframe sent (sessionMs=%.2f captureMs=%.2f handoffMs=%.2f "
                             "encodeMs=%.2f queueMs=%.2f sendMs=%.2f captureToSendMs=%.2f "
                             "firstChunkMs=%.2f prepareMs=%.2f codecMs=%.2f prefetchedGdi=%d)",
                             (firstFrameSentUs - ctx->sessionStartUs) / 1000.0,
                             (job.captureEndUs - job.captureStartUs) / 1000.0,
                             (job.encodeStartUs - job.captureEndUs) / 1000.0,
                             (job.encodedUs - job.encodeStartUs) / 1000.0,
                             (sendStartUs - job.encodedUs) / 1000.0,
                             (firstFrameSentUs - sendStartUs) / 1000.0,
                             (firstFrameSentUs - job.captureStartUs) / 1000.0,
                             firstChunkSentUs ? (firstChunkSentUs - ctx->sessionStartUs) / 1000.0 : -1.0,
                             (job.preparedUs - job.encodeStartUs) / 1000.0,
                             (job.encodedUs - job.preparedUs) / 1000.0, job.prefetchedGdi ? 1 : 0);
            }
            if (sentAnyPacket)
            {
                if (!waitingForPipelineKeyframe && !(job.colorFlags & proto::kVideoFlagDesktopPair) &&
                    ctx->captureDisplayIndex.load() != job.frameDisplay)
                {
                    {
                        std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                        ctx->displayFirstFrameId = firstFrameId;
                        ctx->captureDisplayIndex.store(job.frameDisplay);
                    }
                    NotifyHostStatusDirty(ctx, true);
                }
                const uint64_t sendElapsedUs = NowMicros() - sendStartUs;
                if (!isLanRoute && sendElapsedUs >= 25000ULL)
                {
                    lastSendOverrunMs.store(NowMillis(), std::memory_order_relaxed);
                }
                std::lock_guard lock(statsMutex);
                stats.queued.Record(sendStartUs - job.encodedUs);
                stats.send.Record(sendElapsedUs);
                stats.sendFailures += failures;
            }
            else if (failures)
            {
                std::lock_guard lock(statsMutex);
                stats.sendFailures += failures;
            }
        }

        std::atomic<uint64_t> trafficBytes{0};
        std::atomic<uint64_t> lastFailureMs{0};
        std::atomic<uint64_t> lastSendOverrunMs{0};
        std::atomic<bool> cancel{false};
        bool qsvRecoveryPending = false;

    private:
        void Pace(size_t appPayloadBytes, uint64_t paceRateKbps, bool ipv6)
        {
            timer.WaitUntilUs(wanPacer.nextSendUs);
            const uint64_t ipUdpBytes = ipv6 ? 48ULL : 28ULL;
            const uint64_t wireBytes = appPayloadBytes + sizeof(proto::EncryptedFrameHeader) + ipUdpBytes;
            wanPacer.ScheduleNext(NowMicros(), wireBytes, paceRateKbps);
        }

        bool SendPacket(const HostVideoDelivery& job, proto::AppPacketType type)
        {
            if (!OnPath(job)) return false;
            if (ctx->transport->SendEncrypted(type, chunkBuf.data(), chunkBuf.size()))
            {
                ctx->bytesSentWindow.fetch_add(chunkBuf.size());
                trafficBytes.fetch_add(chunkBuf.size(), std::memory_order_relaxed);
                return true;
            }
            ++failures;
            ctx->videoFec.Reset();
            lastFailureMs.store(NowMillis(), std::memory_order_relaxed);
            return false;
        }

        void Repair(const HostVideoDelivery& job)
        {
            std::deque<HostSessionContext::PendingKeyNackRequest> nacksToServe;
            const auto& keySnap = ctx->lastKeyCache;
            {
                std::lock_guard<std::mutex> kl(ctx->keyNackMutex);
                if (ctx->pendingKeyNacks.empty()) return;
                if (ctx->lastKeyCache.data.empty())
                {
                    ctx->pendingKeyNacks.clear();
                    return;
                }
                nacksToServe.swap(ctx->pendingKeyNacks);
            }
            constexpr uint32_t kMaxRetxChunksPerKeyFrame = 256U;
            const int32_t routeNow = job.route;
            const bool isLanNow = (routeNow == static_cast<int32_t>(TransportRoute::LanIPv4));
            const bool isRelayNow = (routeNow == static_cast<int32_t>(TransportRoute::CloudRelay));
            const int32_t congNow = ctx->congestionLevel.load(std::memory_order_relaxed);
            const bool paceNack = !isLanNow && !isRelayNow;
            const bool ipv6 = routeNow == static_cast<int32_t>(TransportRoute::PublicIPv6);
            const uint32_t maxPerPass = isLanNow ? 64U : (congNow >= 2 ? 20U : 32U);
            const uint64_t nackRateKbps = video::WanPacingRateKbps(job.bitrateKbps, congNow);
            const uint64_t nackPassCapUs = NowMicros() + 60000ULL;
            std::vector<uint8_t> seenChunk(keySnap.totalChunks, 0);
            uint32_t retxCount = 0;
            uint32_t retransmits = 0;
            uint64_t nextLanSendUs = NowMicros();
            for (const auto& req : nacksToServe)
            {
                if (req.frameId != keySnap.frameId || keySnap.totalChunks == 0) continue;
                for (uint16_t ci : req.chunkIndices)
                {
                    if (!OnPath(job)) return;
                    if (retxCount >= maxPerPass) break;
                    if (keySnap.totalRetransmittedChunks + retxCount >= kMaxRetxChunksPerKeyFrame) break;
                    if (ci >= keySnap.totalChunks || seenChunk[ci]) continue;
                    seenChunk[ci] = 1;
                    const size_t offset = static_cast<size_t>(ci) * keySnap.maxChunkPayload;
                    if (offset >= keySnap.data.size()) continue;
                    const size_t sliceLen = std::min(keySnap.maxChunkPayload, keySnap.data.size() - offset);

                    if (paceNack)
                    {
                        if (wanPacer.ReadyAt(NowMicros()) >= nackPassCapUs) break;
                        Pace(sizeof(proto::VideoChunkHeader) + sliceLen, nackRateKbps, ipv6);
                    }
                    else if (isLanNow && retxCount > 0)
                    {
                        nextLanSendUs += 90ULL;
                        for (;;)
                        {
                            const uint64_t nowU = NowMicros();
                            if (nowU >= nextLanSendUs) break;
                            if (nextLanSendUs - nowU > 60ULL) SwitchToThread();
                            else YieldProcessor();
                        }
                    }

                    chunkBuf.resize(sizeof(proto::VideoChunkHeader) + sliceLen);
                    auto* hdr = reinterpret_cast<proto::VideoChunkHeader*>(chunkBuf.data());
                    memset(hdr, 0, sizeof(*hdr));
                    hdr->frameId = keySnap.frameId;
                    hdr->chunkIndex = ci;
                    hdr->totalChunks = keySnap.totalChunks;
                    hdr->codecId = static_cast<uint8_t>(keySnap.codecId);
                    hdr->isKeyFrame = 1;
                    hdr->width = keySnap.width;
                    hdr->height = keySnap.height;
                    hdr->colorFlags = keySnap.colorFlags;
                    hdr->captureTimeUs = keySnap.captureTimeUs;
                    memcpy(chunkBuf.data() + sizeof(proto::VideoChunkHeader), keySnap.data.data() + offset,
                           sliceLen);

                    if (SendPacket(job, proto::AppPacketType::VideoChunk)) ++retransmits;
                    ++retxCount;
                }
                if (retxCount >= maxPerPass) break;
            }
            if (retxCount > 0)
            {
                {
                    std::lock_guard lock(statsMutex);
                    stats.keyNackRetx += retransmits;
                    stats.sendFailures += failures;
                }
                std::lock_guard<std::mutex> kl(ctx->keyNackMutex);
                ctx->lastKeyCache.totalRetransmittedChunks += retxCount;
            }
        }

        HostSessionContext* ctx;
        bool waitingForPipelineKeyframe = true;
        bool firstFrameLogged = false;
        uint64_t lastRelayResyncMs = 0;
        uint32_t failures = 0;
        ScopedHighResTimer timer;
        video::WanPacketPacer wanPacer;
        video::VideoFecPlan fecPlan;
        std::vector<uint8_t> chunkBuf;
        std::mutex statsMutex;
        Stats stats;
    };

    class HostVideoPipeline
    {
    public:
        struct Completion
        {
            bool timedOut = false;
            bool ok = false;
            bool updated = false;
            bool pq = false;
            uint32_t packets = 0;
            uint64_t startedUs = 0;
            uint64_t preparedUs = 0;
            uint64_t encodedUs = 0;
        };

        explicit HostVideoPipeline(HostSessionContext* ctx)
            : sender(ctx), session(ctx), worker(&ctx->primaryWorker),
              delivery([this](HostVideoDelivery& job) { sender.Deliver(job); }, SetVideoPriority)
        {
        }

        ~HostVideoPipeline()
        {
            Cancel();
        }

        void Cancel()
        {
            sender.cancel.store(true, std::memory_order_release);
            if (pending && !WaitForCompletion()) session->reconfigNeeded.store(true);
            delivery.Wait();
            pending = false;
            pendingBitrate = 0;
        }

        void Reset()
        {
            Cancel();
            sender.Reset();
        }

        void UpdateBitrate(int kbps)
        {
            auto& encoder = worker->codec;
            if (!encoder.SupportsRuntimeBitrate()) return;
            if (pending) pendingBitrate = kbps;
            else encoder.UpdateBitrate(kbps);
        }

        void RequestRepair(int32_t route, uint32_t migration, int32_t bitrateKbps, bool privacyActive)
        {
            HostVideoDelivery repair;
            repair.privacyActive = privacyActive;
            repair.route = route;
            repair.migration = migration;
            repair.bitrateKbps = bitrateKbps;
            delivery.Submit(std::move(repair));
        }

        bool Parallel() const { return worker->stage.Threaded() && worker->codec.CanPipelineEncoding(); }
        bool AsyncDelivery() const { return delivery.Threaded(); }
        bool WaitingToSend() const { return handingOff.load(std::memory_order_acquire); }

        void Submit(HostVideoDelivery&& job, const CapturedFrame& frame, AVPixelFormat inputFormat)
        {
            pending = true;
            completion = {};
            completion.updated = frame.updated;
            completion.pq = frame.isHdr10Pq;
            completion.startedUs = NowMicros();
            job.encodeStartUs = completion.startedUs;
            const bool ready = worker->codec.PrepareFrame(frame.pixels.data(), frame.stride, inputFormat,
                                                          frame.pixelRevision, frame.yuv420Texture.Get());
            completion.preparedUs = NowMicros();
            job.preparedUs = completion.preparedUs;
            if (!ready)
            {
                completion.encodedUs = completion.preparedUs;
                return;
            }
            if (Parallel())
            {
                worker->recipient.store(this, std::memory_order_release);
                worker->stage.Submit(std::move(job));
            }
            else Complete(job, worker->codec.EncodePreparedFrame(job.packets, true));
        }

        bool Take(Completion& result)
        {
            if (!pending) return false;
            if (WaitForCompletion()) result = completion;
            else result.timedOut = true;
            pending = false;
            if (pendingBitrate > 0 && !result.timedOut) worker->codec.UpdateBitrate(pendingBitrate);
            pendingBitrate = 0;
            return true;
        }

        HostVideoSender sender;
        bool systemNvencBlocked = false;

    private:
        friend struct HostEncodeWorker;

        bool WaitForCompletion()
        {
            if (!worker->codec.IsNvenc() || session->recoveryWorkers.back())
            {
                worker->stage.Wait();
                return true;
            }
            const unsigned budgetMs = session->totalEncodedFrames.load(std::memory_order_relaxed) < 4 ? 750 :
                (session->recoveryWorkers.front() ? 350 : 500);
            if (worker->stage.WaitFor(std::chrono::milliseconds(budgetMs))) return true;
            if (!worker->recipient.exchange(nullptr, std::memory_order_acq_rel))
            {
                worker->stage.Wait();
                return true;
            }
            if (!session->sharedNvencDevice.load(std::memory_order_relaxed)) systemNvencBlocked = true;
            OSM_LOG_WARN("NVENC worker exceeded %ums, isolating previous encoder (systemInput=%d)",
                         budgetMs, systemNvencBlocked ? 1 : 0);
            worker->codec.ReportNvencStall(false);
            sender.cancel.store(true, std::memory_order_release);
            delivery.Wait();
            auto& next = session->recoveryWorkers[session->recoveryWorkers.front() ? 1 : 0];
            next = std::make_unique<HostEncodeWorker>();
            next->codec.InheritCompatibility(worker->codec);
            worker = next.get();
            session->activeWorker.store(worker, std::memory_order_release);
            session->sharedNvencDevice.store(false, std::memory_order_relaxed);
            return false;
        }

        void Complete(HostVideoDelivery& job, bool ok)
        {
            completion.ok = ok;
            completion.encodedUs = NowMicros();
            if (!completion.ok || job.packets.empty()) return;
            completion.packets = static_cast<uint32_t>(job.packets.size());
            job.encodedUs = completion.encodedUs;
            if (session->callbacks.onVideoFrame)
            {
                bool accepted = true;
                for (const auto& packet : job.packets)
                {
                    auto bytes = packet.Bytes();
                    if (bytes.empty() || session->callbacks.onVideoFrame(bytes.data(), static_cast<int32_t>(bytes.size()),
                            static_cast<int32_t>(packet.codecId), packet.isKeyFrame ? 1 : 0,
                            job.width, job.height, job.colorFlags, job.captureTimeUs) == 0)
                    {
                        accepted = false;
                        break;
                    }
                }
                if (accepted) return;
            }
            if (!sender.OnPath(job)) return;
            handingOff.store(true, std::memory_order_release);
            delivery.Submit(std::move(job));
            handingOff.store(false, std::memory_order_release);
        }

        HostSessionContext* const session;
        HostEncodeWorker* worker;
        Completion completion;
        std::atomic<bool> handingOff{false};
        bool pending = false;
        int pendingBitrate = 0;
        video::VideoStage<HostVideoDelivery> delivery;
    };

    void HostEncodeWorker::Encode(HostVideoDelivery& job)
    {
        const bool ok = codec.EncodePreparedFrame(job.packets, true);
        if (auto* pipeline = recipient.exchange(nullptr, std::memory_order_acq_rel))
        {
            pipeline->Complete(job, ok);
            return;
        }
        job.packets.clear();
        codec.ReportNvencStall(false);
        codec.Shutdown();
        OSM_LOG_INFO("Retired NVENC worker released, late frame discarded");
    }

    void HostVideoLoop(HostSessionContext* ctx)
    {
        const uint64_t videoThreadStartUs = NowMicros();
        HostVideoProgress::Scope videoThread(ctx->videoLoopProgress, "startup");
        ScopedHighResTimer hiResTimer;
        SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_ABOVE_NORMAL);
        const bool physicalDisplay = !ctx->isExtendedDisplay;
        const bool wakeDisplayEnabled = physicalDisplay && (ctx->config.wakeDisplayOnConnect != 0);
        ScopedDisplayKeepAlive displayKeepAlive(wakeDisplayEnabled);
        if (wakeDisplayEnabled) HostSystemAgent::WakeDisplay(false);
        ctx->injector.SetVirtualDevices(&ctx->virtualUsb);
        ctx->audio.SetVirtualDevices(&ctx->virtualUsb);
        if (g_StalledQsvStops.load() != 0 && IsAutoGpuId(ctx->preferredEncoderGpuId) &&
            ctx->config.encoderPreference != 2)
        {
            ctx->Encoder().ExcludeEncoderForSession("h264_qsv");
            ctx->Encoder().ExcludeEncoderForSession("hevc_qsv");
            ctx->Encoder().ExcludeEncoderForSession("av1_qsv");
            OSM_LOG_WARN("Previous QSV video thread is still stopping, skipping QSV for this session");
        }

        int32_t activeFps = 60;
        int32_t requestedFps = 60;
        int32_t lastRequestedEncoderFps = activeFps;
        int32_t configuredBitrateKbps = 20000;
        int32_t effectiveBitrateKbps = 20000;
        int32_t previousRoute = ctx->transport->GetTransportRoute();
        uint32_t previousMigration = ctx->transport->GetPathMigrationCount();
        bool pipelineInitialized = false;
        std::optional<HostDisplayMirror> mirror;
        if (ctx->allowMirroring)
            mirror.emplace(ctx->capture, ctx->privacyScreen.ActiveFlag(), ctx->stopFlag);
        HostVideoPipeline pipeline(ctx);
        bool sharedNvenc = false;
        bool rebindOnRecovery = false;
        bool temporaryGdiInput = false;
        uint64_t boundDuplication = 0;
        uint32_t slowNvencFrames = 0;
        uint64_t pipelineGeneration = 0;
        uint64_t lastFeedbackSeq = 0;
        uint64_t lastFeedbackMs = 0;
        uint32_t currentLossPermille = 0;
        uint32_t baselineRttMs = 0;
        uint32_t highRttMildStreak = 0;
        uint32_t highRttSevereStreak = 0;
        uint64_t lastCongestionCutMs = 0;
        int32_t wanLossEpisodeKbps = 0;
        uint32_t wanLossEpisodePermille = 0;
        uint32_t wanPathLossPermille = 0;
        bool ipv6LossRecovery = false;
        uint64_t cleanSinceMs = 0;
        video::VideoBitrateProbe bitrateProbe;
        video::RelayRateGuard relayGuard;
        uint64_t lastRelayPressureMs = 0;
        uint64_t lastBitrateReopenMs = 0;
        uint64_t lastDrainSkipMs = 0;
        uint64_t lastIdleEncodeMs = 0;
        video::LanDesktopRefresh desktopRefresh;
        int activeWanProfile = video::kWanFullProfile;
        video::VideoMode h264RecoveryLimit{};
        int32_t drainSkipFrames = 0;
        bool lastPrivacyActivity = false;
        bool lastEncodedSecureDesktop = false;
        bool lastRequestedHdr = false;
        int lastHdrDisplay = -1;
        video::VideoMode lastHdrRequestMode{};
        bool hdrFallback = false;
        int hdrFpsLimit = 0;
        uint64_t hdrUnavailableSinceMs = 0;
        uint64_t hdrSlowSinceUs = 0;
        unsigned slowHdrFrames = 0;
        bool allowGpuEncoderInput =
            (GetAdvancedTuning().hostGpuZeroCopyEncode.load(std::memory_order_relaxed) != 0);
        bool allowHdrGpuEncoderInput = allowGpuEncoderInput;
        std::string pipelineFailReason;

        const auto endForPipelineFailure = [&]
        {
            const std::string failReason = pipelineFailReason.empty()
                ? "HOST_ENCODER_INIT_FAILED" : pipelineFailReason;
            {
                std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                ctx->fatalEndReason = failReason;
            }
            if (ctx->callbacks.onEnded)
            {
                ctx->callbacks.onEnded(-1, failReason.c_str());
            }
        };

        std::wstring captureTargetName;
        const int32_t configuredFpsLimit = GetConfiguredHostFpsLimit(ctx->config);
        const auto updateCaptureFpsLimit = [&](std::optional<int32_t> refreshLimit)
        {
            const int32_t limit = std::min(configuredFpsLimit, refreshLimit.value_or(configuredFpsLimit));
            std::lock_guard<std::mutex> lock(ctx->cfgMutex);
            if (ctx->activeDisplayIndex != ctx->capture.GetDisplayIndex() ||
                (!ctx->isExtendedDisplay && ctx->sessionDisplayName != captureTargetName) ||
                ctx->desktopPairRequested != ctx->capture.IsDesktopPair() || ctx->captureFpsLimit == limit)
                return false;
            ctx->captureFpsLimit = limit;
            return true;
        };

        std::wstring attemptedVirtualName;
        bool attemptedDesktopPair = false;
        auto openPipeline = [&](bool forceInitCapture, int32_t bitrateOverrideKbps, bool allowProfileIncrease) -> bool
        {
            HostVideoProgress::Scope step(ctx->videoLoopProgress, "configure");
            pipeline.Reset();
            ctx->sharedNvencDevice.store(false, std::memory_order_relaxed);
            ++pipelineGeneration;
            pipelineFailReason.clear();
            int dispIdx = 0;
            bool capCursor = false;
            bool sessionVirtualSelected = false;
            bool desktopPairRequested = false;
            uint32_t desktopPairRequestId = 0;
            std::wstring targetDeviceName;
            HostVideoSettings settings;
            {
                std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                dispIdx = ctx->activeDisplayIndex;
                settings = ctx->videoSettings;
                sessionVirtualSelected = IsSessionVirtualDisplaySelected(ctx);
                desktopPairRequested = ctx->desktopPairRequested && !sessionVirtualSelected;
                desktopPairRequestId = ctx->desktopPairRequestId;
                targetDeviceName = ctx->isExtendedDisplay ? ctx->targetDisplayDeviceName : ctx->sessionDisplayName;
                ApplyHostMouseModeLocked(ctx);
                capCursor = ShouldCaptureHostCursor(ctx);
            }
            if (mirror && ctx->allowMirroring && !desktopPairRequested && !sessionVirtualSelected && !mirror->Failed())
            {
                const int previous = dispIdx;
                if (mirror->Configure(ctx->config, settings.width, settings.height, settings.fps, dispIdx, targetDeviceName))
                {
                    std::lock_guard lock(ctx->cfgMutex);
                    ctx->mirroredIndex = mirror->Active() ? dispIdx : -1;
                    if (ctx->activeDisplayIndex != previous || ctx->stopFlag || !ctx->allowMirroring)
                        return false;
                    ctx->sessionDisplayName = targetDeviceName;
                    ctx->activeDisplayIndex = dispIdx;
                    ctx->captureFpsLimit = 0;
                    forceInitCapture = true;
                }
                if (mirror->Selected(dispIdx))
                {
                    targetDeviceName = mirror->Source();
                    std::lock_guard lock(ctx->cfgMutex);
                    if (ctx->activeDisplayIndex == dispIdx) ctx->sessionDisplayName = targetDeviceName;
                }
            }
            attemptedVirtualName = sessionVirtualSelected ? targetDeviceName : std::wstring{};
            attemptedDesktopPair = false;

            const auto captureInitUs = NowMicros();
            const bool displayChanged =
                dispIdx != ctx->capture.GetDisplayIndex() || targetDeviceName != captureTargetName;
            if (forceInitCapture || displayChanged || desktopPairRequested != ctx->capture.IsDesktopPair())
            {
                LUID previousAdapter{};
                uint32_t previousVendor = 0;
                const bool hadPreviousAdapter = pipelineInitialized && displayChanged && !settings.hdr &&
                    GetD3D11DeviceAdapterInfo(ctx->capture.GetDevice(), previousAdapter, previousVendor);
                const auto requestedDeviceName = targetDeviceName;
                ctx->captureDisplayIndex.store(-1);
                const bool paired = desktopPairRequested && ctx->capture.InitializeDesktopPair(dispIdx);
                if (!paired && !ctx->capture.Initialize(dispIdx, capCursor, targetDeviceName))
                {
                    if ((!mirror || !mirror->Selected(dispIdx)) && !sessionVirtualSelected && !ctx->isExtendedDisplay &&
                        (ctx->targetDisplayDeviceName.empty() || targetDeviceName != ctx->targetDisplayDeviceName) &&
                        (dispIdx != 0 || !targetDeviceName.empty()) && ctx->capture.Initialize(0, capCursor))
                    {
                        targetDeviceName.clear();
                    }
                    else
                    {
                        pipelineFailReason = "HOST_CAPTURE_INIT_FAILED";
                        return false;
                    }
                }
                captureTargetName = std::move(targetDeviceName);
                if (hadPreviousAdapter)
                {
                    LUID adapter{};
                    uint32_t vendor = 0;
                    if (GetD3D11DeviceAdapterInfo(ctx->capture.GetDevice(), adapter, vendor) &&
                        vendor == 0x8086 && !LuidsEqual(adapter, previousAdapter) &&
                        ctx->Encoder().EnableQsvCompatibility())
                    {
                        OSM_LOG_INFO("Capture moved to an Intel GPU, enabled QSV compatibility for this session");
                    }
                }
                {
                    std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                    if (!paired && ctx->desktopPairRequestId == desktopPairRequestId)
                        ctx->desktopPairRequested = false;
                    if (ctx->desktopPairActive.exchange(paired, std::memory_order_relaxed) != paired)
                        ctx->captureFpsLimit = 0;
                    ApplyHostMouseModeLocked(ctx);
                    if (ctx->activeDisplayIndex == dispIdx &&
                        (ctx->isExtendedDisplay || ctx->sessionDisplayName == requestedDeviceName))
                    {
                        ctx->activeDisplayIndex = ctx->capture.GetDisplayIndex();
                        if (!ctx->isExtendedDisplay) ctx->sessionDisplayName = captureTargetName;
                    }
                }
                ctx->injector.SetTargetDisplayRect(ctx->capture.GetDesktopRect());
                ctx->textFocus.SetDisplayRect(ctx->capture.GetDesktopRect());
            }
            const auto captureReadyUs = NowMicros();
            attemptedDesktopPair = ctx->capture.IsDesktopPair();
            if (mirror && mirror->Selected(dispIdx) && !ctx->capture.HasDesktopDuplication())
            {
                pipelineFailReason = "HOST_CAPTURE_INIT_FAILED";
                return false;
            }

            ctx->injector.SetEnabled(ctx->config.allowInputControl != 0);
            ctx->capture.RefreshOutputHdrState();
            const bool hostHdr = ctx->capture.IsOutputHdr();
            const int hdrDisplay = ctx->capture.GetDisplayIndex();
            const video::VideoMode hdrRequestMode{settings.width, settings.height, settings.fps};
            if (settings.hdr != lastRequestedHdr || hostHdr != ctx->lastHostHdr || hdrDisplay != lastHdrDisplay ||
                hdrRequestMode.width != lastHdrRequestMode.width || hdrRequestMode.height != lastHdrRequestMode.height ||
                hdrRequestMode.fps != lastHdrRequestMode.fps)
            {
                hdrFallback = false;
                hdrFpsLimit = 0;
                hdrUnavailableSinceMs = 0;
                hdrSlowSinceUs = 0;
                slowHdrFrames = 0;
            }
            lastRequestedHdr = settings.hdr;
            lastHdrDisplay = hdrDisplay;
            lastHdrRequestMode = hdrRequestMode;
            ctx->lastHostHdr = hostHdr;

            int capW = ctx->capture.GetWidth();
            int capH = ctx->capture.GetHeight();

            int codecPref = ctx->clientProfile.codecPreference != 0
                                ? ctx->clientProfile.codecPreference
                                : ctx->config.codecPreference;


            const int32_t routeAtOpen = ctx->transport->GetTransportRoute();
            const bool isWanOrRelay =
                (routeAtOpen != static_cast<int32_t>(TransportRoute::LanIPv4));
            const bool allowIntraRefresh = ctx->clientSupportsFec.load(std::memory_order_relaxed) &&
                GetAdvancedTuning().hostFecMode.load(std::memory_order_relaxed) != 1;
            const bool isRelay = routeAtOpen == static_cast<int32_t>(TransportRoute::CloudRelay);
            const bool isWanP2p =
                (routeAtOpen == static_cast<int32_t>(TransportRoute::P2pIPv4) ||
                 routeAtOpen == static_cast<int32_t>(TransportRoute::PublicIPv6));
            int32_t openBitrateKbps = settings.bitrateKbps;
            bool preserveCongestion = false;
            if (bitrateOverrideKbps > 0)
            {
                openBitrateKbps = bitrateOverrideKbps;
                preserveCongestion = true;
            }
            else if (!pipelineInitialized || routeAtOpen != previousRoute)
            {
                if (isWanP2p || isRelay) openBitrateKbps = video::StartWanBitrateKbps(settings.bitrateKbps);
            }
            else
            {
                openBitrateKbps = video::UpdateBitrateLimit(effectiveBitrateKbps, configuredBitrateKbps,
                    settings.bitrateKbps, !isWanOrRelay && ctx->congestionLevel.load(std::memory_order_relaxed) == 0);
                if (openBitrateKbps != effectiveBitrateKbps) bitrateProbe.Reset(NowMillis());
                preserveCongestion = true;
            }
            openBitrateKbps = std::min(openBitrateKbps, settings.bitrateKbps);
            const int nextWanProfile = isWanP2p
                ? video::SelectWanVideoProfile(activeWanProfile, openBitrateKbps, allowProfileIncrease,
                                               settings.bitrateKbps)
                : video::kWanFullProfile;
            int maxW = settings.width;
            int maxH = settings.height;
            const auto orientBox = [&](int& width, int& height)
            {
                if (width > 0 && height > 0 && capW != capH && (width < height) != (capW < capH))
                    std::swap(width, height);
            };
            const auto limitAxis = [](int current, int limit)
            {
                if (limit <= 0) return current;
                return current > 0 ? std::min(current, limit) : limit;
            };
            orientBox(maxW, maxH);
            if (attemptedDesktopPair)
            {
                int referenceW = 0, referenceH = 0;
                ctx->capture.GetDesktopPairReferenceSize(referenceW, referenceH);
                const double perDisplayScale = std::min({1.0,
                    maxW > 0 ? static_cast<double>(maxW) / referenceW : 1.0,
                    maxH > 0 ? static_cast<double>(maxH) / referenceH : 1.0});
                maxW = std::max(2, static_cast<int>(capW * perDisplayScale));
                maxH = std::max(2, static_cast<int>(capH * perDisplayScale));
            }
            int hostMaxW = ctx->config.maxWidth;
            int hostMaxH = ctx->config.maxHeight;
            orientBox(hostMaxW, hostMaxH);
            maxW = limitAxis(maxW, hostMaxW);
            maxH = limitAxis(maxH, hostMaxH);
            int streamMaxW = video::kMaxStreamWidth;
            int streamMaxH = video::kMaxStreamHeight;
            orientBox(streamMaxW, streamMaxH);
            maxW = limitAxis(maxW, streamMaxW);
            maxH = limitAxis(maxH, streamMaxH);
            int outFps = settings.fps;
            const auto refreshLimit = GetCaptureRefreshLimit(ctx->capture);
            if (refreshLimit && outFps > *refreshLimit)
            {
                OSM_LOG_INFO("Clamping host encode fps %d -> %d to match display refresh rate",
                             outFps, *refreshLimit);
                outFps = *refreshLimit;
            }
            if (nextWanProfile < video::kWanFullProfile)
            {
                const auto& profile = video::kWanVideoProfiles[nextWanProfile];
                int profileW = profile.width;
                int profileH = profile.height;
                orientBox(profileW, profileH);
                maxW = limitAxis(maxW, profileW);
                maxH = limitAxis(maxH, profileH);
                outFps = std::min(outFps, profile.fps);
            }
            const double scale = std::min({
                1.0, maxW > 0 ? static_cast<double>(maxW) / capW : 1.0,
                maxH > 0 ? static_cast<double>(maxH) / capH : 1.0});
            const int outW = std::max(2, static_cast<int>(capW * scale) & ~1);
            const int outH = std::max(2, static_cast<int>(capH * scale) & ~1);
            video::VideoMode mode{outW, outH, outFps};
            if ((codecPref == 0 || codecPref == 1) && h264RecoveryLimit.width > 0)
            {
                mode = video::FitVideoMode(mode, h264RecoveryLimit.width, h264RecoveryLimit.height);
                mode.fps = std::min(mode.fps, h264RecoveryLimit.fps);
            }
            const auto attemptedMode = mode;
            temporaryGdiInput = (sharedNvenc || temporaryGdiInput) && ctx->capture.WaitingForDesktop();
            const auto openEncoder = [&](bool hdr)
            {
                const auto open = [&](const video::VideoMode& candidate)
                {
                    return ctx->Encoder().Initialize(capW, capH, candidate.width, candidate.height, candidate.fps,
                                                   openBitrateKbps, codecPref, ctx->config.encoderPreference,
                                                   hdr, settings.yuv444, ctx->capture.GetDevice(), ctx->preferredEncoderGpuId,
                                                   !temporaryGdiInput && (hdr ? allowHdrGpuEncoderInput : allowGpuEncoderInput),
                                                   isWanOrRelay, allowIntraRefresh);
                };
                if (codecPref == 1 ? video::OpenH264VideoMode(mode, open) : video::OpenVideoMode(mode, open))
                    return true;
                if (!sessionVirtualSelected) return false;
                for (const int fallbackFps : {120, 60, 30})
                {
                    if (fallbackFps >= mode.fps) continue;
                    const video::VideoMode candidate{mode.width, mode.height, fallbackFps};
                    if (open(candidate))
                    {
                        mode = candidate;
                        return true;
                    }
                }
                auto reduced = video::FitVideoMode(mode, 1920, 1080);
                reduced.fps = std::min(60, mode.fps);
                if ((reduced.width != mode.width || reduced.height != mode.height) && open(reduced))
                {
                    mode = reduced;
                    return true;
                }
                return false;
            };
            const bool tryHdr = settings.hdr && hostHdr && codecPref != 1 && !hdrFallback;
            if (tryHdr && hdrFpsLimit > 0) mode.fps = std::min(mode.fps, hdrFpsLimit);
            bool opened = false;
            const auto openSafeEncoder = [&]
            {
                auto safe = video::FitVideoMode(mode, 1920, 1080);
                safe.fps = std::min(60, mode.fps);
                if (!ctx->Encoder().Initialize(capW, capH, safe.width, safe.height, safe.fps,
                    openBitrateKbps, 1, 2, false, false, nullptr, {}, false, isWanOrRelay, false)) return false;
                ctx->Encoder().EnablePlanarNv12Input();
                mode = safe;
                OSM_LOG_INFO("Using CPU H.264 after NVENC stalled on system-memory input");
                return true;
            };
            // When desktop duplication is explicitly unsupported, GDI can
            // read the initial SDR frame while the codec opens its own device.
            // Do not move encoder/COM setup or any DXGI calls to that worker.
            std::jthread initialGdi;
            if (pipelineGeneration == 1 && physicalDisplay && !sessionVirtualSelected && !desktopPairRequested &&
                !settings.hdr && (!mirror || !mirror->Active()) && !ctx->stopFlag.load())
                initialGdi = ctx->capture.BeginInitialGdiFrame(ctx->privacyScreen.ActiveFlag());
            const auto encoderStartUs = NowMicros();
            if (pipeline.systemNvencBlocked && ctx->config.encoderPreference != 1) opened = openSafeEncoder();
            if (!opened) opened = openEncoder(tryHdr);
            if (tryHdr && !opened)
            {
                hdrFallback = true;
                mode = attemptedMode;
                opened = openEncoder(false);
            }
            if (!opened && ctx->Encoder().SkippedStalledNvenc() && ctx->config.encoderPreference == 0)
            {
                pipeline.systemNvencBlocked = true;
                opened = openSafeEncoder();
            }
            if (pipelineGeneration == 1)
            {
                const auto encoderReadyUs = NowMicros();
                const bool prefetched = initialGdi.joinable();
                if (prefetched) initialGdi.join();
                OSM_LOG_INFO("Host video startup (videoThreadMs=%.2f captureInitMs=%.2f preEncoderMs=%.2f "
                             "encoderOpenMs=%.2f gdiStarted=%d gdiJoinMs=%.2f)",
                             (videoThreadStartUs - ctx->sessionStartUs) / 1000.0,
                             (captureReadyUs - captureInitUs) / 1000.0,
                             (encoderStartUs - ctx->sessionStartUs) / 1000.0,
                             (encoderReadyUs - encoderStartUs) / 1000.0, prefetched ? 1 : 0,
                             (NowMicros() - encoderReadyUs) / 1000.0);
            }
            if (!opened)
            {
                pipelineFailReason = ctx->Encoder().GetLastErrorCode();
                if (pipelineFailReason.empty()) pipelineFailReason = "HOST_ENCODER_INIT_FAILED";
                return false;
            }
            if (ctx->Encoder().GetCodecId() == proto::VideoCodecId::H264 &&
                (mode.width != attemptedMode.width || mode.height != attemptedMode.height ||
                 mode.fps != attemptedMode.fps))
            {
                h264RecoveryLimit = mode;
                OSM_LOG_WARN("H.264 encoder opened at %dx%d @ %d fps after %dx%d @ %d fps failed",
                             mode.width, mode.height, mode.fps,
                             attemptedMode.width, attemptedMode.height, attemptedMode.fps);
            }
            const auto inputFormat = ctx->Encoder().GetYuv420InputFormat();
            const DXGI_FORMAT captureFormat = inputFormat == AV_PIX_FMT_P010LE ? DXGI_FORMAT_P010 :
                (inputFormat == AV_PIX_FMT_NV12 ? DXGI_FORMAT_NV12 : DXGI_FORMAT_UNKNOWN);
            const auto inputDevice = ctx->Encoder().GetD3dInputDevice();
            const auto captureDevice = ctx->capture.GetDevice();
            sharedNvenc = ctx->Encoder().IsNvenc() && inputDevice && inputDevice == captureDevice;
            ctx->sharedNvencDevice.store(sharedNvenc, std::memory_order_relaxed);
            slowNvencFrames = 0;
            boundDuplication = ctx->capture.DuplicationGeneration();
            rebindOnRecovery = temporaryGdiInput || (inputDevice && (!captureDevice || inputDevice == captureDevice));
            const bool boundReadback = pipeline.systemNvencBlocked || (ctx->Encoder().IsNvenc() && !sharedNvenc);
            ctx->capture.SetYuv420OutputSize(ctx->Encoder().GetOutWidth(), ctx->Encoder().GetOutHeight(),
                                               captureFormat, inputDevice, boundReadback);
            OSM_LOG_INFO("Host video path generation=%llu sharedNvenc=%d gdiInput=%d asyncEncode=%d asyncSend=%d",
                         boundDuplication, sharedNvenc ? 1 : 0, temporaryGdiInput ? 1 : 0, pipeline.Parallel() ? 1 : 0,
                         pipeline.AsyncDelivery() ? 1 : 0);
            if (isWanP2p && (!pipelineInitialized || nextWanProfile != activeWanProfile))
            {
                OSM_LOG_INFO("WAN stream profile: %dx%d @ %d fps, target %d kbps",
                             ctx->Encoder().GetOutWidth(), ctx->Encoder().GetOutHeight(), mode.fps, openBitrateKbps);
            }
            activeWanProfile = nextWanProfile;
            desktopRefresh = {};
            requestedFps = std::min(settings.fps, refreshLimit.value_or(settings.fps));
            lastRequestedEncoderFps = outFps;
            activeFps = mode.fps;
            if (mirror && mirror->Active()) mirror->SetStreamRate(activeFps);
            configuredBitrateKbps = settings.bitrateKbps;
            effectiveBitrateKbps = openBitrateKbps;
            ctx->encoderBitrateKbps.store(ctx->Encoder().GetActiveBitrateKbps(), std::memory_order_relaxed);
            pipelineInitialized = true;
            if (!preserveCongestion)
            {
                ctx->congestionLevel.store(0, std::memory_order_relaxed);
                cleanSinceMs = 0;
                bitrateProbe.Reset(NowMillis());
            }
            drainSkipFrames = 0;
            ctx->cachedNativeW.store(capW, std::memory_order_relaxed);
            ctx->cachedNativeH.store(capH, std::memory_order_relaxed);
            ctx->cachedStreamW.store(ctx->Encoder().GetOutWidth(), std::memory_order_relaxed);
            ctx->cachedStreamH.store(ctx->Encoder().GetOutHeight(), std::memory_order_relaxed);
            ctx->cachedHostHdr.store(hostHdr, std::memory_order_relaxed);
            ctx->cachedPqHdr.store(ctx->Encoder().IsPqHdrActive(), std::memory_order_relaxed);
            ctx->cachedYuv444.store(ctx->Encoder().IsYuv444Active(), std::memory_order_relaxed);
            updateCaptureFpsLimit(refreshLimit);
            if (sessionVirtualSelected)
            {
                std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                if (ctx->sessionVirtualDisplay && ctx->sessionVirtualDisplay->name == attemptedVirtualName)
                    ctx->sessionVirtualDisplay->streamFailed = false;
            }
            NotifyHostStatusDirty(ctx, true, false);
            return true;
        };

        const auto restoreMirror = [&]
        {
            pipeline.Reset();
            ctx->allowMirroring = false;
            ctx->mirroredIndex = -1;
            ctx->capture.Shutdown();
            int index = -1;
            std::wstring name;
            mirror->Restore(index, name);
            mirror.reset();
            std::lock_guard lock(ctx->cfgMutex);
            ctx->sessionDisplayName.clear();
            ctx->activeDisplayIndex = index;
            ctx->captureFpsLimit = 0;
        };
        const auto reconfigurePipeline = [&](bool forceInitCapture, int32_t bitrateOverrideKbps = 0,
                                             bool allowProfileIncrease = false)
        {
            if (openPipeline(forceInitCapture, bitrateOverrideKbps, allowProfileIncrease)) return true;
            if (!mirror || !mirror->Active() || ctx->stopFlag) return false;
            OSM_LOG_WARN("Mirror pipeline failed, retrying on physical display");
            restoreMirror();
            return openPipeline(true, bitrateOverrideKbps, false);
        };

        const auto reduceH264Resolution = [&](const char* reason)
        {
            if (ctx->Encoder().GetCodecId() != proto::VideoCodecId::H264) return false;
            const video::VideoMode current{ctx->Encoder().GetOutWidth(), ctx->Encoder().GetOutHeight(), activeFps};
            const auto reduced = video::LowerH264Resolution(current);
            if (reduced.width == current.width && reduced.height == current.height) return false;
            h264RecoveryLimit = reduced;
            OSM_LOG_WARN("H.264 video recovery (%s): %dx%d @ %d fps -> %dx%d @ %d fps",
                         reason, current.width, current.height, current.fps, reduced.width, reduced.height, reduced.fps);
            return true;
        };

        const bool lockedAtStartup = physicalDisplay &&
            (HostSystemAgent::IsSessionLocked() || HostSystemAgent::IsInputDesktopSecure());
        const uint64_t startupStartMs = NowMillis();
        const uint64_t startupDeadline = startupStartMs + 7000;
        const uint64_t wakeDeadline = startupStartMs + 2000;
        int startupRetryCount = 0;
        while (!ctx->stopFlag.load() && !reconfigurePipeline(true))
        {
            if (ctx->stopFlag.load() || !ctx->transport->IsConnected()) return;
            const uint64_t nowMs = NowMillis();
            const bool allowWakeRetry = wakeDisplayEnabled &&
                (pipelineFailReason == "HOST_CAPTURE_INIT_FAILED") &&
                nowMs < (lockedAtStartup ? startupDeadline : wakeDeadline);
            if ((lockedAtStartup && nowMs < startupDeadline) || allowWakeRetry)
            {
                ++startupRetryCount;
                if (wakeDisplayEnabled && pipelineFailReason == "HOST_CAPTURE_INIT_FAILED" &&
                    (startupRetryCount == 1 || startupRetryCount == 3))
                {
                    HostSystemAgent::WakeDisplay(true);
                }
                Sleep(250);
                continue;
            }
            endForPipelineFailure();
            return;
        }
        if (ctx->stopFlag.load()) return;

        if (ctx->config.captureAudio != OSMIUM_HOST_AUDIO_DISABLED)
        {
            const bool musicProfile = ctx->config.captureAudio == OSMIUM_HOST_AUDIO_MUSIC;
            ctx->audio.Start([ctx](const uint8_t* opusData, int bytes, int sampleCount,
                                   uint64_t captureTimeUs, uint8_t audioFlags,
                                   const uint8_t* prevOpusData, int prevBytes,
                                   const uint8_t* earlierOpusData, int earlierBytes)
            {
                if (ctx->stopFlag.load(std::memory_order_acquire) || bytes <= 0 || bytes > 1350) return;
                OsmiumTransport* audioTx = ctx->audioTransport.load(std::memory_order_acquire);
                if (ctx->audioOnPrimary.load() || !audioTx || !audioTx->IsConnected())
                {
                    audioTx = ctx->transport;
                }
                if (!audioTx || !audioTx->IsConnected()) return;

                const int safeRedBytes = (prevOpusData && prevBytes > 0 && bytes + prevBytes <= proto::kMaxAudioOpusBytes)
                                             ? prevBytes
                                             : 0;
                const int safeEarlierBytes = safeRedBytes > 0 && earlierOpusData && earlierBytes > 0 &&
                    bytes + safeRedBytes + earlierBytes <= proto::kMaxAudioOpusBytes ? earlierBytes : 0;
                uint8_t pkt[sizeof(proto::AudioFrameHeader) + proto::kMaxAudioOpusBytes];
                auto* hdr = reinterpret_cast<proto::AudioFrameHeader*>(pkt);
                memset(hdr, 0, sizeof(*hdr));
                hdr->hdr.flags = safeRedBytes > 0
                                     ? audioFlags
                                     : static_cast<uint8_t>(audioFlags & ~proto::kAudioFlagHasPrevRedundant);
                hdr->sequence = ctx->audioSeqCounter.fetch_add(1, std::memory_order_relaxed);
                hdr->captureTimeUs = captureTimeUs;
                hdr->sampleRate = 48000;
                hdr->channels = 2;
                hdr->codecFlags = proto::kAudioCodecFlagOpusAudioMode;
                hdr->sampleCount = static_cast<uint16_t>(sampleCount);
                hdr->payloadBytes = static_cast<uint16_t>(bytes);
                hdr->redundantBytes = static_cast<uint16_t>(safeRedBytes);
                if (safeEarlierBytes > 0)
                {
                    hdr->hdr.flags |= proto::kAudioFlagHasEarlierRedundant;
                    hdr->earlierBytes = static_cast<uint16_t>(safeEarlierBytes);
                    memcpy(pkt + sizeof(*hdr) + bytes + safeRedBytes,
                           earlierOpusData, static_cast<size_t>(safeEarlierBytes));
                }
                memcpy(pkt + sizeof(proto::AudioFrameHeader), opusData, static_cast<size_t>(bytes));
                if (safeRedBytes > 0)
                {
                    memcpy(pkt + sizeof(proto::AudioFrameHeader) + static_cast<size_t>(bytes),
                           prevOpusData,
                           static_cast<size_t>(safeRedBytes));
                }
                audioTx->SendEncrypted(
                    proto::AppPacketType::AudioFrame,
                    pkt,
                    sizeof(*hdr) + static_cast<size_t>(bytes + safeRedBytes + safeEarlierBytes));
            }, musicProfile);
        }

        uint64_t lastStatsMs = NowMillis();
        uint64_t lastMonitorTickMs = 0;
        uint64_t lastCursorShapePollMs = 0;
        uint64_t cursorPollMs = 0;
        int32_t lastSentCursorShapeId = -1;
        int lastCursorPath = -1;
        uint64_t lastCursorLogMs = 0;
        cursor::ImageSender cursorImages;
        uint64_t lastEncodedPacketMs = NowMillis();
        uint64_t lastEncoderRecoverMs = 0;
        uint32_t consecutiveEncodeErrors = 0;
        uint32_t consecutiveEncodesWithoutOutput = 0;
        double avgEncodeMs = 0.0;
        video::StageTiming captureTiming, prepareTiming, codecTiming, encodeTiming, handoffTiming;
        video::StageTiming submitTiming, receiveTiming;
        video::StageTiming activeCaptureTiming;
        uint32_t activeUpdates = 0;
        uint32_t producedFrames = 0;
        uint32_t missedDeadlines = 0;
        uint32_t freshCaptureCount = 0;
        uint64_t lastTimingMs = lastStatsMs;
        uint32_t lastTimingEncodedFrames = 0;
        constexpr uint64_t relayFeedbackWarmupMs = 350;
        constexpr uint64_t directFeedbackWarmupMs = 500;
        uint64_t feedbackReadyMs = previousRoute == static_cast<int32_t>(TransportRoute::CloudRelay)
            ? lastStatsMs + relayFeedbackWarmupMs : lastStatsMs;
        uint64_t lastProbeTrafficMs = lastStatsMs;
        bool updatedSinceFeedback = false;
        CapturedFrame capFrame;

        NotifyHostStatusDirty(ctx, true, true);
        uint64_t nextFrameDeadlineUs = NowMicros();
        bool capturePriorityRaised = false;

        auto finishEncoding = [&]() -> bool
        {
            HostVideoProgress::Scope step(ctx->videoLoopProgress, "wait-encoder");
            HostVideoPipeline::Completion result;
            if (!pipeline.Take(result)) return true;
            if (ctx->stopFlag.load()) return true;
            if (result.timedOut)
            {
                allowGpuEncoderInput = false;
                allowHdrGpuEncoderInput = false;
                ctx->idrRecoveryPending.store(true, std::memory_order_release);
                if (!reconfigurePipeline(true, effectiveBitrateKbps))
                {
                    endForPipelineFailure();
                    return false;
                }
                consecutiveEncodeErrors = consecutiveEncodesWithoutOutput = slowHdrFrames = 0;
                hdrSlowSinceUs = 0;
                lastEncodedPacketMs = lastBitrateReopenMs = lastEncoderRecoverMs = NowMillis();
                return true;
            }
            const uint64_t frameIntervalUs = 1000000ULL / static_cast<uint64_t>(activeFps);
            const uint64_t encStartUs = result.startedUs;
            const uint64_t encodeEndUs = result.encodedUs;
            const bool encoded = result.ok;
            prepareTiming.Record(result.preparedUs - encStartUs);
            codecTiming.Record(encodeEndUs - result.preparedUs);
            encodeTiming.Record(encodeEndUs - encStartUs);
            const auto submitUs = ctx->Encoder().LastSubmitUs();
            const auto receiveUs = ctx->Encoder().LastReceiveUs();
            submitTiming.Record(submitUs);
            receiveTiming.Record(receiveUs);
            const auto slowestUs = std::max({result.preparedUs - encStartUs, submitUs, receiveUs});
            const bool nvenc = ctx->Encoder().IsNvenc();
            slowNvencFrames = nvenc && slowestUs >= 100000 ? slowNvencFrames + 1 : 0;
            const bool nvencBlocked = nvenc && (slowestUs >= 500000 || slowNvencFrames >= 3);
            if (nvencBlocked)
            {
                OSM_LOG_WARN("NVENC slow (shared=%d prepare=%.2f submit=%.2f receive=%.2f ms), changing encoder path",
                             sharedNvenc ? 1 : 0, (result.preparedUs - encStartUs) / 1000.0,
                             submitUs / 1000.0, receiveUs / 1000.0);
                if (!sharedNvenc) pipeline.systemNvencBlocked = true;
                if (sharedNvenc || ctx->config.encoderPreference == 1) ctx->Encoder().ReportNvencStall(false);
            }
            bool hdrEncodeOverloaded = false;
            if (result.pq && result.updated && encoded &&
                (encodeEndUs - encStartUs) * 2 > frameIntervalUs * 3)
            {
                if (hdrSlowSinceUs == 0) hdrSlowSinceUs = encStartUs;
                hdrEncodeOverloaded = ++slowHdrFrames >= 4 && encodeEndUs - hdrSlowSinceUs >= 750000;
            }
            else if (!result.pq || result.updated)
            {
                hdrSlowSinceUs = 0;
                slowHdrFrames = 0;
            }
            ++consecutiveEncodesWithoutOutput;
            if (encoded)
            {
                consecutiveEncodeErrors = 0;
                double encMs = static_cast<double>(encodeEndUs - encStartUs) / 1000.0;
                avgEncodeMs = (avgEncodeMs * 0.85) + (encMs * 0.15);
                if (result.packets > 0)
                {
                    updatedSinceFeedback |= result.updated;
                    if (result.updated) ++producedFrames;
                    consecutiveEncodesWithoutOutput = 0;
                    lastEncodedPacketMs = NowMillis();
                }
            }
            else
            {
                ctx->droppedFrames.fetch_add(1);
                consecutiveEncodeErrors++;
            }

            const uint64_t encNowMs = NowMillis();
            const bool codecFailed = ctx->Encoder().RequiresImmediateRecovery();
            const bool encoderStalled = consecutiveEncodeErrors >= 8 ||
                (consecutiveEncodesWithoutOutput >= 4 && encNowMs - lastEncodedPacketMs >= 1000);
            const bool recoverEncoder = codecFailed || nvencBlocked ||
                (encoderStalled && encNowMs - lastEncoderRecoverMs >= 1500);
            if (recoverEncoder || hdrEncodeOverloaded)
            {
                lastEncoderRecoverMs = encNowMs;
                hdrSlowSinceUs = 0;
                slowHdrFrames = 0;
                const std::string stalledEnc = ctx->Encoder().GetEncoderName();
                if (recoverEncoder)
                    OSM_LOG_WARN("Host video encoder %s stalled/failed (errors=%u, no output=%u); recovering pipeline",
                                 stalledEnc.c_str(), consecutiveEncodeErrors, consecutiveEncodesWithoutOutput);
                const bool qsvFailed = recoverEncoder && stalledEnc.ends_with("_qsv");
                const bool restartCapture = nvencBlocked || (qsvFailed && ctx->Encoder().GetD3dInputDevice() != nullptr);
                if (nvencBlocked)
                {
                    allowGpuEncoderInput = false;
                    allowHdrGpuEncoderInput = false;
                }
                else if (!recoverEncoder && activeFps > 30)
                {
                    hdrFpsLimit = activeFps > 60 ? 60 : 30;
                    OSM_LOG_WARN("HDR encoder %s overloaded at %d fps; retrying at %d fps",
                                 stalledEnc.c_str(), activeFps, hdrFpsLimit);
                }
                else if (qsvFailed)
                {
                    if (ctx->Encoder().EnableQsvCompatibility())
                    {
                        OSM_LOG_WARN("Reopening %s with system-memory input and driver-managed rate buffer",
                                     stalledEnc.c_str());
                    }
                    else if (!reduceH264Resolution("QSV encoder errors"))
                    {
                        OSM_LOG_WARN("%s failed in compatibility mode; trying another encoder",
                                     stalledEnc.c_str());
                        video::EncoderCrashGuard::Instance().RecordRuntimeFailure(
                            GetNetworkPreferences().GetDataDirectory(), stalledEnc,
                            ctx->Encoder().GetGpuId(), ctx->Encoder().GetD3dInputDevice() != nullptr);
                        ctx->Encoder().ExcludeEncoderForSession(stalledEnc);
                    }
                }
                else if (recoverEncoder && ctx->Encoder().IsPqHdrActive() && ctx->Encoder().GetD3dInputDevice())
                {
                    allowHdrGpuEncoderInput = false;
                    OSM_LOG_WARN("Reopening HDR encoder %s with system-memory P010 input", stalledEnc.c_str());
                }
                else if (ctx->Encoder().IsPqHdrActive())
                {
                    hdrFallback = true;
                    OSM_LOG_WARN("HDR encoder %s could not sustain output; reopening with SDR", stalledEnc.c_str());
                }
                else if (ctx->Encoder().GetD3dInputDevice())
                {
                    allowGpuEncoderInput = false;
                }
                else if (!reduceH264Resolution("encoder errors"))
                {
                    video::EncoderCrashGuard::Instance().RecordRuntimeFailure(
                        GetNetworkPreferences().GetDataDirectory(), stalledEnc,
                        ctx->Encoder().GetGpuId(), ctx->Encoder().GetD3dInputDevice() != nullptr);
                    ctx->Encoder().ExcludeEncoderForSession(stalledEnc);
                }
                ctx->idrRecoveryPending.store(true, std::memory_order_release);
                if (!reconfigurePipeline(restartCapture, effectiveBitrateKbps))
                {
                    endForPipelineFailure();
                    return false;
                }
                consecutiveEncodeErrors = 0;
                consecutiveEncodesWithoutOutput = 0;
                lastEncodedPacketMs = NowMillis();
                if (qsvFailed) pipeline.sender.qsvRecoveryPending = true;
                lastBitrateReopenMs = lastEncodedPacketMs;
            }
            return true;
        };

        while (!ctx->stopFlag.load())
        {
            uint64_t loopStartUs = NowMicros();
            ctx->videoLoopProgress.Set("control", loopStartUs / 1000);
            uint64_t priorHandoffUs = 0;
            if (sharedNvenc)
            {
                if (!finishEncoding()) return;
                if (ctx->stopFlag.load()) break;
                priorHandoffUs = NowMicros() - loopStartUs;
            }
            bool topologyChanged = false;
            if (ctx->virtualDisplayWork.load(std::memory_order_relaxed) &&
                ctx->virtualDisplayWork.exchange(false, std::memory_order_acquire))
            {
                ApplyPendingSessionVirtualDisplay(ctx, [&]
                {
                    pipeline.Reset();
                    ctx->capture.Shutdown();
                    ctx->captureDisplayIndex.store(-1);
                    if (mirror && mirror->Active())
                    {
                        int index = -1;
                        std::wstring name;
                        mirror->Restore(index, name);
                        ctx->mirroredIndex = -1;
                        std::lock_guard lock(ctx->cfgMutex);
                        SelectSessionDisplay(ctx, index, name);
                    }
                    topologyChanged = true;
                    ctx->reconfigNeeded.store(true);
                });
                if (ctx->stopFlag.load()) break;
            }
            if (ctx->superScreenCheckMs && loopStartUs / 1000 >= ctx->superScreenCheckMs)
            {
                const auto now = NowMillis();
                ctx->superScreenCheckMs = now + 500;
                if (ctx->captureDisplayIndex.load() >= 0) ctx->superScreenDeadlineMs = 0;
                else if (!ctx->superScreenDeadlineMs) ctx->superScreenDeadlineMs = now + 8000;
                if (!ctx->superRecovery.Alive() || ctx->superOutputLost.load() ||
                    (ctx->superScreenDeadlineMs && now >= ctx->superScreenDeadlineMs))
                {
                    pipeline.Reset();
                    ctx->capture.Shutdown();
                    EndSuperScreen(ctx, true);
                    topologyChanged = true;
                }
                else if (CheckSuperScreenMode(ctx, now))
                {
                    topologyChanged = true;
                    ctx->reconfigNeeded.store(true);
                }
            }

            if (mirror)
            {
                if (mirror->Active() && (mirror->Failed() || !ctx->allowMirroring || mirror->Expired()))
                {
                    restoreMirror();
                    ctx->reconfigNeeded.store(true);
                }
                else if (mirror->TakePendingChange() && ctx->allowMirroring)
                {
                    ctx->reconfigNeeded.store(true);
                }
            }

            uint64_t nowMs = NowMillis();
            const int32_t route = ctx->transport->GetTransportRoute();
            const uint32_t migration = ctx->transport->GetPathMigrationCount();
            const bool relayRoute = route == static_cast<int32_t>(TransportRoute::CloudRelay);
            const bool lanRoute = route == static_cast<int32_t>(TransportRoute::LanIPv4);
            if (route != previousRoute || migration != previousMigration)
            {
                pipeline.Reset();
                const bool relayChanged =
                    relayRoute != (previousRoute == static_cast<int32_t>(TransportRoute::CloudRelay));
                const bool lanChanged =
                    lanRoute != (previousRoute == static_cast<int32_t>(TransportRoute::LanIPv4));
                previousRoute = route;
                previousMigration = migration;
                if (relayChanged || lanChanged)
                {
                    std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                    ctx->videoSettings = GetSessionVideoSettings(ctx, route);
                    configuredBitrateKbps = ctx->videoSettings.bitrateKbps;
                    ctx->reconfigNeeded.store(true);
                }
                NotifyHostStatusDirty(ctx);
                baselineRttMs = highRttSevereStreak = highRttMildStreak = 0;
                wanLossEpisodeKbps = 0;
                wanLossEpisodePermille = wanPathLossPermille = 0;
                ipv6LossRecovery = false;
                lastFeedbackSeq = ctx->clientFeedbackSeq.load(std::memory_order_acquire);
                lastFeedbackMs = 0;
                relayGuard = {};
                lastRelayPressureMs = 0;
                ctx->transport->ConsumeRelayQueuePressure();
                ctx->transport->ConsumeRelayFrameDrop();
                ctx->lastBandwidthDropMs.store(0, std::memory_order_relaxed);
                currentLossPermille = 0;
                feedbackReadyMs = nowMs + (relayRoute ? relayFeedbackWarmupMs : directFeedbackWarmupMs);
                cleanSinceMs = 0;
                lastCongestionCutMs = 0;
                bitrateProbe.Reset(nowMs);
                lastBitrateReopenMs = 0;
                drainSkipFrames = 0;
                lastProbeTrafficMs = nowMs;
                updatedSinceFeedback = false;
                pipeline.sender.trafficBytes.store(0, std::memory_order_relaxed);
                pipeline.sender.lastFailureMs.store(0, std::memory_order_relaxed);
                pipeline.sender.lastSendOverrunMs.store(0, std::memory_order_relaxed);
                ctx->congestionLevel.store(0, std::memory_order_relaxed);
                if (relayRoute)
                {
                    effectiveBitrateKbps = std::min(effectiveBitrateKbps,
                                                   video::StartWanBitrateKbps(configuredBitrateKbps));
                }
                else if (lanRoute && lanChanged)
                {
                    effectiveBitrateKbps = configuredBitrateKbps;
                    OSM_LOG_INFO("LAN direct path: restarting bitrate at %d kbps (configured %d kbps)",
                                 effectiveBitrateKbps, configuredBitrateKbps);
                }
                else if (route == static_cast<int32_t>(TransportRoute::P2pIPv4) ||
                         route == static_cast<int32_t>(TransportRoute::PublicIPv6))
                {
                    effectiveBitrateKbps = video::StartWanBitrateKbps(configuredBitrateKbps);
                }
                if (!ctx->reconfigNeeded.load()) pipeline.UpdateBitrate(effectiveBitrateKbps);
                ctx->Encoder().ForceKeyFrame();
            }

            if (ctx->reconfigNeeded.exchange(false))
            {
                bool configured = reconfigurePipeline(topologyChanged);
                if (!configured && ctx->superScreenCheckMs)
                {
                    pipeline.Reset();
                    ctx->capture.Shutdown();
                    EndSuperScreen(ctx, true);
                    ctx->reconfigNeeded.exchange(false);
                    configured = reconfigurePipeline(true);
                }
                if (!configured && attemptedDesktopPair)
                {
                    {
                        std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                        ctx->desktopPairRequested = false;
                    }
                    configured = reconfigurePipeline(true);
                }
                if (!configured && !attemptedVirtualName.empty())
                {
                    std::vector<std::wstring> names;
                    HostCapture::EnumerateDisplays(&names);
                    bool restore = false;
                    {
                        std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                        restore = IsSessionVirtualDisplaySelected(ctx) && ctx->sessionDisplayName == attemptedVirtualName;
                        if (restore)
                        {
                            ctx->sessionVirtualDisplay->streamFailed = true;
                            const int fallback = FindSessionRestoreDisplay(names, *ctx->sessionVirtualDisplay);
                            SelectSessionDisplay(ctx, fallback < 0 ? 0 : fallback,
                                fallback < 0 ? std::wstring{} : names[fallback]);
                        }
                    }
                    if (restore) configured = reconfigurePipeline(true);
                }
                if (!configured)
                {
                    if (ctx->reconfigNeeded.load()) continue;
                    endForPipelineFailure();
                    return;
                }
                consecutiveEncodeErrors = 0;
                consecutiveEncodesWithoutOutput = 0;
                nowMs = NowMillis();
                lastEncodedPacketMs = nowMs;
            }

            if (ctx->bitrateLimitChanged.exchange(false))
            {
                const auto previousLimit = configuredBitrateKbps;
                {
                    std::lock_guard lock(ctx->cfgMutex);
                    configuredBitrateKbps = ctx->videoSettings.bitrateKbps;
                }
                const auto newRate = video::UpdateBitrateLimit(effectiveBitrateKbps, previousLimit,
                    configuredBitrateKbps, lanRoute && ctx->congestionLevel.load(std::memory_order_relaxed) == 0);
                if (newRate != effectiveBitrateKbps)
                {
                    effectiveBitrateKbps = newRate;
                    bitrateProbe.Reset(nowMs);
                    pipeline.UpdateBitrate(effectiveBitrateKbps);
                }
                NotifyHostStatusDirty(ctx, false, false);
            }

            const auto decoderRecovery = ctx->h264DecoderRecoverySize.exchange({});
            const auto previousH264Limit = h264RecoveryLimit;
            if (decoderRecovery.width != 0 && decoderRecovery.width == ctx->Encoder().GetOutWidth() &&
                decoderRecovery.height == ctx->Encoder().GetOutHeight() &&
                reduceH264Resolution("decoder errors"))
            {
                ctx->idrRecoveryPending.store(true, std::memory_order_release);
                if (!reconfigurePipeline(false, effectiveBitrateKbps))
                {
                    h264RecoveryLimit = previousH264Limit;
                    if (!reconfigurePipeline(false, effectiveBitrateKbps))
                    {
                        endForPipelineFailure();
                        return;
                    }
                }
                consecutiveEncodeErrors = 0;
                consecutiveEncodesWithoutOutput = 0;
                lastEncodedPacketMs = NowMillis();
                lastBitrateReopenMs = lastEncodedPacketMs;
            }

            bool pendingRepairs;
            {
                std::lock_guard lock(ctx->keyNackMutex);
                pendingRepairs = !ctx->pendingKeyNacks.empty();
            }
            if (pendingRepairs)
            {
                if (!finishEncoding()) return;
                pipeline.RequestRepair(route, migration, effectiveBitrateKbps, lastPrivacyActivity);
            }

            const bool ipv6Route = route == static_cast<int32_t>(TransportRoute::PublicIPv6);
            const bool wanP2pRoute = !lanRoute && !relayRoute;
            const bool feedbackWarming = nowMs < feedbackReadyMs;
            const int32_t floorKbps = std::min(configuredBitrateKbps, relayRoute
                                          ? 500
                                          : (lanRoute ? std::clamp(configuredBitrateKbps / 8, 2000, 6000)
                                                      : video::kWanMinBitrateKbps));


            const auto lastVideoSendFailureMs = pipeline.sender.lastFailureMs.load(std::memory_order_relaxed);
            const auto lastSendOverrunMs = pipeline.sender.lastSendOverrunMs.load(std::memory_order_relaxed);
            if (relayRoute && ctx->transport->ConsumeRelayQueuePressure()) lastRelayPressureMs = nowMs;
            if (relayRoute && ctx->transport->ConsumeRelayFrameDrop()) RecordBandwidthDrop(ctx);
            const bool sendPressure = (lastVideoSendFailureMs != 0 && nowMs >= lastVideoSendFailureMs &&
                nowMs - lastVideoSendFailureMs < 600) ||
                (relayRoute && lastRelayPressureMs && nowMs - lastRelayPressureMs < 400);
            const bool sendOverrunPressure = (lastSendOverrunMs != 0 && nowMs >= lastSendOverrunMs &&
                nowMs - lastSendOverrunMs < 800);
            const bool recentModerateLoss = lastFeedbackMs != 0 && nowMs - lastFeedbackMs < 1300 &&
                currentLossPermille >= 30U;
            const bool recentHeavyLoss = lastFeedbackMs != 0 && nowMs - lastFeedbackMs < 1300 &&
                currentLossPermille >= (relayRoute ? 30U : 100U);
            if (ctx->emergencyIdrShrinkPending.exchange(false, std::memory_order_acq_rel) && !feedbackWarming &&
                (sendPressure || recentHeavyLoss))
            {
                const int32_t shrinkFactor = (!lanRoute && !relayRoute) ? 58 : 65;
                const int32_t nextKbps = std::max(floorKbps, (effectiveBitrateKbps * shrinkFactor) / 100);
                if (nextKbps < effectiveBitrateKbps)
                {
                    effectiveBitrateKbps = nextKbps;
                    cleanSinceMs = 0;
                    lastCongestionCutMs = nowMs;
                    bitrateProbe.Cut(nowMs);
                    ctx->congestionLevel.store(2, std::memory_order_relaxed);
                    pipeline.UpdateBitrate(effectiveBitrateKbps);
                    OSM_LOG_WARN("Emergency IDR shrink after repeated recovery requests: bitrate -> %d kbps",
                                 effectiveBitrateKbps);
                }
            }


            if (lastFeedbackMs && nowMs - lastFeedbackMs >= 1300ULL) cleanSinceMs = 0;
            bitrateProbe.CheckTimeout(nowMs);
            const uint64_t fbSeq = ctx->clientFeedbackSeq.load(std::memory_order_acquire);
            if (feedbackWarming) lastFeedbackSeq = fbSeq;
            if (relayRoute && !feedbackWarming && sendPressure && fbSeq == lastFeedbackSeq &&
                (lastFeedbackMs || nowMs >= feedbackReadyMs + 900) &&
                nowMs - lastFeedbackMs >= 900 && nowMs - lastCongestionCutMs >= 1400)
            {
                lastCongestionCutMs = nowMs;
                cleanSinceMs = 0;
                bitrateProbe.Cut(nowMs);
                ctx->congestionLevel.store(2, std::memory_order_relaxed);
                effectiveBitrateKbps = relayGuard.Cut(nowMs, effectiveBitrateKbps, floorKbps, 2);
                pipeline.UpdateBitrate(effectiveBitrateKbps);
            }
            if (fbSeq != lastFeedbackSeq)
            {
                lastFeedbackSeq = fbSeq;
                lastFeedbackMs = nowMs;
                const uint32_t rttMs = ctx->clientFeedbackRttMs.load(std::memory_order_relaxed);
                const uint32_t lossPermille = ctx->clientFeedbackLossPermille.load(std::memory_order_relaxed);
                currentLossPermille = lossPermille;
                const bool hadUpdates = rttMs && std::exchange(updatedSinceFeedback, false);
            const auto probeTrafficBytes = rttMs
                ? pipeline.sender.trafficBytes.exchange(0, std::memory_order_relaxed) : 0ULL;
            const int offeredVideoKbps = rttMs ? static_cast<int>(probeTrafficBytes * 8 /
                std::max<uint64_t>(1, nowMs - lastProbeTrafficMs)) : 0;
            if (rttMs) lastProbeTrafficMs = nowMs;
                const bool delayCanIndicateCongestion = sendPressure || lossPermille >= 20U ||
                    offeredVideoKbps >= effectiveBitrateKbps / 3;

                if (rttMs > 0)
                {
                    if (baselineRttMs == 0 || rttMs < baselineRttMs)
                    {
                        baselineRttMs = rttMs;
                    }
                    else if (lossPermille == 0 && rttMs < baselineRttMs + 20U)
                    {
                        baselineRttMs = (baselineRttMs * 15U + rttMs) / 16U;
                    }
                }


                const bool severeRttSample =
                    (rttMs >= 240U && baselineRttMs < 120U) ||
                    (baselineRttMs > 0 && rttMs >= baselineRttMs + 180U);
                const bool mildRttSample =
                    severeRttSample ||
                    (rttMs >= 110U && baselineRttMs > 0 && rttMs >= baselineRttMs + 80U);

                if (rttMs)
                {
                    highRttSevereStreak = delayCanIndicateCongestion && severeRttSample ? highRttSevereStreak + 1 : 0;
                    highRttMildStreak = delayCanIndicateCongestion && mildRttSample ? highRttMildStreak + 1 : 0;
                }

                const bool bitrateChangeForcesIdr = ctx->Encoder().BitrateChangeForcesIdr();

                if (ipv6Route && lossPermille >= proto::kPingMaxLossPermille && !ipv6LossRecovery)
                {
                    ipv6LossRecovery = true;
                    wanLossEpisodeKbps = 0;
                    wanLossEpisodePermille = wanPathLossPermille = 0;
                    OSM_LOG_WARN("IPv6 video loss feedback saturated; suspending bitrate growth");
                }

                // WAN P2P follows GCC: queue delay drives cuts; loss under 2% may grow, 2-10% holds,
                // over 10% cuts by half the loss ratio. Loss that stays high after the bitrate has
                // already dropped 30% is path loss: it is left to FEC and subtracted before the bands.
                uint32_t wanLossPermille = lossPermille;
                if (wanP2pRoute && !ipv6LossRecovery)
                {
                    if (lossPermille > 100U)
                    {
                        if (wanLossEpisodeKbps == 0)
                        {
                            wanLossEpisodeKbps = effectiveBitrateKbps;
                            wanLossEpisodePermille = lossPermille;
                        }
                        else if (!mildRttSample && effectiveBitrateKbps * 10 <= wanLossEpisodeKbps * 7 &&
                                 lossPermille * 10U >= wanLossEpisodePermille * 7U)
                        {
                            wanPathLossPermille = std::max(wanPathLossPermille,
                                                           std::min(lossPermille, wanLossEpisodePermille));
                            wanLossEpisodeKbps = 0;
                            OSM_LOG_INFO("WAN loss did not respond to bitrate cuts; treating %.1f%% as path loss",
                                         wanPathLossPermille / 10.0);
                        }
                    }
                    else if (lossPermille < 20U)
                    {
                        wanLossEpisodeKbps = 0;
                    }
                    if (wanPathLossPermille > lossPermille)
                    {
                        wanPathLossPermille -= std::min(wanPathLossPermille - lossPermille, 2U);
                    }
                    wanLossPermille = lossPermille > wanPathLossPermille ? lossPermille - wanPathLossPermille : 0U;
                }
                const bool wanDelaySevere = highRttSevereStreak >= 3U;
                const bool wanDelayMild = highRttMildStreak >= 3U ||
                                          (highRttMildStreak >= 2U && wanLossPermille >= 20U);


                const bool fecOn = !relayRoute &&
                    ctx->clientSupportsFec.load(std::memory_order_relaxed) &&
                    GetAdvancedTuning().hostFecMode.load(std::memory_order_relaxed) != 1;
                const bool relayPressure = relayRoute && sendPressure && relayGuard.TakePressureSample(
                    std::max(lastRelayPressureMs, lastVideoSendFailureMs));
                const int relaySeverity = relayRoute ? relayGuard.Observe(nowMs, rttMs, baselineRttMs,
                    lossPermille, relayPressure, delayCanIndicateCongestion) : 0;
                const bool severeCongestion = relayRoute ? relaySeverity >= 2 : wanP2pRoute
                    ? (wanDelaySevere || wanLossPermille > 100U)
                    : (fecOn
                           ? ((lossPermille >= 100U) ||
                               (lossPermille >= 30U && highRttMildStreak >= 2U) ||
                               (highRttSevereStreak >= 3U))
                           : ((lossPermille >= 25U) ||
                               (highRttSevereStreak >= 3U)));
                const bool mildCongestion =
                    !severeCongestion &&
                    (relayRoute ? (relaySeverity == 1 || lossPermille >= 6U || relayPressure) : wanP2pRoute
                         ? (wanDelayMild || wanLossPermille >= 20U)
                         : (fecOn
                                ? ((lossPermille >= 50U) ||
                                    (lossPermille >= 15U && highRttMildStreak >= 1U) ||
                                    (highRttMildStreak >= 3U))
                                : ((lossPermille >= 6U) ||
                                    (highRttMildStreak >= 3U))));

                if (severeCongestion)
                {
                    const int32_t rollback = bitrateProbe.Interrupt(nowMs, effectiveBitrateKbps);
                    cleanSinceMs = 0;
                    ctx->congestionLevel.store(2, std::memory_order_relaxed);
                    const bool wanLossCut = wanP2pRoute && !wanDelaySevere;
                    const uint64_t severeCutGapMs = relayRoute && relaySeverity == 3 ? 1000ULL : wanLossCut
                        ? (bitrateChangeForcesIdr ? 2000ULL : 1000ULL)
                        : (bitrateChangeForcesIdr ? 1400ULL : 800ULL);
                    if (lastCongestionCutMs == 0 || (nowMs - lastCongestionCutMs) >= severeCutGapMs)
                    {
                        lastCongestionCutMs = nowMs;
                        // Encoders that restart on every bitrate change cut half as often, so twice as deep.
                        const int32_t lossCutPermille =
                            static_cast<int32_t>(wanLossPermille / 2U) * (bitrateChangeForcesIdr ? 2 : 1);
                        const int32_t cutKbps = relayRoute
                            ? relayGuard.Cut(nowMs, effectiveBitrateKbps, floorKbps, relaySeverity)
                            : !wanP2pRoute
                            ? std::max(floorKbps, (effectiveBitrateKbps * 65) / 100)
                            : (wanLossCut
                                   ? std::max(video::kWanMinBitrateKbps,
                                              effectiveBitrateKbps * (1000 - lossCutPermille) / 1000)
                                   : video::DecreaseWanBitrateKbps(effectiveBitrateKbps, 70));
                        const int32_t nextKbps = std::min(rollback, cutKbps);
                        if (nextKbps < effectiveBitrateKbps)
                        {
                            bitrateProbe.Cut(nowMs);
                            effectiveBitrateKbps = nextKbps;
                            pipeline.UpdateBitrate(effectiveBitrateKbps);
                            OSM_LOG_WARN(
                                "Congestion control (severe: rtt=%ums base=%ums loss=%.1f%% pathLoss=%.1f%%): bitrate -> %d kbps",
                                rttMs, baselineRttMs, lossPermille / 10.0, wanPathLossPermille / 10.0,
                                effectiveBitrateKbps);
                        }
                    }
                    if (rollback < effectiveBitrateKbps)
                    {
                        effectiveBitrateKbps = rollback;
                        pipeline.UpdateBitrate(effectiveBitrateKbps);
                    }
                    if ((rttMs >= 240U || (baselineRttMs > 0 && rttMs >= baselineRttMs + 180U)) &&
                        (nowMs - lastDrainSkipMs) >= 600ULL)
                    {
                        lastDrainSkipMs = nowMs;
                        drainSkipFrames = std::max(drainSkipFrames, 1);
                    }
                }
                else if (mildCongestion)
                {
                    const int32_t rollback = bitrateProbe.Interrupt(nowMs, effectiveBitrateKbps);
                    cleanSinceMs = 0;
                    ctx->congestionLevel.store(1, std::memory_order_relaxed);
                    // On WAN, 2-10% loss without queue growth only holds the bitrate.
                    const bool mildCuts = relayRoute ? relaySeverity > 0 : wanDelayMild || (!wanP2pRoute && (lossPermille >= 20U || sendPressure));
                    const uint64_t mildCutGapMs = bitrateChangeForcesIdr ? 2500ULL : 1200ULL;
                    if (mildCuts && (lastCongestionCutMs == 0 || (nowMs - lastCongestionCutMs) >= mildCutGapMs))
                    {
                        lastCongestionCutMs = nowMs;
                        const int32_t cutKbps = relayRoute
                            ? relayGuard.Cut(nowMs, effectiveBitrateKbps, floorKbps, 1)
                            : wanP2pRoute
                            ? std::max(video::kWanMinBitrateKbps, (effectiveBitrateKbps * 85) / 100)
                            : std::max(floorKbps, (effectiveBitrateKbps * 82) / 100);
                        const int32_t nextKbps = std::min(rollback, cutKbps);
                        const bool significantDelta =
                            (nextKbps == floorKbps) ||
                            ((effectiveBitrateKbps - nextKbps) * 100 >= effectiveBitrateKbps * 12);
                        if (nextKbps < effectiveBitrateKbps && (!bitrateChangeForcesIdr || significantDelta))
                        {
                            bitrateProbe.Cut(nowMs);
                            effectiveBitrateKbps = nextKbps;
                            pipeline.UpdateBitrate(effectiveBitrateKbps);
                            OSM_LOG_INFO(
                                "Congestion control (mild: rtt=%ums base=%ums loss=%.1f%%): bitrate -> %d kbps",
                                rttMs, baselineRttMs, lossPermille / 10.0, effectiveBitrateKbps);
                        }
                    }
                    if (rollback < effectiveBitrateKbps)
                    {
                        effectiveBitrateKbps = rollback;
                        pipeline.UpdateBitrate(effectiveBitrateKbps);
                    }
                }
                else
                {
                    if (sendPressure || !rttMs || (wanP2pRoute && wanLossPermille >= 20U))
                    {
                        cleanSinceMs = 0;
                    }
                    else if (cleanSinceMs == 0)
                    {
                        cleanSinceMs = nowMs;
                    }
                    if (cleanSinceMs && nowMs - cleanSinceMs >= 500)
                    {
                        ctx->congestionLevel.store(0, std::memory_order_relaxed);
                    }
                    if (!ipv6LossRecovery || (rttMs > 0 && cleanSinceMs != 0 && nowMs - cleanSinceMs >= 2000ULL))
                    {
                        ipv6LossRecovery = false;
                        const uint32_t probeLoss = wanP2pRoute ? wanLossPermille : lossPermille;
                        const auto probePath = relayRoute ? video::BitrateProbePath::Relay :
                            (lanRoute ? video::BitrateProbePath::Lan : video::BitrateProbePath::Wan);
                        const int32_t nextKbps = bitrateProbe.Observe(nowMs, rttMs, probeLoss, offeredVideoKbps,
                            effectiveBitrateKbps, ctx->Encoder().GetActiveBitrateKbps(),
                            relayRoute ? relayGuard.Ceiling(nowMs, configuredBitrateKbps) : configuredBitrateKbps,
                            bitrateChangeForcesIdr, sendPressure, probePath, requestedFps > 60 && hadUpdates);
                        if (nextKbps != effectiveBitrateKbps)
                        {
                            effectiveBitrateKbps = nextKbps;
                            pipeline.UpdateBitrate(effectiveBitrateKbps);
                        }
                    }
                }
            }


            const int32_t activeKbps = ctx->Encoder().GetActiveBitrateKbps();
            const uint64_t reopenElapsedMs = (lastBitrateReopenMs == 0) ? UINT64_MAX : (nowMs - lastBitrateReopenMs);
            const uint64_t stableWindowMs = std::clamp<uint64_t>(baselineRttMs * 6ULL + 1200, 1800, 4500);
            const bool allowProfileIncrease = cleanSinceMs != 0 && nowMs - cleanSinceMs >= stableWindowMs &&
                baselineRttMs != 0 && lastFeedbackMs != 0 && nowMs - lastFeedbackMs < 1300 &&
                !sendPressure && !ipv6LossRecovery && !highRttMildStreak &&
                (!lastCongestionCutMs || nowMs - lastCongestionCutMs >= 4000);
            const int wantedWanProfile = (!lanRoute && !relayRoute)
                ? video::SelectWanVideoProfile(activeWanProfile, effectiveBitrateKbps, allowProfileIncrease,
                                               configuredBitrateKbps)
                : video::kWanFullProfile;
            const bool profileChanged = wantedWanProfile != activeWanProfile;
            const bool runtimeBitrate = ctx->Encoder().SupportsRuntimeBitrate();
            const uint64_t profileReopenGapMs = runtimeBitrate
                ? 1400ULL
                : video::kNonRuntimeProfileReopenCooldownMs;
            const bool encoderDropPressure = sendPressure || sendOverrunPressure || recentModerateLoss;
            const auto reopenDecision = video::EvaluateBitrateReopen(
                runtimeBitrate, activeKbps, effectiveBitrateKbps, reopenElapsedMs,
                configuredBitrateKbps, floorKbps, encoderDropPressure);
            const bool bitrateReopen = reopenDecision.shouldReopen;
            if (!ctx->reconfigNeeded.load() && ((profileChanged && reopenElapsedMs >= profileReopenGapMs) || bitrateReopen))
            {
                lastBitrateReopenMs = nowMs;
                if (bitrateReopen)
                {
                    OSM_LOG_INFO("Reopening %s for bitrate %d -> %d kbps (elapsed=%llums, severe=%d)",
                                 ctx->Encoder().GetEncoderName().c_str(), activeKbps, effectiveBitrateKbps,
                                 reopenElapsedMs == UINT64_MAX ? 0ULL : reopenElapsedMs,
                                 reopenDecision.severeDrop ? 1 : 0);
                }
                if (!reconfigurePipeline(false, effectiveBitrateKbps, allowProfileIncrease))
                {
                    OSM_LOG_WARN("Adaptive encoder reopen failed; restoring configured pipeline");
                    if (!reconfigurePipeline(false))
                    {
                        endForPipelineFailure();
                        return;
                    }
                }
            }
            const auto appliedKbps = ctx->Encoder().GetActiveBitrateKbps();
            if (ctx->encoderBitrateKbps.load(std::memory_order_relaxed) != appliedKbps)
            {
                ctx->encoderBitrateKbps.store(appliedKbps, std::memory_order_relaxed);
                NotifyHostStatusDirty(ctx);
            }

            if (nowMs - lastMonitorTickMs >= 200)
            {
                lastMonitorTickMs = nowMs;

                bool hdrRequested = false;
                {
                    std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                    hdrRequested = ctx->videoSettings.hdr;
                }


                if (hdrRequested || ctx->lastHostHdr)
                {
                    ctx->capture.RefreshOutputHdrState();
                    bool curHostHdr = ctx->capture.IsOutputHdr();
                    if (curHostHdr != ctx->lastHostHdr)
                    {
                        ctx->cachedHostHdr.store(curHostHdr, std::memory_order_relaxed);
                        ctx->reconfigNeeded.store(true);
                        NotifyHostStatusDirty(ctx);
                    }
                }

                const bool refreshChanged = ctx->capture.RefreshOutputRefreshRate();
                const auto refreshLimit = GetCaptureRefreshLimit(ctx->capture);
                if (updateCaptureFpsLimit(refreshLimit) || refreshChanged)
                    NotifyHostStatusDirty(ctx, refreshChanged);
                if (refreshChanged || refreshLimit)
                {
                    int reqFps = activeFps;
                    {
                        std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                        reqFps = ctx->videoSettings.fps;
                    }
                    int nextEffectiveFps = std::min(reqFps, refreshLimit.value_or(reqFps));
                    if (activeWanProfile < video::kWanFullProfile)
                    {
                        nextEffectiveFps = std::min(nextEffectiveFps, video::kWanVideoProfiles[activeWanProfile].fps);
                    }
                    if (nextEffectiveFps != lastRequestedEncoderFps)
                    {
                        ctx->reconfigNeeded.store(true);
                    }
                }

                const bool curLocked = HostSystemAgent::IsSessionLocked();
                const bool inputDesktopSecure = HostSystemAgent::IsInputDesktopSecure();
                if (physicalDisplay && ctx->config.allowInputControl)
                    ctx->systemAgent.UpdateDesktopForeground(curLocked, inputDesktopSecure);
                // Capture keeps its own (hysteretic) desktop state; treat it as authoritative once
                // entered so the status pill and the input path do not flip back and forth while
                // Windows moves input between the logon UI and the desktop.
                const bool curSecure = inputDesktopSecure || ctx->capture.OnSecureDesktop();
                bool desktopChanged = false;
                {
                    std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                    if (curLocked != ctx->sessionLocked || curSecure != ctx->secureDesktopActive)
                    {
                        const bool wasRestricted = ctx->sessionLocked || ctx->secureDesktopActive;
                        if (curLocked) ctx->annotation.Clear();
                        ctx->sessionLocked = curLocked;
                        ctx->secureDesktopActive = curSecure;
                        if (!curLocked || !curSecure) ctx->lockPinReadyAt.store(0);
                        ApplyHostMouseModeLocked(ctx);
                        if (wasRestricted != (curLocked || curSecure))
                            ctx->desktopInputResetPending.store(true);
                        desktopChanged = true;
                    }
                }
                if (desktopChanged)
                {
                    if (!curLocked && !curSecure && ctx->allowMirroring) ctx->reconfigNeeded.store(true);
                    if (wakeDisplayEnabled && curLocked)
                        HostSystemAgent::WakeDisplay(false);
                    OSM_LOG_INFO("Host desktop state: sessionLocked=%d secureDesktop=%d",
                                 curLocked ? 1 : 0, curSecure ? 1 : 0);
                    NotifyHostStatusDirty(ctx);
                }
            }

            const bool privacyActive = ctx->privacyScreen.IsActive();
            bool mirrorVisible = false;
            if (mirror && mirror->Active())
            {
                std::lock_guard lock(ctx->cfgMutex);
                mirrorVisible = mirror->UpdateVisibility(privacyActive || ctx->sessionLocked || ctx->secureDesktopActive ||
                    !mirror->Selected(ctx->activeDisplayIndex) || ctx->desktopPairRequested || !ctx->allowMirroring);
            }
            if (privacyActive != lastPrivacyActivity)
            {
                pipeline.Reset();
                if (!privacyActive && ctx->allowMirroring) ctx->reconfigNeeded.store(true);
                ctx->Encoder().ForceKeyFrame();
                lastPrivacyActivity = privacyActive;
                NotifyHostStatusDirty(ctx);
            }

            if (pipeline.WaitingToSend())
            {
                const auto waitStart = NowMicros();
                if (!finishEncoding()) return;
                priorHandoffUs = NowMicros() - waitStart;
            }
            const uint64_t frameIntervalUs = 1000000ULL / static_cast<uint64_t>(activeFps);
            const bool wantPqCapture = ctx->Encoder().IsPqHdrActive();
            const bool fixedFrameRate = ctx->fixedFrameRate.load(std::memory_order_relaxed);
            const bool exclusiveCapture = ctx->superScreenCheckMs && ctx->capture.HasDesktopDuplication();
            const bool highRefresh = (mirrorVisible || exclusiveCapture) &&
                activeFps >= HostDisplayMirror::HighRefreshFps && !fixedFrameRate &&
                activeFps == ctx->capture.GetRefreshRate() && pipeline.Parallel() && ctx->Encoder().IsHardwareEncoder();
            if (highRefresh != capturePriorityRaised)
            {
                const int priority = highRefresh ? THREAD_PRIORITY_HIGHEST : THREAD_PRIORITY_ABOVE_NORMAL;
                if (SetThreadPriority(GetCurrentThread(), priority)) capturePriorityRaised = highRefresh;
            }

            // Cover one full frame interval plus scheduling jitter so AcquireNextFrame does not
            // time out just before DWM's VSync Present (e.g. 60Hz = 16.67ms needs >= 19ms).
            const int initialCaptureWaitMs = std::clamp<int>(
                static_cast<int>((frameIntervalUs + 999ULL) / 1000ULL) + 2, 5, 36);
            const int cachedFrameWaitMs = video::CachedFrameWaitMs(initialCaptureWaitMs, fixedFrameRate,
                                                                  NowMillis(), ctx->injector.LastDesktopInputMs());
            const bool interactive = !fixedFrameRate && cachedFrameWaitMs >= 0;

            const int previousDisplay = ctx->capture.GetDisplayIndex();
            const uint64_t captureStartUs = NowMicros();
            ctx->videoLoopProgress.Set("capture", captureStartUs / 1000);
            const bool captured = ctx->capture.CaptureNextFrame(capFrame, initialCaptureWaitMs, wantPqCapture,
                                                                &ctx->privacyScreen.ActiveFlag(), cachedFrameWaitMs);
            if (sharedNvenc) ctx->capture.ReleaseDuplicationFrame();
            const auto captureEndUs = NowMicros();
            ctx->videoLoopProgress.Set("frame", captureEndUs / 1000);
            captureTiming.Record(captureEndUs - captureStartUs);
            if (interactive)
            {
                activeCaptureTiming.Record(captureEndUs - captureStartUs);
                if (captured && capFrame.updated) ++activeUpdates;
            }
            // Sample after acquisition so GetCursorInfo and the most recent DXGI
            // shape describe the same hover, including pointer-only updates.
            const auto cursorNowMs = captureEndUs / 1000;
            if (cursorNowMs - lastCursorShapePollMs >= cursorPollMs && ctx->transport && ctx->transport->IsConnected())
            {
                lastCursorShapePollMs = cursorNowMs;
                int32_t mode;
                bool sendCursorImage;
                bool inVideo;
                SmartMouseMode smartMode;
                uint64_t receivedRevision;
                {
                    std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                    mode = ctx->mouseMode;
                    receivedRevision = ctx->cursorImageReceived;
                    inVideo = ShouldCaptureHostCursor(ctx);
                    smartMode = ctx->smartMouse.mode;
                    sendCursorImage = cursor::UsesLocalCursor(mode) && ctx->cursorImageMode == mode &&
                        ctx->config.allowInputControl && !ctx->isExtendedDisplay && !ctx->desktopPairActive.load() &&
                        !ctx->sessionLocked && !ctx->secureDesktopActive && !ctx->capture.OnSecureDesktop() &&
                        !inVideo;
                    if (sendCursorImage && ctx->refreshControllerCursor)
                    {
                        cursorImages.Deactivate();
                        ctx->refreshControllerCursor = false;
                    }
                }
                cursorPollMs = sendCursorImage ? 0ULL : 33ULL;
                const HCURSOR handle = QueryCurrentCursor();
                const int path = inVideo ? 0 : (sendCursorImage ? (handle ? 1 : 2) : 3);
                const int state = (mode * 3 + static_cast<int>(smartMode)) * 4 + path;
                if (state != lastCursorPath && (lastCursorPath < 0 || cursorNowMs - lastCursorLogMs >= 500))
                {
                    OSM_LOG_INFO("Host cursor mode=%d smart=%d path=%s", mode, static_cast<int>(smartMode),
                                 inVideo ? "video" : (sendCursorImage ? (handle ? "separate" : "hidden") : "shape"));
                    lastCursorPath = state;
                    lastCursorLogMs = cursorNowMs;
                }
                if (sendCursorImage)
                {
                    lastSentCursorShapeId = -1;
                    cursorImages.Update(*ctx->transport, cursorNowMs, handle, ctx->capture.GetCursorShape(handle),
                                        receivedRevision, mode);
                }
                else
                {
                    cursorImages.Deactivate();
                    const uint16_t shapeId = LegacyCursorShapeId(handle);
                    if (shapeId != lastSentCursorShapeId)
                    {
                        proto::HostCursorShapePayload cp{};
                        cp.shapeId = shapeId;
                        if (ctx->transport->SendEncrypted(proto::AppPacketType::HostCursorShape, &cp, sizeof(cp)))
                            lastSentCursorShapeId = shapeId;
                    }
                }
            }

            const auto capturedGeneration = pipelineGeneration;
            if (!finishEncoding()) return;
            handoffTiming.Record(priorHandoffUs + NowMicros() - captureEndUs);
            if (pipelineGeneration != capturedGeneration || ctx->stopFlag.load()) continue;
            if (ctx->capture.IsDesktopPair() && !ctx->capture.IsDesktopPairValid())
            {
                std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                ctx->desktopPairRequested = false;
                ctx->reconfigNeeded.store(true);
                continue;
            }
            const int frameDisplay = ctx->capture.GetDisplayIndex();
            if (frameDisplay != previousDisplay)
            {
                // A display can disappear during capture. Do not overwrite a newer switch request.
                pipeline.Reset();
                ctx->Encoder().ForceKeyFrame();
                std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                if (ctx->activeDisplayIndex == previousDisplay &&
                    (ctx->isExtendedDisplay || ctx->sessionDisplayName == captureTargetName))
                    ctx->activeDisplayIndex = frameDisplay;
                ctx->captureDisplayIndex.store(-1);
            }
            if (captured && capFrame.updated) ++freshCaptureCount;
            ctx->captureUsesDuplication.store(ctx->capture.HasDesktopDuplication());
            const bool hostHdrChanged = (lastRequestedHdr || ctx->capture.HasDesktopDuplication()) &&
                ctx->capture.IsOutputHdr() != ctx->lastHostHdr;
            const auto hdrRecovery = ctx->hdrDecoderRecoverySize.exchange({});
            const bool hdrPlaybackStalled = wantPqCapture && hdrRecovery.width != 0 &&
                hdrRecovery.width == ctx->Encoder().GetOutWidth() && hdrRecovery.height == ctx->Encoder().GetOutHeight();
            bool hdrCaptureStalled = false;
            if (!hostHdrChanged && wantPqCapture && (!captured || !capFrame.isHdr10Pq))
            {
                const uint64_t captureEndMs = NowMillis();
                if (hdrUnavailableSinceMs == 0) hdrUnavailableSinceMs = captureEndMs;
                hdrCaptureStalled = captureEndMs - hdrUnavailableSinceMs >= 1200;
            }
            else
            {
                hdrUnavailableSinceMs = 0;
            }
            const bool deviceChanged = rebindOnRecovery && ctx->capture.HasDuplicationFrame() &&
                (temporaryGdiInput || boundDuplication != ctx->capture.DuplicationGeneration());
            const bool detachNvenc = sharedNvenc && ctx->capture.WaitingForDesktop();
            const bool stalledCapture = sharedNvenc && !deviceChanged && ctx->capture.HasDuplicationFrame() &&
                captureEndUs - captureStartUs >= 1000000;
            if (hostHdrChanged || hdrCaptureStalled || hdrPlaybackStalled || deviceChanged || detachNvenc || stalledCapture)
            {
                if (stalledCapture)
                {
                    OSM_LOG_WARN("Shared DXGI capture blocked for %llums, resetting capture and NVENC input",
                                 (captureEndUs - captureStartUs) / 1000);
                    ctx->Encoder().ReportNvencStall(true);
                }
                else if (detachNvenc)
                {
                    OSM_LOG_WARN("DXGI desktop not ready, switching NVENC to system-memory input until recovery");
                }
                else if (deviceChanged)
                {
                    OSM_LOG_INFO("DXGI desktop recovered, rebinding encoder (generation=%llu -> %llu)",
                                 boundDuplication, ctx->capture.DuplicationGeneration());
                }
                if (hdrCaptureStalled || hdrPlaybackStalled)
                {
                    hdrFallback = true;
                    OSM_LOG_WARN("HDR %s stopped delivering frames; reopening with SDR",
                                 hdrPlaybackStalled ? "playback" : "capture");
                }
                ctx->idrRecoveryPending.store(true, std::memory_order_release);
                if (!reconfigurePipeline(stalledCapture, effectiveBitrateKbps))
                {
                    endForPipelineFailure();
                    return;
                }
                consecutiveEncodeErrors = 0;
                consecutiveEncodesWithoutOutput = 0;
                lastEncodedPacketMs = lastBitrateReopenMs = NowMillis();
                continue;
            }
            if (captured)
            {
                ctx->injector.SetTargetDisplayRect(ctx->capture.GetDesktopRect());
                ctx->textFocus.SetDisplayRect(ctx->capture.GetDesktopRect());
                const int planeRows = capFrame.height + (capFrame.isYuv420 ? capFrame.height / 2 : 0);
                if (capFrame.width <= 0 || capFrame.height <= 0 || capFrame.stride <= 0 ||
                    (!capFrame.yuv420Texture && capFrame.pixels.size() < static_cast<size_t>(capFrame.stride) *
                        planeRows))
                {
                    continue;
                }
                const int captureWidth = ctx->capture.GetWidth();
                const int captureHeight = ctx->capture.GetHeight();
                if (captureWidth != ctx->Encoder().GetSrcWidth() || captureHeight != ctx->Encoder().GetSrcHeight())
                {
                    OSM_LOG_INFO("Host capture geometry changed (%dx%d -> %dx%d); reconfiguring encoder",
                                 ctx->Encoder().GetSrcWidth(), ctx->Encoder().GetSrcHeight(), captureWidth, captureHeight);
                    if (!reconfigurePipeline(false))
                    {
                        Sleep(50);
                        continue;
                    }
                    continue;
                }
                const int expectedWidth = capFrame.isYuv420 ? ctx->Encoder().GetOutWidth() : ctx->Encoder().GetSrcWidth();
                const int expectedHeight = capFrame.isYuv420 ? ctx->Encoder().GetOutHeight() : ctx->Encoder().GetSrcHeight();
                const auto inputFormat = capFrame.isHdr10Pq
                    ? (capFrame.isYuv420 ? AV_PIX_FMT_P010LE : AV_PIX_FMT_X2BGR10LE)
                    : (capFrame.isYuv420 ? AV_PIX_FMT_NV12 : AV_PIX_FMT_BGRA);
                if (ctx->capture.GetDisplayIndex() != frameDisplay ||
                    capFrame.width != expectedWidth || capFrame.height != expectedHeight ||
                    (ctx->Encoder().IsPqHdrActive() != capFrame.isHdr10Pq) ||
                    (capFrame.isYuv420 && inputFormat != ctx->Encoder().GetYuv420InputFormat()) ||
                    (capFrame.yuv420Texture && !ctx->Encoder().GetD3dInputDevice()))
                {
                    continue;
                }


                const bool secureDesktop = ctx->capture.OnSecureDesktop();
                if (secureDesktop != lastEncodedSecureDesktop)
                {
                    pipeline.Reset();
                    lastEncodedSecureDesktop = secureDesktop;
                    ctx->Encoder().ForceKeyFrame();
                    drainSkipFrames = 0;
                }

                bool skipForQueueDrain = false;
                if (drainSkipFrames > 0 && !ctx->idrRecoveryPending.load(std::memory_order_relaxed))
                {
                    drainSkipFrames--;
                    skipForQueueDrain = true;
                    if (capFrame.updated && (sendPressure || recentHeavyLoss)) RecordBandwidthDrop(ctx);
                }
                video::LanDesktopRefresh::Decision refresh;
                const auto idleNowMs = NowMillis();
                if (lanRoute && !fixedFrameRate && !skipForQueueDrain && !sendPressure &&
                    !secureDesktop && !privacyActive && !ctx->congestionLevel.load(std::memory_order_relaxed) &&
                    lastFeedbackMs && idleNowMs >= lastFeedbackMs && idleNowMs - lastFeedbackMs < 1300 &&
                    currentLossPermille <= 6 && !ctx->idrRecoveryPending.load(std::memory_order_relaxed))
                {
                    refresh = desktopRefresh.Observe(idleNowMs, capFrame.updated, ctx->injector.LastDesktopInputMs(),
                        ctx->lastKeyFrameEmitMs.load(std::memory_order_relaxed));
                    if (refresh.keyFrame) ctx->Encoder().ForceKeyFrame();
                }
                else desktopRefresh = {};
                if (!skipForQueueDrain && !fixedFrameRate && !capFrame.updated && !refresh.encode &&
                    !ctx->Encoder().HasPendingForceKeyFrame() &&
                    !ctx->idrRecoveryPending.load(std::memory_order_relaxed))
                {
                    const int32_t congForIdle = ctx->congestionLevel.load(std::memory_order_relaxed);
                    const uint64_t idleKeepaliveMs =
                        (lanRoute || relayRoute)
                            ? 250ULL
                            : ((congForIdle >= 2) ? 250ULL : (congForIdle == 1 ? 125ULL : 80ULL));
                    if (lastIdleEncodeMs != 0 && idleNowMs >= lastIdleEncodeMs &&
                        (idleNowMs - lastIdleEncodeMs) < idleKeepaliveMs)
                    {
                        skipForQueueDrain = true;
                    }
                }

                if (mirrorVisible && !secureDesktop && sharedNvenc)
                    ctx->capture.PresentMirror(nextFrameDeadlineUs + frameIntervalUs);
                if (!skipForQueueDrain)
                {
                    lastIdleEncodeMs = NowMillis();
                    HostVideoDelivery job;
                    job.route = route;
                    job.migration = migration;
                    job.bitrateKbps = effectiveBitrateKbps;
                    job.lossPermille = currentLossPermille;
                    job.frameDisplay = frameDisplay;
                    job.width = static_cast<uint16_t>(ctx->Encoder().GetOutWidth());
                    job.height = static_cast<uint16_t>(ctx->Encoder().GetOutHeight());
                    job.updated = capFrame.updated;
                    job.privacyActive = privacyActive;
                    job.captureTimeUs = capFrame.captureTimeUs;
                    job.prefetchedGdi = capFrame.prefetchedUs != 0;
                    job.captureStartUs = job.prefetchedGdi ? capFrame.captureTimeUs : captureStartUs;
                    job.captureEndUs = job.prefetchedGdi ? capFrame.prefetchedUs : captureEndUs;
                    if (capFrame.isHdr10Pq) job.colorFlags |= proto::kVideoFlagHdr;
                    if (ctx->Encoder().IsYuv444Active()) job.colorFlags |= proto::kVideoFlagYuv444;
                    if (ctx->capture.IsDesktopPair()) job.colorFlags |= proto::kVideoFlagDesktopPair;
                    if (!pipeline.sender.OnPath(job)) continue;
                    ctx->videoLoopProgress.Set("submit");
                    pipeline.Submit(std::move(job), capFrame, inputFormat);
                    if (!pipeline.Parallel() && !finishEncoding()) return;
                }
                if (mirrorVisible && !secureDesktop && !sharedNvenc)
                    ctx->capture.PresentMirror(nextFrameDeadlineUs + frameIntervalUs);
            }

            ctx->videoLoopProgress.Set("statistics");
            nowMs = NowMillis();
            if (nowMs - lastTimingMs >= 5000)
            {
                const double seconds = (nowMs - lastTimingMs) / 1000.0;
                const uint32_t encoded = ctx->totalEncodedFrames.load();
                const auto transportDiag = ctx->transport->GetDiagStats();
                const auto tx = pipeline.sender.TakeStats();
                OSM_LOG_INFO(
                    "Host video timing (%s, route=%d, eff=%dkbps, cong=%d): target=%d fps, fresh=%.1f fps, encoded=%.1f fps, "
                    "idr=%u, nackRetx=%u, sendErrors=%u, fec=%d/%u (on/parity), loss=%.1f%%, maxFrame=%zuB, maxKey=%zuB, "
                    "capture=%.2f/%.2f ms, convert+encode=%.2f/%.2f ms, send=%.2f/%.2f ms (avg/max), "
                    "udpTx=%llu/%lluB, videoPayload=%lluB, fecPayload=%lluB",
                    ctx->Encoder().GetEncoderName().c_str(), ctx->transport->GetTransportRoute(),
                    effectiveBitrateKbps, ctx->congestionLevel.load(std::memory_order_relaxed),
                    activeFps, freshCaptureCount / seconds,
                    (encoded - lastTimingEncodedFrames) / seconds, tx.idrCount, tx.keyNackRetx, tx.sendFailures,
                    ctx->clientSupportsFec.load(std::memory_order_relaxed) ? 1 : 0, tx.fecParity,
                    currentLossPermille / 10.0,
                    tx.maxFrameBytes, tx.maxKeyBytes, captureTiming.MeanMs(),
                    captureTiming.MaxMs(), encodeTiming.MeanMs(), encodeTiming.MaxMs(),
                    tx.send.MeanMs(), tx.send.MaxMs(), transportDiag.udpTxDatagrams, transportDiag.udpTxBytes,
                    tx.videoBytes, tx.parityBytes);
                OSM_LOG_INFO("Host frame pipeline parallel=%d/%d freshEncoded=%.1f/s sendCompleted=%.1f/s late=%u "
                             "prepare=%.2f codec=%.2f handoff=%.2f sendQueue=%.2f ms (avg) "
                             "capture=%.2f/%.2f encode=%.2f/%.2f send=%.2f/%.2f ms (p95/p99) "
                             "submit=%.2f/%.2f receive=%.2f/%.2f ms (avg/max)",
                             pipeline.Parallel() ? 1 : 0, pipeline.AsyncDelivery() ? 1 : 0,
                             producedFrames / seconds, tx.send.samples / seconds, missedDeadlines,
                             prepareTiming.MeanMs(), codecTiming.MeanMs(), handoffTiming.MeanMs(), tx.queued.MeanMs(),
                             captureTiming.PercentileMs(95), captureTiming.PercentileMs(99),
                             encodeTiming.PercentileMs(95), encodeTiming.PercentileMs(99),
                             tx.send.PercentileMs(95), tx.send.PercentileMs(99),
                             submitTiming.MeanMs(), submitTiming.MaxMs(), receiveTiming.MeanMs(), receiveTiming.MaxMs());
                if (activeCaptureTiming.samples)
                {
                    OSM_LOG_INFO("Host interactive capture calls=%u updated=%u avg=%.2f p95=%.2f max=%.2f ms",
                                 activeCaptureTiming.samples, activeUpdates, activeCaptureTiming.MeanMs(),
                                 activeCaptureTiming.PercentileMs(95), activeCaptureTiming.MaxMs());
                    activeCaptureTiming = {};
                    activeUpdates = 0;
                }
                lastTimingMs = nowMs;
                lastTimingEncodedFrames = encoded;
                freshCaptureCount = 0;
                producedFrames = 0;
                missedDeadlines = 0;
                captureTiming = {};
                encodeTiming = {};
                prepareTiming = {};
                codecTiming = {};
                submitTiming = {};
                receiveTiming = {};
                handoffTiming = {};
            }
            if (nowMs - lastStatsMs >= 1000)
            {
                double elapsedSec = static_cast<double>(nowMs - lastStatsMs) / 1000.0;
                lastStatsMs = nowMs;

                uint32_t fWin = ctx->framesEncodedWindow.exchange(0);
                uint64_t bWin = ctx->bytesSentWindow.exchange(0);

                if (ctx->callbacks.onStatsUpdated)
                {
                    OsmiumHostStats st{};
                    st.encodedFrames = ctx->totalEncodedFrames.load();
                    st.droppedFrames = ctx->droppedFrames.load();
                    st.fps = static_cast<double>(fWin) / elapsedSec;
                    st.bitrateMbps = (static_cast<double>(bWin) * 8.0) / (elapsedSec * 1000000.0);
                    st.encodeLatencyMs = avgEncodeMs;
                    st.rttMs = ctx->transport->GetLastRttMs();
                    st.captureWidth = ctx->Encoder().GetOutWidth();
                    st.captureHeight = ctx->Encoder().GetOutHeight();
                    st.transportRoute = ctx->transport->GetTransportRoute();
                    CopyStringSafe(st.codecName, sizeof(st.codecName), ctx->Encoder().GetCodecName());
                    std::string encDisplay = ctx->Encoder().GetEncoderName();
                    if (!ctx->Encoder().GetGpuName().empty() && ctx->Encoder().IsHardwareEncoder())
                    {
                        encDisplay += " (" + ctx->Encoder().GetGpuName() + ")";
                    }
                    CopyStringSafe(st.encoderName, sizeof(st.encoderName), encDisplay);
                    CopyStringSafe(st.peerEndpoint, sizeof(st.peerEndpoint), ctx->transport->GetActiveEndpointString());
                    ctx->callbacks.onStatsUpdated(&st);
                }
            }


            nextFrameDeadlineUs += frameIntervalUs;
            const uint64_t afterFrameUs = NowMicros();
            if (captured && capFrame.updated && afterFrameUs > nextFrameDeadlineUs) ++missedDeadlines;
            if (nextFrameDeadlineUs + frameIntervalUs < afterFrameUs ||
                nextFrameDeadlineUs > loopStartUs + frameIntervalUs * 2ULL)
            {
                nextFrameDeadlineUs = afterFrameUs;
            }
            // Let DXGI wait for the next desktop update inside the current
            // frame budget instead of sleeping through it and then waiting.
            const bool earlyAcquire = interactive && ctx->capture.HasDuplicationFrame();
            const auto acquireLeadUs = earlyAcquire
                ? std::min<uint64_t>(frameIntervalUs / 3, cachedFrameWaitMs * 1000ULL)
                : (exclusiveCapture && highRefresh && captured && capFrame.updated
                    ? std::min<uint64_t>(frameIntervalUs / 3, 2000) : 0);
            ctx->videoLoopProgress.Set("pace");
            hiResTimer.WaitUntilUs(nextFrameDeadlineUs - acquireLeadUs);
        }

        ctx->videoLoopProgress.Set("stop");
        pipeline.Cancel();
        ctx->injector.ReleaseAllInputs();
        ctx->audio.Stop();
        ctx->Encoder().Shutdown();
        ctx->capture.Shutdown();
        if (ctx->superScreenCheckMs) EndSuperScreen(ctx, false);
        ctx->virtualUsb.StopAll();
        ctx->systemAgent.ResetOnDisconnect();
    }

    void HostRecvLoop(HostSessionContext* ctx)
    {
        SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_HIGHEST);
        std::vector<uint8_t> plain;
        uint64_t lastPeerRxMs = NowMillis();
        std::pair<TransportRoute, uint32_t> idrRequestPath{};
        uint64_t lastIdrRequestMs = 0;
        uint64_t idrBurstStartMs = 0;
        uint32_t idrBurstCount = 0;
        HostSessionContext::StreamSize decoderFailureSize{};
        uint64_t decoderFailureSinceMs = 0;
        uint32_t lastDecoderFailureFrame = 0;
        unsigned decoderFailures = 0;
        bool hdrDecoderFailureWindow = false;


        const auto endLostPath = [&](int code, const char* reason)
        {
            if (ctx->stopFlag.exchange(true)) return;
            {
                std::lock_guard lock(ctx->cfgMutex);
                if (ctx->fatalEndReason.empty()) ctx->fatalEndReason = "NETWORK_PATH_LOST";
            }
            OSM_LOG_WARN("Host network interruption (route=%d, silent=%llums): %s",
                         ctx->transport->GetTransportRoute(), NowMillis() - lastPeerRxMs, reason);
            if (ctx->callbacks.onEnded) ctx->callbacks.onEnded(code, reason);
        };


        const bool inputSyncPeer = (ctx->transport->GetPeerCaps() & proto::kPeerCapInputStateSync) != 0;
        const bool rumblePeer = (ctx->transport->GetPeerCaps() & proto::kPeerCapGamepadRumble) != 0;
        struct RumbleFeedback
        {
            uint64_t nextRefreshMs = 0;
            uint32_t sequence = 0;
            uint16_t motors = 0;
        };
        RumbleFeedback rumbleFeedback[UsbIpVirtualDevices::kMaxVirtualGamepads]{};
        constexpr uint64_t kInputSyncSilenceReleaseMs = 3000;
        uint64_t lastInputSyncMs = lastPeerRxMs;
        mouse::MotionBurst mouseMotion;
        auto applyMotion = [&](const proto::InputMouseMovePayload& move)
        {
            ctx->injector.InjectPacket(reinterpret_cast<const uint8_t*>(&move), sizeof(move));
            if (!move.isAbsolute) return;
            std::lock_guard<std::mutex> lock(ctx->cfgMutex);
            if (ctx->mouseMode == 2 && ctx->config.allowInputControl && !ctx->isExtendedDisplay &&
                ctx->activeDisplayIndex == ctx->captureDisplayIndex.load())
            {
                auto& input = ctx->smartMouseInput;
                ++input.sequence;
                input.timeMs = NowMillis();
                input.x = std::clamp(move.xOrDeltaX, 0.0f, 1.0f);
                input.y = std::clamp(move.yOrDeltaY, 0.0f, 1.0f);
            }
        };
        uint64_t lastAudioPosition = 0;
        uint64_t lastDisplayPosition = 0;
        // Partial updates leave omitted fields available to earlier packets. HDR and YUV always travel together.
        uint64_t lastWidthPosition = 0, lastHeightPosition = 0, lastFpsPosition = 0;
        uint64_t lastBitratePosition = 0, lastColorPosition = 0;
        uint64_t lastKeyboardInputMs = 0;
        uint32_t lastKeyboardRequest = 0;
        keyboard::ReceiveOrder keyboardOrder;
        auto drainKeyboard = [&](uint64_t ms)
        {
            keyboardOrder.Drain(ms,
                [&](const proto::InputKeyboardKeyPayload& key)
                {
                    ctx->injector.InjectPacket(reinterpret_cast<const uint8_t*>(&key), sizeof(key));
                },
                [&](const proto::InputKeyboardStatePayload& state)
                {
                    ctx->injector.ReconcileKeyboard(state.held);
                });
        };
        bool hasAppliedSync = false;
        proto::InputStateSyncPayload appliedSync{};
        auto isPressAlreadyReleased = [&](proto::AppPacketType type, const std::vector<uint8_t>& pkt) -> bool
        {
            if (!hasAppliedSync) return false;
            const auto* h = reinterpret_cast<const proto::AppPacketHeader*>(pkt.data());
            if ((h->flags & proto::kAppFlagHasActionSeq) == 0 || h->reserved == 0) return false;
            if (static_cast<int16_t>(h->reserved - appliedSync.lastActionSeq) > 0) return false;


            if (type == proto::AppPacketType::InputMouseButton && pkt.size() >= sizeof(proto::InputMouseButtonPayload))
            {
                const auto* b = reinterpret_cast<const proto::InputMouseButtonPayload*>(pkt.data());
                return b->isDown && b->button >= 1 && b->button <= proto::kMouseButtonCount &&
                    (appliedSync.mouseButtons & (1U << (b->button - 1))) == 0;
            }
            if (type == proto::AppPacketType::InputKey && pkt.size() >= sizeof(proto::InputKeyPayload))
            {
                const auto* k = reinterpret_cast<const proto::InputKeyPayload*>(pkt.data());
                return k->isDown && k->vkCode < 256 &&
                    (appliedSync.heldKeys[k->vkCode >> 3] & (1U << (k->vkCode & 7))) == 0;
            }
            return false;
        };

        bool consent = false;
        while (!ctx->stopFlag.load())
        {
            const bool pending = LocalConsent::Active();
            if (pending && !consent) ctx->desktopInputResetPending.store(true);
            consent = pending;
            const bool resetDriver = ctx->driverInputResetPending.exchange(false);
            if (ctx->desktopInputResetPending.exchange(false))
            {
                keyboardOrder.DiscardPending();
                ctx->injector.ReleaseAllInputs();
            }
            else if (resetDriver)
            {
                keyboardOrder.DiscardPending();
                ctx->injector.ReleaseKeyboard();
                ctx->injector.ReleaseHeldInput();
            }

            const uint64_t keyboardNow = NowMillis();
            if (lastKeyboardInputMs && keyboardNow - lastKeyboardInputMs >= kInputSyncSilenceReleaseMs)
            {
                keyboardOrder.DiscardPending();
                ctx->injector.ReleaseKeyboard();
                lastKeyboardInputMs = 0;
            }
            drainKeyboard(keyboardNow);

            if (rumblePeer)
            {
                const uint64_t nowMs = NowMillis();
                for (size_t slot = 0; slot < UsbIpVirtualDevices::kMaxVirtualGamepads; ++slot)
                {
                    auto& feedback = rumbleFeedback[slot];
                    const uint16_t motors = ctx->virtualUsb.GetGamepadRumble(slot);
                    if (motors == feedback.motors && (motors == 0 || nowMs < feedback.nextRefreshMs)) continue;
                    proto::HostGamepadRumblePayload pkt{};
                    pkt.sequence = ++feedback.sequence;
                    pkt.controllerIndex = static_cast<uint8_t>(slot);
                    pkt.leftMotor = static_cast<uint8_t>(motors);
                    pkt.rightMotor = static_cast<uint8_t>(motors >> 8);
                    ctx->transport->SendEncrypted(proto::AppPacketType::HostGamepadRumble, &pkt, sizeof(pkt));
                    feedback.motors = motors;
                    feedback.nextRefreshMs = nowMs + 200;
                }
            }
            if (inputSyncPeer)
            {
                const uint64_t syncNowMs = NowMillis();
                if (syncNowMs - lastInputSyncMs >= kInputSyncSilenceReleaseMs && ctx->injector.HasHeldInput())
                {
                    OSM_LOG_WARN("No input state sync for %llu ms; releasing held keys/buttons",
                                 syncNowMs - lastInputSyncMs);
                    ctx->injector.ReleaseHeldInput();
                    lastInputSyncMs = syncNowMs;
                }
            }

            {
                const uint64_t mtuNowMs = NowMillis();
                const int32_t curRoute = ctx->transport->GetTransportRoute();
                const uint32_t curMig = ctx->transport->GetPathMigrationCount();
                const bool curRelay = (curRoute == static_cast<int32_t>(TransportRoute::CloudRelay));
                const int32_t manualPkt = GetNetworkPreferences().packetSizeOverride.load(std::memory_order_relaxed);
                std::vector<uint16_t> dueProbes;
                bool wasDone = false;
                bool nowDone = false;
                size_t lockedPayload = 0;
                bool peerSupported = false;
                {
                    std::lock_guard<std::mutex> ml(ctx->pathMtuMutex);
                    const uint32_t nextProbeId = ctx->mtuProbeIdCounter.load(std::memory_order_relaxed);
                    if (ctx->pathMtu.NeedsReset(curRoute, curMig))
                    {
                        ctx->pathMtu.Reset(curRoute, curMig, mtuNowMs, nextProbeId);
                        ctx->mtuBaselineRttMs.store(0, std::memory_order_relaxed);
                    }
                    wasDone = ctx->pathMtu.IsDone();
                    ctx->pathMtu.CollectDueProbes(
                        mtuNowMs, ctx->transport->GetLastRttMs(), curRelay, manualPkt, nextProbeId, dueProbes);
                    nowDone = ctx->pathMtu.IsDone();
                    lockedPayload = ctx->pathMtu.ConfirmedPayload();
                    peerSupported = ctx->pathMtu.PeerSupportsProbe();
                }
                if (!wasDone && nowDone && !curRelay && manualPkt == 0)
                {
                    OSM_LOG_INFO("PLPMTUD: finalized chunk payload=%zuB (route=%d, peerProbe=%d)",
                                 lockedPayload, curRoute, peerSupported ? 1 : 0);
                }
                for (uint16_t probePayload : dueProbes)
                {
                    const size_t pktBytes = video::PathMtuProber::ProbeAppPacketBytes(probePayload);
                    std::vector<uint8_t> probeBuf(pktBytes, 0);
                    auto* hdr = reinterpret_cast<proto::MtuProbeHeader*>(probeBuf.data());
                    hdr->probeId = ctx->mtuProbeIdCounter.fetch_add(1, std::memory_order_relaxed);
                    hdr->payloadSize = probePayload;
                    bool tooBig = false;
                    ctx->transport->SendEncryptedDontFragment(
                        proto::AppPacketType::MtuProbe, probeBuf.data(), probeBuf.size(), &tooBig);
                    if (tooBig)
                    {
                        bool stepped = false;
                        size_t nextPayload = 0;
                        {
                            std::lock_guard<std::mutex> ml(ctx->pathMtuMutex);
                            stepped = ctx->pathMtu.OnLocalSendTooBig(probePayload);
                            nextPayload = ctx->pathMtu.ConfirmedPayload();
                        }
                        OSM_LOG_INFO("PLPMTUD: local DF limit hit at %uB (active=%zuB, stepped=%d)",
                                     static_cast<unsigned>(probePayload), nextPayload, stepped ? 1 : 0);
                    }
                }
            }

            int r = ctx->transport->ReceiveEncrypted(plain, 10);
            if (r < 0)
            {
                endLostPath(-1, "Transport closed");
                break;
            }
            const uint64_t nowMs = NowMillis();
            if (r == 0 || plain.size() < sizeof(proto::AppPacketHeader))
            {
                const bool relay = ctx->transport->GetTransportRoute() == static_cast<int32_t>(TransportRoute::CloudRelay);
                const uint64_t keepaliveTimeoutMs = relay || ctx->transport->PeerManagesDirectRecovery()
                    ? 35000ULL : 15000ULL;
                if (nowMs - lastPeerRxMs >= keepaliveTimeoutMs)
                {
                    endLostPath(-2, "Client connection timed out");
                    break;
                }
                continue;
            }


            bool closed = false;
            for (int burst = 0; burst < 32 && !ctx->stopFlag.load(); ++burst)
            {
                if (burst > 0)
                {
                    r = ctx->transport->ReceiveEncrypted(plain, 0);
                    if (r < 0)
                    {
                        endLostPath(-1, "Transport closed");
                        closed = true;
                        break;
                    }
                    if (r == 0 || plain.size() < sizeof(proto::AppPacketHeader)) break;
                }

                lastPeerRxMs = nowMs;
                const auto* appHdr = reinterpret_cast<const proto::AppPacketHeader*>(plain.data());
                auto type = static_cast<proto::AppPacketType>(plain[0]);
                if (LocalConsent::Blocks(plain[0])) continue;
                if (type != proto::AppPacketType::InputMouseMove) mouseMotion.Flush(applyMotion);
                if (type == proto::AppPacketType::InputLockPin)
                {
                    if (plain.size() == sizeof(proto::InputLockPinPayload) && CanUseLockPin(ctx))
                    {
                        const auto& pin = *reinterpret_cast<const proto::InputLockPinPayload*>(plain.data());
                        int64_t ready = ctx->lockPinReadyAt.load();
                        if (ready > 0 && pin.readyAtMs == static_cast<uint64_t>(ready) &&
                            NowMillis() - pin.readyAtMs <= proto::kLockPinLifetimeMs &&
                            proto::ValidLockPin(pin.digits, pin.length) &&
                            ctx->lockPinReadyAt.compare_exchange_strong(ready, 0))
                        {
                            std::lock_guard<std::mutex> lock(ctx->sysActionMutex);
                            ctx->pendingLockPin = pin;
                            ctx->sysActionCv.notify_one();
                        }
                    }
                    SecureZeroMemory(plain.data(), plain.size());
                    continue;
                }
                // AudioPing uses the same flag bit for telemetry and reserved for jitter.
                if (type != proto::AppPacketType::Ping && type != proto::AppPacketType::Pong &&
                    type != proto::AppPacketType::AudioPing &&
                    type != proto::AppPacketType::InputKeyboardKey && type != proto::AppPacketType::InputKeyboardState &&
                    (appHdr->flags & proto::kAppFlagHasActionSeq) != 0 && appHdr->reserved != 0)
                {
                    if (!ctx->actionDedup.Accept(appHdr->reserved))
                    {
                        continue;
                    }
                }

                // These controls bypass the input injector. Keep stream and display selection available to viewers.
                if (!ctx->config.allowInputControl &&
                    (type == proto::AppPacketType::ControlSystemAction ||
                     type == proto::AppPacketType::ControlMouseMode ||
                     type == proto::AppPacketType::ControlNativeMouseCursor ||
                     type == proto::AppPacketType::ControlTextFocus ||
                     type == proto::AppPacketType::ControlKeyboard ||
                     type == proto::AppPacketType::ControlVirtualAudio ||
                     type == proto::AppPacketType::ClientMicAudioFrame))
                    continue;

                if (type == proto::AppPacketType::VideoIdrRequest)
                {
                    ctx->videoFec.Reset();
                    const auto route = static_cast<TransportRoute>(ctx->transport->GetTransportRoute());
                    const auto path = std::pair{route, ctx->transport->GetPathMigrationCount()};
                    if (path != idrRequestPath)
                    {
                        idrRequestPath = path;
                        lastIdrRequestMs = idrBurstStartMs = 0;
                        decoderFailureSinceMs = 0;
                    }
                    const bool hdrPlaybackFailure = (appHdr->flags & proto::kVideoIdrFlagHdrPlaybackFailure) != 0;
                    const bool decoderFailure = (hdrPlaybackFailure ||
                        (appHdr->flags & proto::kVideoIdrFlagDecoderFailure) != 0) &&
                        plain.size() == sizeof(proto::VideoDecoderFailurePayload);
                    if (decoderFailure)
                    {
                        const auto& report = *reinterpret_cast<const proto::VideoDecoderFailurePayload*>(plain.data());
                        const HostSessionContext::StreamSize size{report.width, report.height};
                        const bool currentSize = size.width > 0 && size.height > 0 &&
                            (!hdrPlaybackFailure || ctx->cachedPqHdr.load(std::memory_order_relaxed)) &&
                            size.width == ctx->cachedStreamW.load(std::memory_order_relaxed) &&
                            size.height == ctx->cachedStreamH.load(std::memory_order_relaxed);
                        if (currentSize && ctx->clientFeedbackLossPermille.load(std::memory_order_relaxed) < 20)
                        {
                            if (decoderFailureSinceMs == 0 || nowMs - decoderFailureSinceMs >= 8000 ||
                                size != decoderFailureSize || hdrPlaybackFailure != hdrDecoderFailureWindow)
                            {
                                decoderFailureSinceMs = nowMs;
                                decoderFailureSize = size;
                                hdrDecoderFailureWindow = hdrPlaybackFailure;
                                decoderFailures = 1;
                                lastDecoderFailureFrame = report.frameId;
                            }
                            else if (report.frameId > lastDecoderFailureFrame)
                            {
                                lastDecoderFailureFrame = report.frameId;
                                if (++decoderFailures >= 3)
                                {
                                    if (hdrPlaybackFailure) ctx->hdrDecoderRecoverySize.store(size);
                                    else ctx->h264DecoderRecoverySize.store(size);
                                    decoderFailures = 0;
                                    decoderFailureSinceMs = nowMs;
                                }
                            }
                        }
                    }
                    const int32_t cong = ctx->congestionLevel.load(std::memory_order_relaxed);
                    const uint64_t peerRttMs = std::max<uint64_t>(
                        ctx->transport->GetLastRttMs(),
                        ctx->clientFeedbackRttMs.load(std::memory_order_relaxed));
                    const uint64_t baseCooldownMs = (cong >= 2) ? 800ULL : (cong == 1 ? 550ULL : 280ULL);
                    const uint64_t rttFloorMs = std::clamp<uint64_t>(peerRttMs + 160ULL, 280ULL, 900ULL);
                    const uint64_t cooldownMs = std::max(baseCooldownMs, rttFloorMs);
                    const uint64_t lastKeyMs = std::max(
                        ctx->lastKeyFrameEmitMs.load(std::memory_order_relaxed),
                        lastIdrRequestMs);
                    if (lastKeyMs == 0 || (nowMs >= lastKeyMs && nowMs - lastKeyMs >= cooldownMs))
                    {
                        lastIdrRequestMs = nowMs;
                        if (idrBurstStartMs == 0 || nowMs - idrBurstStartMs > 4000ULL)
                        {
                            idrBurstStartMs = nowMs;
                            idrBurstCount = 0;
                        }
                        if (!decoderFailure) ++idrBurstCount;
                        if (!decoderFailure && ((route == TransportRoute::CloudRelay && idrBurstCount >= 2) ||
                            ((route == TransportRoute::P2pIPv4 || route == TransportRoute::PublicIPv6) &&
                             idrBurstCount == 2)))
                        {
                            ctx->emergencyIdrShrinkPending.store(true, std::memory_order_release);
                        }
                        ctx->idrRecoveryPending.store(true, std::memory_order_release);
                        ctx->Encoder().ForceKeyFrame();
                    }
                }
                else if (type == proto::AppPacketType::VideoKeyChunkNack &&
                    plain.size() >= proto::kVideoKeyChunkNackHeaderSize)
                {
                    ctx->videoFec.Reset();
                    const auto* nack = reinterpret_cast<const proto::VideoKeyChunkNackPayload*>(plain.data());
                    const uint16_t count = std::min<uint16_t>(nack->missingCount, proto::kMaxNackChunksPerPacket);
                    const size_t expectedBytes =
                        proto::kVideoKeyChunkNackHeaderSize + static_cast<size_t>(count) * sizeof(uint16_t);
                    if (count > 0 && plain.size() >= expectedBytes)
                    {
                        HostSessionContext::PendingKeyNackRequest req;
                        req.frameId = nack->frameId;
                        req.chunkIndices.assign(nack->missingIndices, nack->missingIndices + count);
                        std::lock_guard<std::mutex> kl(ctx->keyNackMutex);
                        if (ctx->lastKeyCache.frameId == req.frameId &&
                            ctx->lastKeyCache.totalChunks == nack->totalChunks && !ctx->lastKeyCache.data.empty())
                        {
                            if (ctx->pendingKeyNacks.size() >= 4)
                            {
                                ctx->pendingKeyNacks.pop_front();
                            }
                            ctx->pendingKeyNacks.push_back(std::move(req));
                        }
                    }
                }
                else if (type == proto::AppPacketType::Ping && plain.size() >= sizeof(proto::PingPongPayload))
                {
                    auto pong = *reinterpret_cast<const proto::PingPongPayload*>(plain.data());
                    if ((pong.hdr.flags & proto::kPingFlagHasTelemetry) != 0)
                    {
                        const uint32_t rttMs = pong.hdr.reserved;
                        const uint32_t lossPermille = ((pong.hdr.flags >> 1) & proto::kPingMaxLossSteps) *
                                                     proto::kPingLossStepPermille;
                        if (rttMs > 0)
                        {
                            ctx->transport->RecordRttMs(rttMs);
                            uint32_t base = ctx->mtuBaselineRttMs.load(std::memory_order_relaxed);
                            if (base == 0 || rttMs < base)
                                ctx->mtuBaselineRttMs.store(rttMs, std::memory_order_relaxed);
                        }
                        const int32_t routeNow = ctx->transport->GetTransportRoute();
                        const bool lan = routeNow == static_cast<int32_t>(TransportRoute::LanIPv4);
                        const bool isRelay = routeNow == static_cast<int32_t>(TransportRoute::CloudRelay);
                        ctx->videoFec.Observe(nowMs, lan, rttMs, lossPermille);
                        ctx->clientFeedbackRttMs.store(rttMs, std::memory_order_relaxed);
                        ctx->clientFeedbackLossPermille.store(lossPermille, std::memory_order_relaxed);
                        ctx->clientFeedbackSeq.fetch_add(1, std::memory_order_release);

                        const int32_t manualPkt = GetNetworkPreferences().packetSizeOverride.load(std::memory_order_relaxed);
                        const bool congestedWanNow = !lan &&
                            (ctx->congestionLevel.load(std::memory_order_relaxed) >= 2 && lossPermille >= 80U);
                        bool steppedDown = false;
                        bool effectiveShrank = false;
                        size_t newPayload = 0;
                        {
                            std::lock_guard<std::mutex> ml(ctx->pathMtuMutex);
                            const size_t beforeActive = ctx->pathMtu.ActiveChunkPayload(congestedWanNow, manualPkt);
                            steppedDown = ctx->pathMtu.ObserveHostLossHeuristic(
                                nowMs, isRelay, manualPkt, lossPermille, rttMs,
                                ctx->mtuBaselineRttMs.load(std::memory_order_relaxed),
                                ctx->mtuProbeIdCounter.load(std::memory_order_relaxed));
                            newPayload = ctx->pathMtu.ConfirmedPayload();
                            effectiveShrank = ctx->pathMtu.ActiveChunkPayload(congestedWanNow, manualPkt) < beforeActive;
                        }
                        if (steppedDown)
                        {
                            OSM_LOG_WARN("PLPMTUD: host blackhole heuristic (loss=%.1f%%, rtt=%ums) stepped chunk payload down to %zuB",
                                         lossPermille / 10.0, rttMs, newPayload);
                            if (effectiveShrank)
                            {
                                ctx->idrRecoveryPending.store(true, std::memory_order_release);
                                ctx->Encoder().ForceKeyFrame();
                            }
                        }
                    }
                    pong.hdr.flags = recovery::progressFlag;
                    pong.hdr.reserved = recovery::Progress(ctx->frameIdCounter.load(), ctx->audioSeqCounter.load());
                    pong.hostTimeUs = NowMicros();
                    ctx->transport->SendEncrypted(proto::AppPacketType::Pong, &pong, sizeof(pong));
                }
                else if (type == proto::AppPacketType::MtuProbe && plain.size() >= sizeof(proto::MtuProbeHeader))
                {
                    const auto* probe = reinterpret_cast<const proto::MtuProbeHeader*>(plain.data());
                    const size_t expectedBytes = video::PathMtuProber::ProbeAppPacketBytes(probe->payloadSize);
                    if (plain.size() >= expectedBytes)
                    {
                        proto::MtuProbeAckPayload ack{};
                        ack.probeId = probe->probeId;
                        ack.payloadSize = probe->payloadSize;
                        ctx->transport->SendEncrypted(proto::AppPacketType::MtuProbeAck, &ack, sizeof(ack));
                    }
                }
                else if (type == proto::AppPacketType::MtuProbeAck && plain.size() >= sizeof(proto::MtuProbeAckPayload))
                {
                    const auto* ack = reinterpret_cast<const proto::MtuProbeAckPayload*>(plain.data());
                    if ((ack->hdr.flags & proto::kMtuFlagBlackholeHint) != 0)
                    {
                        const int32_t curRoute = ctx->transport->GetTransportRoute();
                        const bool curRelay = (curRoute == static_cast<int32_t>(TransportRoute::CloudRelay));
                        const bool curLan = (curRoute == static_cast<int32_t>(TransportRoute::LanIPv4));
                        const int32_t manualPkt =
                            GetNetworkPreferences().packetSizeOverride.load(std::memory_order_relaxed);
                        if (!curRelay && manualPkt == 0)
                        {
                            const bool congestedWanNow = !curLan &&
                                (ctx->congestionLevel.load(std::memory_order_relaxed) >= 2 &&
                                 ctx->clientFeedbackLossPermille.load(std::memory_order_relaxed) >= 80U);
                            bool steppedDown = false;
                            bool effectiveShrank = false;
                            size_t newPayload = 0;
                            {
                                std::lock_guard<std::mutex> ml(ctx->pathMtuMutex);
                                const size_t beforeActive = ctx->pathMtu.ActiveChunkPayload(congestedWanNow, manualPkt);
                                steppedDown = ctx->pathMtu.OnBlackholeSignal(
                                    nowMs, ctx->mtuProbeIdCounter.load(std::memory_order_relaxed));
                                newPayload = ctx->pathMtu.ConfirmedPayload();
                                effectiveShrank = ctx->pathMtu.ActiveChunkPayload(congestedWanNow, manualPkt) < beforeActive;
                            }
                            if (steppedDown)
                            {
                                OSM_LOG_WARN("PLPMTUD: client reported MTU blackhole; stepped chunk payload down to %zuB",
                                             newPayload);
                                if (effectiveShrank)
                                {
                                    ctx->idrRecoveryPending.store(true, std::memory_order_release);
                                    ctx->Encoder().ForceKeyFrame();
                                }
                            }
                        }
                    }
                    else
                    {
                        bool changed = false;
                        size_t activePayload = 0;
                        {
                            std::lock_guard<std::mutex> ml(ctx->pathMtuMutex);
                            changed = ctx->pathMtu.OnProbeAck(ack->probeId, ack->payloadSize);
                            activePayload = ctx->pathMtu.ConfirmedPayload();
                        }
                        if (changed)
                        {
                            OSM_LOG_INFO("PLPMTUD: probed chunk payload=%zuB confirmed (route=%d)",
                                         activePayload, ctx->transport->GetTransportRoute());
                        }
                    }
                }
                else if (type == proto::AppPacketType::AudioPing &&
                         plain.size() >= sizeof(proto::AudioPingPongPayload))
                {
                    auto pong = *reinterpret_cast<const proto::AudioPingPongPayload*>(plain.data());
                    pong.hostTimeUs = NowMicros();
                    ctx->audio.ObserveAudioNetwork(pong, pong.hostTimeUs);
                    pong.hdr.flags = 0;
                    pong.hdr.reserved = 0;
                    ctx->transport->SendEncrypted(proto::AppPacketType::AudioPong, &pong, sizeof(pong));
                }
                else if (type == proto::AppPacketType::AudioControl &&
                         plain.size() >= sizeof(proto::AudioControlPayload))
                {
                    const auto* control = reinterpret_cast<const proto::AudioControlPayload*>(plain.data());
                    if (control->hdr.flags == recovery::audioOnPrimary) ctx->audioOnPrimary.store(true);
                    ctx->audio.ApplyAudioControl(*control);
                }
                else if (type == proto::AppPacketType::AuthRequest)
                {
                    proto::AuthResponsePayload resp{};
                    resp.hdr.flags = kWindowsPeerCaps;
                    resp.accepted = 1;
                    resp.errorCode = 0;
                    CopyStringSafe(resp.message, sizeof(resp.message), "Authenticated");
                    ctx->transport->SendEncrypted(proto::AppPacketType::AuthResponse, &resp, sizeof(resp));
                }
                else if (type == proto::AppPacketType::ControlSwitchDisplay && plain.size() >= sizeof(
                    proto::ControlSwitchDisplayPayload))
                {
                    if (ctx->isExtendedDisplay)
                    {
                        continue;
                    }
                    const auto* p = reinterpret_cast<const proto::ControlSwitchDisplayPayload*>(plain.data());
                    if ((p->hdr.flags & proto::kAppFlagHasActionSeq) && p->hdr.reserved)
                    {
                        const auto position = ctx->actionDedup.PositionOf(p->hdr.reserved);
                        if (position <= lastDisplayPosition) continue;
                        lastDisplayPosition = position;
                    }
                    bool changed = false;
                    {
                        std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                        const auto& virtualDisplay = ctx->sessionVirtualDisplay;
                        if (ctx->virtualDisplayBusy || IsSuperScreen(ctx)) continue;
                        const std::wstring name = virtualDisplay && p->displayIndex == virtualDisplay->info.displayIndex
                            ? virtualDisplay->name : std::wstring{};
                        if (p->displayIndex >= 0 &&
                            (ctx->activeDisplayIndex != p->displayIndex || ctx->sessionDisplayName != name))
                        {
                            SelectSessionDisplay(ctx, p->displayIndex, name);
                            changed = true;
                        }
                    }
                    NotifyHostStatusDirty(ctx, changed, false);
                }
                else if (type == proto::AppPacketType::ControlDesktopPair &&
                         plain.size() == sizeof(proto::ControlDesktopPairPayload))
                {
                    const auto& request = *reinterpret_cast<const proto::ControlDesktopPairPayload*>(plain.data());
                    if (request.enabled > 1 || request.requestId == 0 || ctx->isExtendedDisplay) continue;
                    {
                        std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                        if (request.requestId != ctx->desktopPairRequestId &&
                            static_cast<int32_t>(request.requestId - ctx->desktopPairRequestId) > 0)
                        {
                            ctx->desktopPairRequestId = request.requestId;
                            const bool allowed = !ctx->sessionLocked && !ctx->secureDesktopActive &&
                                !ctx->virtualDisplayBusy && !IsSessionVirtualDisplaySelected(ctx) && !ctx->privacyScreen.IsActive() &&
                                ctx->mirroredIndex.load() < 0;
                            const bool enabled = request.enabled && allowed;
                            if (enabled != ctx->desktopPairRequested)
                            {
                                ctx->desktopPairRequested = enabled;
                                ctx->reconfigNeeded.store(true);
                            }
                        }
                    }
                    NotifyHostStatusDirty(ctx, true);
                }
                else if ((type == proto::AppPacketType::ControlSessionVirtualDisplay ||
                          type == proto::AppPacketType::ControlSuperScreen) &&
                         plain.size() == sizeof(proto::ControlSessionVirtualDisplayPayload))
                {
                    const auto* request = reinterpret_cast<const proto::ControlSessionVirtualDisplayPayload*>(plain.data());
                    {
                        std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                        const bool exclusive = type == proto::AppPacketType::ControlSuperScreen;
                        if (!(exclusive ? ctx->allowSuperScreen : ctx->allowSessionVirtualDisplay) ||
                            ctx->virtualDisplayBusy || !ctx->transport->IsEncryptionEnabled() ||
                            ctx->pendingSessionVirtualDisplay || request->requestId == 0 ||
                            static_cast<int32_t>(request->requestId - ctx->sessionVirtualDisplayRequestId) <= 0)
                            continue;
                        ctx->pendingSessionVirtualDisplay = *request;
                        ctx->virtualDisplayWork.store(true, std::memory_order_release);
                    }
                    NotifyHostStatusDirty(ctx);
                }
                else if (type == proto::AppPacketType::ControlDisplaySettings &&
                         plain.size() == sizeof(proto::ControlDisplaySettingsPayload))
                {
                    if (!ctx->config.allowInputControl || ctx->isExtendedDisplay ||
                        (ctx->transport->GetPeerCaps() & proto::kPeerCapSystemDisplaySettings) == 0) continue;
                    const auto* p = reinterpret_cast<const proto::ControlDisplaySettingsPayload*>(plain.data());
                    {
                        std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                        ctx->pendingDisplaySetting = *p;
                    }
                    NotifyHostStatusDirty(ctx);
                }
                else if (type == proto::AppPacketType::ControlVideoParams && plain.size() >= sizeof(
                    proto::ControlVideoParamsPayload))
                {
                    const auto* p = reinterpret_cast<const proto::ControlVideoParamsPayload*>(plain.data());
                    const auto position = (p->hdr.flags & proto::kAppFlagHasActionSeq) && p->hdr.reserved
                        ? ctx->actionDedup.PositionOf(p->hdr.reserved) : 0;
                    const auto accept = [position](uint64_t& last)
                    {
                        if (!position) return true;
                        if (position <= last) return false;
                        last = position;
                        return true;
                    };
                    std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                    HostVideoSettings settings = ctx->requestedVideoSettings;
                    if (p->targetWidth >= 0 && accept(lastWidthPosition)) settings.width = p->targetWidth;
                    if (p->targetHeight >= 0 && accept(lastHeightPosition)) settings.height = p->targetHeight;
                    if (p->fps > 0 && accept(lastFpsPosition)) settings.fps = p->fps;
                    if (p->bitrateKbps > 0 && accept(lastBitratePosition)) settings.bitrateKbps = p->bitrateKbps;
                    if (accept(lastColorPosition))
                    {
                        settings.hdr = (p->enableHdr != 0);
                        settings.yuv444 = (p->enableYuv444 != 0);
                    }
                    if (settings == ctx->requestedVideoSettings) continue;
                    const bool requestedFpsChanged = ctx->requestedVideoSettings.fps != settings.fps;
                    ctx->requestedVideoSettings = settings;
                    settings = GetSessionVideoSettings(ctx, ctx->transport->GetTransportRoute());

                    if (settings != ctx->videoSettings)
                    {
                        auto previous = ctx->videoSettings;
                        previous.bitrateKbps = settings.bitrateKbps;
                        ctx->videoSettings = settings;
                        if (settings == previous) ctx->bitrateLimitChanged.store(true);
                        else ctx->reconfigNeeded.store(true);
                    }
                    if (requestedFpsChanged) NotifyHostStatusDirty(ctx);
                }
                else if (type == proto::AppPacketType::ClientCursorImageState &&
                         plain.size() == sizeof(proto::ClientCursorImageStatePayload))
                {
                    const auto* state = reinterpret_cast<const proto::ClientCursorImageStatePayload*>(plain.data());
                    std::lock_guard lock(ctx->cfgMutex);
                    if (cursor::UsesLocalCursor(ctx->mouseMode) && state->hdr.flags == cursor::ModeFlag(ctx->mouseMode))
                    {
                        ctx->cursorImageMode = ctx->mouseMode;
                        ctx->cursorImageReceived = state->receivedRevision;
                    }
                }
                else if (type == proto::AppPacketType::ControlMouseMode && plain.size() >= sizeof(
                    proto::ControlMouseModePayload))
                {
                    const auto* p = reinterpret_cast<const proto::ControlMouseModePayload*>(plain.data());
                    {
                        std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                        const int32_t mode = std::clamp(p->mouseMode, 0, 2);
                        if (ctx->mouseMode != mode)
                        {
                            ctx->smartMouse = {};
                            ctx->smartMouseDisplayIndex = -1;
                            ctx->smartMouseInput.timeMs = 0;
                            ++ctx->smartMouseGeneration;
                        }
                        ctx->mouseMode = mode;
                        if (cursor::UsesLocalCursor(mode)) ctx->refreshControllerCursor = true;
                        ctx->hideHostCursorInHostMode = (p->hideHostCursor != proto::kHideHostCursorOff);
                        ctx->hideHostCursorOnSecureDesktop = (p->hideHostCursor == proto::kHideHostCursorAlways);
                        ApplyHostMouseModeLocked(ctx);
                    }
                    NotifyHostStatusDirty(ctx);
                }
                else if (type == proto::AppPacketType::ControlNativeMouseCursor && plain.size() >= sizeof(proto::ControlNativeMouseCursorPayload))
                {
                    const auto* p = reinterpret_cast<const proto::ControlNativeMouseCursorPayload*>(plain.data());
                    std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                    ctx->webNativeMouseCursor = p->enabled != 0;
                    ApplyHostMouseModeLocked(ctx);
                }
                else if (type == proto::AppPacketType::ControlVirtualAudio && plain.size() >= sizeof(
                    proto::ControlVirtualAudioPayload))
                {
                    if (ctx->isExtendedDisplay) continue;
                    const auto* p = reinterpret_cast<const proto::ControlVirtualAudioPayload*>(plain.data());
                    if ((p->hdr.flags & proto::kAppFlagHasActionSeq) && p->hdr.reserved)
                    {
                        const auto position = ctx->actionDedup.PositionOf(p->hdr.reserved);
                        if (position <= lastAudioPosition) continue;
                        lastAudioPosition = position;
                    }
                    bool spkOk = ctx->virtualUsb.SetVirtualSpeakerEnabled(p->virtualSpeakerEnabled != 0);
                    bool micOk = ctx->virtualUsb.SetVirtualMicEnabled(p->virtualMicEnabled != 0);
                    const bool speakerFailed = p->virtualSpeakerEnabled && !spkOk;
                    const bool micFailed = p->virtualMicEnabled && !micOk;
                    const char* action = "AUDIO_UPDATED";
                    if (speakerFailed && ctx->virtualUsb.LastSpeakerRouteFailed())
                    {
                        action = "VIRTUAL_SPEAKER_ROUTE_FAILED";
                    }
                    else if (speakerFailed || micFailed)
                    {
                        action = UsbIpVirtualDevices::IsDriverAvailable()
                                     ? "VIRTUAL_AUDIO_ATTACH_FAILED"
                                     : "AUDIO_DRIVER_UNAVAILABLE";
                    }
                    {
                        std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                        ctx->virtualMicAccepted = p->virtualMicEnabled && micOk;
                        ctx->virtualAudioSeq = (p->hdr.flags & proto::kAppFlagHasActionSeq) ? p->hdr.reserved : 0;
                        ctx->lastActionMsg = action;
                        ++ctx->lastActionSeq;
                    }
                    NotifyHostStatusDirty(ctx);
                }
                else if (type == proto::AppPacketType::ControlSystemAction && plain.size() >= sizeof(
                    proto::ControlSystemActionPayload))
                {
                    if (ctx->isExtendedDisplay) continue;
                    const auto* p = reinterpret_cast<const proto::ControlSystemActionPayload*>(plain.data());
                    if (p->action == static_cast<int32_t>(proto::SystemActionId::PrepareLockPin))
                    {
                        if (!CanUseLockPin(ctx) || ctx->lockPinRequested) continue;
                        ctx->lockPinRequested = true;
                    }
                    {
                        std::lock_guard<std::mutex> sl(ctx->sysActionMutex);
                        ctx->sysActionQueue.push_back(p->action);
                    }
                    ctx->sysActionCv.notify_one();
                }
                else if (type == proto::AppPacketType::ControlTextFocus && plain.size() >= sizeof(
                    proto::ControlTextFocusPayload))
                {
                    const auto* p = reinterpret_cast<const proto::ControlTextFocusPayload*>(plain.data());
                    if (p->enabled != 0)
                    {
                        ctx->textFocus.Start([ctx](const HostTextFocus::State& s)
                        {
                            if (ctx->stopFlag.load() || !ctx->transport) return;
                            proto::HostTextFocusPayload pkt{};
                            pkt.active = s.active ? 1 : 0;
                            pkt.hasRect = s.hasRect ? 1 : 0;
                            pkt.serial = s.serial;
                            pkt.x = s.x;
                            pkt.y = s.y;
                            pkt.w = s.w;
                            pkt.h = s.h;
                            ctx->transport->SendEncrypted(proto::AppPacketType::HostTextFocus, &pkt, sizeof(pkt));
                        });
                    }
                    else
                    {
                        ctx->textFocus.Stop();
                    }
                }
                else if (type == proto::AppPacketType::ClientMicAudioFrame &&
                    plain.size() >= sizeof(proto::AudioFrameHeader))
                {
                    const auto* hdr = reinterpret_cast<const proto::AudioFrameHeader*>(plain.data());
                    if (plain.size() >= sizeof(proto::AudioFrameHeader) + hdr->payloadBytes)
                    {
                        ctx->audio.PushClientMicOpus(
                            plain.data() + sizeof(proto::AudioFrameHeader),
                            hdr->payloadBytes,
                            hdr->sampleRate,
                            hdr->channels,
                            hdr->sampleCount);
                    }
                }
                else if (type == proto::AppPacketType::AudioControl &&
                    plain.size() >= sizeof(proto::AudioControlPayload))
                {
                    const auto* ctrl = reinterpret_cast<const proto::AudioControlPayload*>(plain.data());
                    ctx->audio.SetPaused(ctrl->muted != 0);
                }
                else if (type == proto::AppPacketType::AuxData && plain.size() > sizeof(proto::AppPacketHeader))
                {
                    auto data = plain.data() + sizeof(proto::AppPacketHeader);
                    auto bytes = plain.size() - sizeof(proto::AppPacketHeader);
                    if (ink::Envelope(data, bytes))
                    {
                        if (ink::Valid(data, bytes))
                        {
                            std::lock_guard lock(ctx->cfgMutex);
                            if (!ctx->secureDesktopActive && !ctx->sessionLocked)
                                ctx->annotation.Receive(data, bytes, ctx->injector.GetTargetDisplayRect());
                        }
                        continue;
                    }
                    if (ctx->config.allowInputControl && ctx->callbacks.onAuxData)
                    {
                        ctx->callbacks.onAuxData(
                            plain.data() + sizeof(proto::AppPacketHeader),
                            static_cast<int32_t>(plain.size() - sizeof(proto::AppPacketHeader)));
                    }
                }
                else if (type == proto::AppPacketType::Disconnect)
                {
                    OSM_LOG_INFO("Controller disconnect received (route=%d, interrupted=%d)",
                                 ctx->transport->GetTransportRoute(), appHdr->flags == recovery::interruptedFlag ? 1 : 0);
                    ctx->stopFlag.store(true);
                    if (ctx->callbacks.onEnded)
                    {
                        ctx->callbacks.onEnded(0, appHdr->flags == recovery::interruptedFlag
                            ? "NETWORK_PATH_LOST" : "Peer disconnected");
                    }
                    closed = true;
                    break;
                }
                else if (type == proto::AppPacketType::InputStateSync &&
                    plain.size() >= sizeof(proto::InputStateSyncPayload))
                {
                    const auto* sync = reinterpret_cast<const proto::InputStateSyncPayload*>(plain.data());
                    lastInputSyncMs = nowMs;
                    if (ctx->actionDedup.IsNotNewerThan(sync->lastActionSeq))
                    {
                        appliedSync = *sync;
                        hasAppliedSync = true;
                        ctx->injector.ReconcileHeldInput(sync->mouseButtons, sync->heldKeys);
                    }
                }
                else if (type == proto::AppPacketType::ControlKeyboard && plain.size() == sizeof(proto::ControlKeyboardPayload))
                {
                    const auto& request = *reinterpret_cast<const proto::ControlKeyboardPayload*>(plain.data());
                    if (request.request <= lastKeyboardRequest || request.backend > proto::InputBackend::HidMaestro) continue;
                    lastKeyboardRequest = request.request;
                    {
                        std::lock_guard lock(ctx->cfgMutex);
                        if ((request.backend != proto::InputBackend::UserMode && !CanUseDriverInputLocked(ctx)) ||
                            (request.backend == proto::InputBackend::HidMaestro && !ctx->injector.HasHidMaestro()))
                        {
                            NotifyHostStatusDirty(ctx);
                            continue;
                        }
                        if (ctx->inputSelection.requested == request.backend &&
                            ctx->inputSelection.status != VirtualInputStatus::Unavailable)
                            continue;
                    }
                    keyboardOrder.DiscardPending();
                    ctx->injector.ReleaseKeyboard();
                    ctx->injector.ReleaseHeldInput();
                    {
                        std::lock_guard lock(ctx->cfgMutex);
                        SelectInputBackendLocked(ctx, CanUseDriverInputLocked(ctx)
                            ? request.backend : proto::InputBackend::UserMode);
                    }
                    NotifyHostStatusDirty(ctx);
                }
                else if (type == proto::AppPacketType::InputKeyboardKey && plain.size() == sizeof(proto::InputKeyboardKeyPayload))
                {
                    const auto& key = *reinterpret_cast<const proto::InputKeyboardKeyPayload*>(plain.data());
                    if (!ctx->config.allowInputControl || !keyboard::IsValid(key)) continue;
                    if (keyboardOrder.Advance(key.generation)) ctx->injector.ReleaseKeyboard();
                    if (keyboardOrder.Push(key)) lastKeyboardInputMs = NowMillis();
                    drainKeyboard(NowMillis());
                }
                else if (type == proto::AppPacketType::InputKeyboardState && plain.size() == sizeof(proto::InputKeyboardStatePayload))
                {
                    const auto& state = *reinterpret_cast<const proto::InputKeyboardStatePayload*>(plain.data());
                    if (!ctx->config.allowInputControl) continue;
                    if (keyboardOrder.Advance(state.generation)) ctx->injector.ReleaseKeyboard();
                    if (keyboardOrder.Push(state)) lastKeyboardInputMs = NowMillis();
                    drainKeyboard(NowMillis());
                }
                else if (type == proto::AppPacketType::InputMouseMove && plain.size() >= sizeof(proto::InputMouseMovePayload))
                {
                    mouseMotion.Push(*reinterpret_cast<const proto::InputMouseMovePayload*>(plain.data()), applyMotion);
                }
                else
                {
                    const bool replayAsTap = isPressAlreadyReleased(type, plain);
                    ctx->injector.InjectPacket(plain.data(), plain.size());
                    if (replayAsTap)
                    {
                        std::vector<uint8_t> up(plain);
                        if (type == proto::AppPacketType::InputMouseButton)
                        {
                            reinterpret_cast<proto::InputMouseButtonPayload*>(up.data())->isDown = 0;
                        }
                        else
                        {
                            reinterpret_cast<proto::InputKeyPayload*>(up.data())->isDown = 0;
                        }
                        ctx->injector.InjectPacket(up.data(), up.size());
                    }
                }
            }
            if (closed || ctx->stopFlag.load()) break;
            mouseMotion.Flush(applyMotion);
        }
    }

    void HostAudioRecvLoop(HostSessionContext* ctx, OsmiumTransport* audioTransport)
    {
        if (!ctx || !audioTransport) return;
        SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_NORMAL);
        std::vector<uint8_t> plain;

        while (!ctx->stopFlag.load(std::memory_order_acquire))
        {
            if (ctx->audioTransport.load(std::memory_order_acquire) != audioTransport) break;

            int r = audioTransport->ReceiveEncrypted(plain, 20);
            if (r < 0)
            {
                OSM_LOG_WARN("Host independent audio channel ended; video session remains unaffected");
                break;
            }
            if (r == 0 || plain.size() < sizeof(proto::AppPacketHeader)) continue;

            auto type = static_cast<proto::AppPacketType>(plain[0]);
            if (ctx->config.allowInputControl && type == proto::AppPacketType::ClientMicAudioFrame &&
                plain.size() >= sizeof(proto::AudioFrameHeader))
            {
                const auto* hdr = reinterpret_cast<const proto::AudioFrameHeader*>(plain.data());
                if (plain.size() >= sizeof(proto::AudioFrameHeader) + hdr->payloadBytes)
                {
                    ctx->audio.PushClientMicOpus(
                        plain.data() + sizeof(proto::AudioFrameHeader),
                        hdr->payloadBytes,
                        hdr->sampleRate,
                        hdr->channels,
                        hdr->sampleCount);
                }
            }
            else if (type == proto::AppPacketType::AudioPing && plain.size() >= sizeof(proto::AudioPingPongPayload))
            {
                auto pong = *reinterpret_cast<const proto::AudioPingPongPayload*>(plain.data());
                pong.hostTimeUs = NowMicros();
                ctx->audio.ObserveAudioNetwork(pong, pong.hostTimeUs);
                pong.hdr.flags = 0;
                pong.hdr.reserved = 0;
                audioTransport->SendEncrypted(proto::AppPacketType::AudioPong, &pong, sizeof(pong));
            }
            else if (type == proto::AppPacketType::AudioControl && plain.size() >= sizeof(proto::AudioControlPayload))
            {
                const auto* control = reinterpret_cast<const proto::AudioControlPayload*>(plain.data());
                ctx->audio.ApplyAudioControl(*control);
            }
            else if (type == proto::AppPacketType::Disconnect)
            {
                break;
            }
        }
    }

    struct AssembledVideoFrame
    {
        uint32_t frameId = 0;
        proto::VideoCodecId codecId = proto::VideoCodecId::H264;
        bool isKeyFrame = false;
        int width = 0;
        int height = 0;
        uint8_t colorFlags = 0;
        uint64_t captureTimeUs = 0;
        uint64_t assembledUs = 0;
        std::vector<uint8_t> payload;
    };

    struct PendingFrameChunks
    {
        struct FecBlock
        {
            uint16_t start = 0;
            uint8_t dataCount = 0;
            uint8_t parityCount = 0;
            uint8_t parityReceived = 0;
            std::vector<uint8_t> parityMask;
            std::vector<uint8_t> parity;
        };

        proto::VideoCodecId codecId = proto::VideoCodecId::H264;
        bool isKeyFrame = false;
        bool fecRepaired = false;
        int width = 0;
        int height = 0;
        uint8_t colorFlags = 0;
        uint64_t captureTimeUs = 0;
        uint16_t totalChunks = 0;
        uint16_t receivedCount = 0;
        uint32_t chunkStride = 0;
        uint32_t lastChunkSize = 0;
        uint32_t frameBytes = 0;
        uint64_t createdMs = 0;
        uint64_t lastChunkMs = 0;
        uint64_t lastNackMs = 0;
        uint8_t nackAttempts = 0;
        std::vector<uint8_t> receivedMask;
        std::vector<uint8_t> flatBuf;
        std::vector<uint8_t> lastChunkBuf;
        std::vector<FecBlock> fecBlocks;
    };

    using SessionVideoDecodeGate = osmium::VideoDecodeGate<AssembledVideoFrame>;

    struct ReassemblyDiag
    {
        std::atomic<uint32_t> assembledKey{0};
        std::atomic<uint32_t> assembledP{0};
        std::atomic<uint32_t> invalidChunk{0};
        std::atomic<uint32_t> dupChunk{0};
        std::atomic<uint32_t> evictedKey{0};
        std::atomic<uint32_t> evictedP{0};
        std::atomic<uint32_t> fecParityRecv{0};
        std::atomic<uint32_t> fecRecoveredChunks{0};
        std::atomic<uint32_t> fecRecoveredFrames{0};
        uint64_t lastEvictKeyLogMs = 0;
    };


    struct CompletedFrameRing
    {
        uint32_t ids[512] = {};

        bool Contains(uint32_t id) const { return id != 0 && ids[id & 511U] == id; }
        void Add(uint32_t id) { ids[id & 511U] = id; }
    };

    PendingFrameChunks* AcquirePendingFrame(
        std::map<uint32_t, PendingFrameChunks>& pending,
        uint32_t frameId,
        uint16_t totalChunks,
        uint8_t codecId,
        bool isKey,
        uint16_t width,
        uint16_t height,
        uint8_t colorFlags,
        uint64_t captureTimeUs,
        uint64_t nowMs,
        ReassemblyDiag* diag)
    {
        if (pending.find(frameId) == pending.end())
        {
            constexpr size_t kMaxPendingReasmFrames = 64;
            while (pending.size() >= kMaxPendingReasmFrames)
            {
                auto victim = pending.end();
                for (auto it = pending.begin(); it != pending.end(); ++it)
                {
                    if (!it->second.isKeyFrame)
                    {
                        victim = it;
                        break;
                    }
                }
                if (victim == pending.end())
                {
                    victim = pending.begin();
                }
                if (diag)
                {
                    if (victim->second.isKeyFrame)
                    {
                        const uint32_t evK = diag->evictedKey.fetch_add(1, std::memory_order_relaxed) + 1;
                        if (evK <= 5 || (nowMs - diag->lastEvictKeyLogMs) >= 2000ULL)
                        {
                            diag->lastEvictKeyLogMs = nowMs;
                            OSM_LOG_WARN(
                                "Client reasm evicted IN-FLIGHT KEYFRAME frameId=%u (%u/%u chunks, age=%llums) for new frameId=%u (isKey=%d, evK=%u)",
                                victim->first, victim->second.receivedCount, victim->second.totalChunks,
                                nowMs >= victim->second.createdMs ? (nowMs - victim->second.createdMs) : 0ULL,
                                frameId, isKey ? 1 : 0, evK);
                        }
                    }
                    else
                    {
                        diag->evictedP.fetch_add(1, std::memory_order_relaxed);
                    }
                }
                pending.erase(victim);
            }
        }

        auto& pf = pending[frameId];
        if (pf.receivedMask.empty())
        {
            pf.codecId = static_cast<proto::VideoCodecId>(codecId);
            pf.isKeyFrame = isKey;
            pf.width = width;
            pf.height = height;
            pf.colorFlags = colorFlags;
            pf.captureTimeUs = captureTimeUs;
            pf.totalChunks = totalChunks;
            pf.receivedMask.assign(totalChunks, 0);
            pf.createdMs = nowMs;
            pf.lastChunkMs = nowMs;
            pf.lastNackMs = 0;
            pf.nackAttempts = 0;
        }
        else if (pf.totalChunks != totalChunks)
        {
            if (diag) diag->invalidChunk.fetch_add(1, std::memory_order_relaxed);
            return nullptr;
        }
        return &pf;
    }

    bool EnsurePendingStride(PendingFrameChunks& pf, uint32_t stride)
    {
        if (pf.chunkStride != 0) return pf.chunkStride == stride;
        if (stride == 0 || stride > 32768) return false;
        pf.chunkStride = stride;
        pf.flatBuf.resize(static_cast<size_t>(pf.totalChunks) * pf.chunkStride);
        if (!pf.lastChunkBuf.empty())
        {
            const size_t lastOff = static_cast<size_t>(pf.totalChunks - 1) * pf.chunkStride;
            if (pf.lastChunkBuf.size() > pf.chunkStride)
            {
                pf.flatBuf.resize(lastOff + pf.lastChunkBuf.size());
            }
            memcpy(pf.flatBuf.data() + lastOff, pf.lastChunkBuf.data(), pf.lastChunkBuf.size());
            pf.lastChunkSize = static_cast<uint32_t>(pf.lastChunkBuf.size());
            pf.lastChunkBuf.clear();
            pf.lastChunkBuf.shrink_to_fit();
        }
        return true;
    }


    void TryRecoverFecBlock(PendingFrameChunks& pf, PendingFrameChunks::FecBlock& blk, ReassemblyDiag* diag)
    {
        if (pf.chunkStride == 0 || pf.frameBytes == 0) return;
        const int k = blk.dataCount;
        const int m = blk.parityCount;
        int missing = 0;
        for (int i = 0; i < k; ++i)
        {
            if (pf.receivedMask[blk.start + i] == 0) ++missing;
        }
        if (missing == 0 || blk.parityReceived < missing) return;

        const size_t stride = pf.chunkStride;
        const size_t fullBytes = static_cast<size_t>(pf.totalChunks) * stride;
        if (pf.flatBuf.size() != fullBytes) return;

        uint8_t* shards[fec::kMaxBlockShards];
        uint8_t present[fec::kMaxBlockShards];
        for (int i = 0; i < k; ++i)
        {
            shards[i] = pf.flatBuf.data() + static_cast<size_t>(blk.start + i) * stride;
            present[i] = pf.receivedMask[blk.start + i];
        }
        for (int j = 0; j < m; ++j)
        {
            shards[k + j] = blk.parity.data() + static_cast<size_t>(j) * stride;
            present[k + j] = blk.parityMask[j];
        }
        if (!fec::Reconstruct(shards, present, k, m, stride)) return;

        for (int i = 0; i < k; ++i)
        {
            const uint16_t ci = static_cast<uint16_t>(blk.start + i);
            if (pf.receivedMask[ci] != 0) continue;
            pf.receivedMask[ci] = 1;
            pf.receivedCount++;
            if (ci + 1 == pf.totalChunks)
            {
                pf.lastChunkSize = pf.frameBytes - static_cast<uint32_t>((pf.totalChunks - 1) * stride);
            }
        }
        pf.fecRepaired = true;
        if (diag) diag->fecRecoveredChunks.fetch_add(static_cast<uint32_t>(missing), std::memory_order_relaxed);
    }

    bool FinalizePendingFrame(
        std::map<uint32_t, PendingFrameChunks>& pending,
        uint32_t& lastCompletedKeyFrameId,
        uint32_t frameId,
        PendingFrameChunks& pf,
        AssembledVideoFrame& outFrame,
        ReassemblyDiag* diag,
        CompletedFrameRing* completed)
    {
        const size_t finalSize = static_cast<size_t>(pf.totalChunks - 1) * pf.chunkStride + pf.lastChunkSize;
        pf.flatBuf.resize(finalSize);

        outFrame.frameId = frameId;
        outFrame.codecId = pf.codecId;
        outFrame.isKeyFrame = pf.isKeyFrame;
        outFrame.width = pf.width;
        outFrame.height = pf.height;
        outFrame.colorFlags = pf.colorFlags;
        outFrame.captureTimeUs = pf.captureTimeUs;
        outFrame.payload = std::move(pf.flatBuf);

        if (completed) completed->Add(frameId);
        if (diag && pf.fecRepaired) diag->fecRecoveredFrames.fetch_add(1, std::memory_order_relaxed);

        if (outFrame.isKeyFrame)
        {
            if (diag) diag->assembledKey.fetch_add(1, std::memory_order_relaxed);
            lastCompletedKeyFrameId = frameId;
            for (auto it = pending.begin(); it != pending.end();)
            {
                if (it->first < frameId) it = pending.erase(it);
                else ++it;
            }
        }
        else if (diag)
        {
            diag->assembledP.fetch_add(1, std::memory_order_relaxed);
        }
        pending.erase(frameId);
        return true;
    }

    bool TryAssembleVideoChunk(
        std::map<uint32_t, PendingFrameChunks>& pending,
        uint32_t& lastCompletedKeyFrameId,
        const proto::VideoChunkHeader* hdr,
        const uint8_t* dataPtr,
        size_t dataBytes,
        uint64_t nowMs,
        AssembledVideoFrame& outFrame,
        ReassemblyDiag* diag = nullptr,
        CompletedFrameRing* completed = nullptr)
    {
        if (hdr->totalChunks == 0 || hdr->chunkIndex >= hdr->totalChunks)
        {
            if (diag) diag->invalidChunk.fetch_add(1, std::memory_order_relaxed);
            return false;
        }
        const bool isKey = hdr->isKeyFrame != 0;


        if ((isKey && hdr->frameId <= lastCompletedKeyFrameId) || (completed && completed->Contains(hdr->frameId)))
        {
            if (diag) diag->dupChunk.fetch_add(1, std::memory_order_relaxed);
            return false;
        }

        if (hdr->totalChunks == 1)
        {
            outFrame.frameId = hdr->frameId;
            outFrame.codecId = static_cast<proto::VideoCodecId>(hdr->codecId);
            outFrame.isKeyFrame = isKey;
            outFrame.width = hdr->width;
            outFrame.height = hdr->height;
            outFrame.colorFlags = hdr->colorFlags;
            outFrame.captureTimeUs = hdr->captureTimeUs;
            outFrame.payload.assign(dataPtr, dataPtr + dataBytes);
            if (completed) completed->Add(hdr->frameId);
            pending.erase(hdr->frameId);

            if (isKey)
            {
                if (diag) diag->assembledKey.fetch_add(1, std::memory_order_relaxed);
                lastCompletedKeyFrameId = hdr->frameId;
                for (auto it = pending.begin(); it != pending.end();)
                {
                    if (it->first < hdr->frameId) it = pending.erase(it);
                    else ++it;
                }
            }
            else if (diag)
            {
                diag->assembledP.fetch_add(1, std::memory_order_relaxed);
            }
            return true;
        }

        PendingFrameChunks* pfp = AcquirePendingFrame(
            pending, hdr->frameId, hdr->totalChunks, hdr->codecId, isKey, hdr->width, hdr->height,
            hdr->colorFlags, hdr->captureTimeUs, nowMs, diag);
        if (!pfp) return false;
        auto& pf = *pfp;

        if (pf.receivedMask[hdr->chunkIndex] != 0)
        {
            if (diag) diag->dupChunk.fetch_add(1, std::memory_order_relaxed);
            return false;
        }
        pf.lastChunkMs = nowMs;

        const bool isLastChunk = (hdr->chunkIndex + 1 == pf.totalChunks);
        if (!isLastChunk)
        {
            if (dataBytes == 0 || !EnsurePendingStride(pf, static_cast<uint32_t>(std::min<size_t>(dataBytes, 65536))))
            {
                if (diag) diag->invalidChunk.fetch_add(1, std::memory_order_relaxed);
                return false;
            }

            const size_t offset = static_cast<size_t>(hdr->chunkIndex) * pf.chunkStride;
            memcpy(pf.flatBuf.data() + offset, dataPtr, dataBytes);
        }
        else
        {
            if (pf.chunkStride == 0)
            {
                pf.lastChunkBuf.assign(dataPtr, dataPtr + dataBytes);
                pf.lastChunkSize = static_cast<uint32_t>(dataBytes);
            }
            else
            {
                const size_t lastOff = static_cast<size_t>(pf.totalChunks - 1) * pf.chunkStride;
                if (dataBytes > pf.chunkStride)
                {
                    pf.flatBuf.resize(lastOff + dataBytes);
                }
                memcpy(pf.flatBuf.data() + lastOff, dataPtr, dataBytes);
                pf.lastChunkSize = static_cast<uint32_t>(dataBytes);
            }
        }

        pf.receivedMask[hdr->chunkIndex] = 1;
        pf.receivedCount++;

        if (pf.receivedCount != pf.totalChunks && !pf.fecBlocks.empty())
        {
            for (auto& blk : pf.fecBlocks)
            {
                if (hdr->chunkIndex >= blk.start && hdr->chunkIndex < blk.start + blk.dataCount)
                {
                    TryRecoverFecBlock(pf, blk, diag);
                    break;
                }
            }
        }

        if (pf.receivedCount != pf.totalChunks)
        {
            return false;
        }
        return FinalizePendingFrame(pending, lastCompletedKeyFrameId, hdr->frameId, pf, outFrame, diag, completed);
    }

    bool TryAssembleVideoFecChunk(
        std::map<uint32_t, PendingFrameChunks>& pending,
        uint32_t& lastCompletedKeyFrameId,
        const proto::VideoFecHeader* fh,
        const uint8_t* dataPtr,
        size_t dataBytes,
        uint64_t nowMs,
        AssembledVideoFrame& outFrame,
        ReassemblyDiag* diag = nullptr,
        CompletedFrameRing* completed = nullptr)
    {
        const int k = fh->blockDataCount;
        const int m = fh->blockParityCount;
        const size_t stride = fh->shardBytes;
        const size_t total = fh->totalChunks;
        if (total == 0 || !fec::IsValidBlock(k, m) || fh->parityIndex >= m ||
            static_cast<size_t>(fh->blockStart) + static_cast<size_t>(k) > total ||
            stride == 0 || stride > 32768 || dataBytes != stride ||
            fh->frameBytes <= (total - 1) * stride || fh->frameBytes > total * stride)
        {
            if (diag) diag->invalidChunk.fetch_add(1, std::memory_order_relaxed);
            return false;
        }
        if (diag) diag->fecParityRecv.fetch_add(1, std::memory_order_relaxed);


        const bool isKey = fh->isKeyFrame != 0;
        if ((isKey && fh->frameId <= lastCompletedKeyFrameId) || (completed && completed->Contains(fh->frameId)))
        {
            return false;
        }

        PendingFrameChunks* pfp = AcquirePendingFrame(
            pending, fh->frameId, fh->totalChunks, fh->codecId, isKey, fh->width, fh->height,
            fh->colorFlags, fh->captureTimeUs, nowMs, diag);
        if (!pfp) return false;
        auto& pf = *pfp;
        if (!EnsurePendingStride(pf, static_cast<uint32_t>(stride)) ||
            (pf.frameBytes != 0 && pf.frameBytes != fh->frameBytes))
        {
            if (diag) diag->invalidChunk.fetch_add(1, std::memory_order_relaxed);
            return false;
        }
        pf.frameBytes = fh->frameBytes;

        PendingFrameChunks::FecBlock* blk = nullptr;
        for (auto& b : pf.fecBlocks)
        {
            if (b.start == fh->blockStart)
            {
                blk = &b;
                break;
            }
        }
        if (!blk)
        {
            pf.fecBlocks.emplace_back();
            blk = &pf.fecBlocks.back();
            blk->start = fh->blockStart;
            blk->dataCount = static_cast<uint8_t>(k);
            blk->parityCount = static_cast<uint8_t>(m);
            blk->parityMask.assign(static_cast<size_t>(m), 0);
            blk->parity.assign(static_cast<size_t>(m) * stride, 0);
        }
        else if (blk->dataCount != k || blk->parityCount != m)
        {
            if (diag) diag->invalidChunk.fetch_add(1, std::memory_order_relaxed);
            return false;
        }
        if (blk->parityMask[fh->parityIndex] != 0)
        {
            if (diag) diag->dupChunk.fetch_add(1, std::memory_order_relaxed);
            return false;
        }

        memcpy(blk->parity.data() + static_cast<size_t>(fh->parityIndex) * stride, dataPtr, stride);
        blk->parityMask[fh->parityIndex] = 1;
        blk->parityReceived++;
        pf.lastChunkMs = nowMs;

        TryRecoverFecBlock(pf, *blk, diag);
        if (pf.receivedCount != pf.totalChunks)
        {
            return false;
        }
        return FinalizePendingFrame(pending, lastCompletedKeyFrameId, fh->frameId, pf, outFrame, diag, completed);
    }

    struct PendingUdpAction
    {
        proto::AppPacketType type = proto::AppPacketType::InputKey;
        std::vector<uint8_t> payload;
        uint64_t firstSendUs = 0;
        uint64_t nextSendUs = 0;
        int copiesSent = 0;
    };

    enum class KeyboardCommandKind : uint8_t { Key, LegacyKey, Reset, Preference, Text };

    struct KeyboardCommand
    {
        KeyboardCommandKind kind = KeyboardCommandKind::Reset;
        proto::InputKeyboardKeyPayload key{};
        proto::InputKeyPayload legacy{};
        proto::InputBackend backend = proto::InputBackend::UserMode;
        std::vector<uint8_t> text;
    };


    constexpr uint64_t kUdpActionRetxOffsetsUs[] = {4000ULL, 15000ULL, 45000ULL, 120000ULL};

    struct EmbeddedClientContext
    {
        explicit EmbeddedClientContext(bool viewer) : viewOnly(viewer) {}
        const bool viewOnly;
        OsmiumTransport* transport = nullptr;
        std::atomic<OsmiumTransport*> audioTransport{nullptr};
        std::mutex audioAttachMutex;
        std::atomic<bool> audioMuted{false};
        OsmiumClientConfig config{};
        std::string preferredDecoderGpuId;
        OsmiumClientCallbacks callbacks{};

        ClientVideoDecoder decoder;
        ClientAudioPlayer audioPlayer;
        ClientMicCapture micCapture;
        std::mutex micMutex;
        uint16_t micRequestSeq = 0;
        uint16_t lastAudioSeq = 0;
        std::string micDeviceId;
        std::atomic<uint16_t> activeMicSeq{0};
        std::atomic<uint64_t> micDeadlineMs{0};

        std::atomic<bool> stopFlag{false};
        std::atomic<bool> remoteEnded{false};
        std::atomic<bool> transportLost{false};
        std::mutex endReasonMutex;
        std::string remoteEndReason;

        std::mutex queueMutex;
        std::condition_variable queueCv;
        std::deque<AssembledVideoFrame> frameQueue;
        SessionVideoDecodeGate decodeGate;

        std::atomic<uint32_t> actionSeqCounter{1};
        std::mutex retxMutex;
        std::deque<PendingUdpAction> udpRetxQueue;
        std::mutex keyboardMutex;
        std::condition_variable keyboardCv;
        std::deque<KeyboardCommand> keyboardQueue;
        std::thread keyboardThread;


        std::mutex inputStateMutex;
        uint8_t heldMouseButtons = 0;
        uint16_t mousePressIds[proto::kMouseButtonCount]{};
        uint8_t heldKeys[32] = {};
        uint16_t heldKeyScan[256] = {};
        uint8_t heldKeyExt[256] = {};
        uint64_t nextInputSyncMs = 0;
        uint8_t inputSyncBurst = 0;
        bool hasLastAbsMouse = false;
        float lastAbsMouseX = 0.5f;
        float lastAbsMouseY = 0.5f;
        bool mouseMotionAbsolute = true;
        uint16_t mouseMotionEpoch = 1;
        uint16_t mousePositionSeq = 0;

        bool SetMouseMotionMode(bool absolute)
        {
            if (mouseMotionAbsolute == absolute) return false;
            mouseMotionAbsolute = absolute;
            hasLastAbsMouse = false;
            if (++mouseMotionEpoch == 0) ++mouseMotionEpoch;
            return true;
        }

        std::atomic<uint32_t> receivedFrames{0};
        std::atomic<uint32_t> droppedFrames{0};
        std::atomic<uint64_t> bytesRecvWindow{0};
        std::atomic<uint32_t> micSeqCounter{1};

        ReassemblyDiag reasmDiag;
        std::atomic<uint64_t> videoChunksRecv{0};
        std::atomic<uint64_t> videoKeyChunksRecv{0};
        std::atomic<uint32_t> lastVideoChunkFrameId{0};
        std::atomic<uint32_t> presentedFrameId{0};
        uint32_t latestDisplayFirstFrameId = 0; // receive thread only
        std::atomic<uint16_t> lastVideoChunkTotal{0};
        std::atomic<uint32_t> lastKeyChunkFrameId{0};
        std::atomic<uint16_t> lastKeyChunkTotal{0};
        std::atomic<uint32_t> reasmStalePurgedP{0};
        std::atomic<uint32_t> reasmStalePurgedKey{0};
        std::atomic<uint32_t> pendingSizeNow{0};
        std::atomic<uint32_t> gateQueueDropped{0};
        std::atomic<uint32_t> gateSelectDropped{0};
        std::atomic<uint32_t> idrReqSent{0};
        std::atomic<uint32_t> keyNackSent{0};
        std::atomic<uint64_t> activeKeyNackUntilMs{0};
        std::atomic<uint32_t> decodeOkCount{0};
        std::atomic<uint32_t> decodeFailCount{0};
        std::atomic<uint64_t> lastRecvAnyPktMs{0};
        recovery::SessionHealth health;
        std::atomic<bool> interrupted{false};
        std::atomic<bool> recoverDecoder{false};
        std::atomic<uint64_t> lastRecvVideoChunkMs{0};
        std::atomic<uint64_t> lastAssembledFrameMs{0};
        std::atomic<uint64_t> lastRenderOkMs{0};
        std::atomic<uint64_t> pongRecvCount{0};
        std::atomic<uint64_t> statusJsonRecvCount{0};

        std::atomic<int32_t> nativeWidth{0};
        std::atomic<int32_t> nativeHeight{0};
        std::atomic<int32_t> activeDisplayIndex{0};
        std::atomic<int32_t> mouseMode{0};
        std::atomic<int32_t> virtualMouseEngaged{0};
        std::atomic<int32_t> enableHdr{0};
        std::atomic<int32_t> enableYuv444{0};

        SDL_Gamepad* gamepads[4]{};
        SDL_JoystickID gamepadIds[4]{};
        bool gamepadsActive = false;

        std::mutex callbackMutex;
        std::condition_variable callbackCv;
        bool hasPendingStatusJson = false;
        std::string pendingStatusJson;
        std::string pendingDisplaySettingsJson;
        bool hasPendingCursorShape = false;
        int32_t pendingCursorShape = 32512;
        OsmiumClientCursorShapeCallback cursorShapeCallback = nullptr;
        // Status JSON can still describe the previous mode while a switch is in flight.
        std::atomic<int32_t> requestedMouseMode{0};
        std::atomic<bool> acceptsCursorImages{false};
        std::optional<cursor::Image> pendingCursorImage;
        OsmiumClientCursorImageCallback cursorImageCallback = nullptr;
        std::deque<std::vector<uint8_t>> pendingAuxData;

        std::thread recvThread;
        std::thread audioRecvThread;
        std::thread renderThread;
        std::thread callbackThread;
    };

    void SendCursorImageState(EmbeddedClientContext* ctx, uint64_t revision)
    {
        const int32_t mode = ctx->requestedMouseMode.load();
        if (!ctx->transport || !ctx->acceptsCursorImages.load() || !cursor::UsesLocalCursor(mode)) return;
        proto::ClientCursorImageStatePayload state{};
        state.hdr.flags = cursor::ModeFlag(mode);
        state.receivedRevision = revision;
        ctx->transport->SendEncrypted(proto::AppPacketType::ClientCursorImageState, &state, sizeof(state));
    }

    // Hosts refresh status every two seconds. Expire both unconfirmed and lost routes.
    constexpr uint64_t kMicStatusTimeoutMs = 10000;

    void StopClientMicLocked(EmbeddedClientContext* ctx)
    {
        ctx->micDeadlineMs.store(0);
        ctx->micRequestSeq = 0;
        ctx->micDeviceId.clear();
        ctx->activeMicSeq.store(0);
        ctx->micCapture.Stop();
    }

    void UpdateClientMic(EmbeddedClientContext* ctx, const proto::AppPacketHeader* status = nullptr)
    {
        std::lock_guard<std::mutex> lock(ctx->micMutex);
        if (!ctx->micRequestSeq) return;

        const auto now = NowMillis();
        if (ctx->stopFlag.load() || ctx->remoteEnded.load() || now >= ctx->micDeadlineMs.load() ||
            (ctx->activeMicSeq.load() && ctx->micCapture.IsStopped()))
        {
            StopClientMicLocked(ctx);
            return;
        }
        if (!status || !(status->flags & proto::kAppFlagHasActionSeq) || status->reserved != ctx->micRequestSeq)
            return;
        if (!(status->flags & proto::kHostStatusFlagMicActive))
        {
            StopClientMicLocked(ctx);
            return;
        }

        ctx->micDeadlineMs.store(now + kMicStatusTimeoutMs);
        if (ctx->activeMicSeq.load()) return;
        ctx->activeMicSeq.store(ctx->micRequestSeq);
        const bool started = ctx->micCapture.Start(ctx->micDeviceId,
            [ctx, seq = ctx->micRequestSeq](const uint8_t* opusData, int bytes, int sampleCount)
        {
            if (bytes <= 0 || bytes > 1350 || ctx->stopFlag.load() || ctx->remoteEnded.load() ||
                ctx->activeMicSeq.load() != seq || NowMillis() >= ctx->micDeadlineMs.load()) return;
            OsmiumTransport* audioTx = ctx->audioTransport.load(std::memory_order_acquire);
            if (!audioTx || !audioTx->IsConnected())
            {
                audioTx = ctx->transport;
            }
            if (!audioTx || !audioTx->IsConnected()) return;
            std::vector<uint8_t> mpkt(sizeof(proto::AudioFrameHeader) + static_cast<size_t>(bytes));
            auto* hdr = reinterpret_cast<proto::AudioFrameHeader*>(mpkt.data());
            memset(hdr, 0, sizeof(*hdr));
            hdr->sequence = ctx->micSeqCounter.fetch_add(1, std::memory_order_relaxed);
            hdr->captureTimeUs = NowMicros();
            hdr->sampleRate = 48000;
            hdr->channels = 2;
            hdr->sampleCount = static_cast<uint16_t>(sampleCount);
            hdr->payloadBytes = static_cast<uint16_t>(bytes);
            memcpy(mpkt.data() + sizeof(proto::AudioFrameHeader), opusData, static_cast<size_t>(bytes));
            audioTx->SendEncrypted(proto::AppPacketType::ClientMicAudioFrame, mpkt.data(), mpkt.size());
        });
        if (!started) StopClientMicLocked(ctx);
    }

    bool ParseStatusHintFields(EmbeddedClientContext* c, const std::string& json)
    {
        auto extractInt = [&]<typename T>(const char* key, T& outVal)
        {
            std::string pat = std::string("\"") + key + "\":";
            size_t p = json.find(pat);
            if (p == std::string::npos) return;
            p += pat.size();
            outVal = static_cast<T>(std::strtoll(json.c_str() + p, nullptr, 10));
        };
        auto extractBool = [&](const char* key, int32_t& outVal)
        {
            std::string pat = std::string("\"") + key + "\":";
            size_t p = json.find(pat);
            if (p == std::string::npos) return;
            p += pat.size();
            outVal = (json.compare(p, 4, "true") == 0) ? 1 : 0;
        };

        // Reject stale screen status before it can replace the pending UI callback or native stats.
        uint32_t first = 0;
        extractInt("displayFirstFrameId", first);
        const uint32_t last = c->latestDisplayFirstFrameId;
        if (last && (first == 0 || static_cast<int32_t>(first - last) < 0)) return false;
        c->latestDisplayFirstFrameId = first;

        int32_t nw = 0, nh = 0, ad = 0, mm = 0, vm = 0, hdr = 0, y444 = 0;
        extractInt("nativeWidth", nw);
        extractInt("nativeHeight", nh);
        extractInt("activeDisplayIndex", ad);
        extractInt("mouseMode", mm);
        extractBool("virtualMouseEngaged", vm);
        extractBool("hdr", hdr);
        extractBool("yuv444", y444);

        if (nw > 0) c->nativeWidth.store(nw);
        if (nh > 0) c->nativeHeight.store(nh);
        c->activeDisplayIndex.store(ad);
        c->mouseMode.store(mm);
        c->virtualMouseEngaged.store(vm);
        c->enableHdr.store(hdr);
        c->enableYuv444.store(y444);
        return true;
    }

    void SendReliableIdrRequest(OsmiumTransport* transport, const AssembledVideoFrame* rejectedFrame = nullptr)
    {
        if (!transport) return;
        proto::VideoDecoderFailurePayload idrReq{};
        size_t requestSize = sizeof(idrReq.hdr);
        if (rejectedFrame)
        {
            idrReq.hdr.flags = (rejectedFrame->colorFlags & proto::kVideoFlagHdr) != 0
                ? proto::kVideoIdrFlagHdrPlaybackFailure : proto::kVideoIdrFlagDecoderFailure;
            idrReq.frameId = rejectedFrame->frameId;
            idrReq.width = static_cast<uint16_t>(rejectedFrame->width);
            idrReq.height = static_cast<uint16_t>(rejectedFrame->height);
            requestSize = sizeof(idrReq);
        }
        transport->SendEncrypted(proto::AppPacketType::VideoIdrRequest, &idrReq, requestSize);
        if (!transport->IsKcpActive() &&
            transport->GetTransportRoute() != static_cast<int32_t>(TransportRoute::CloudRelay))
        {
            transport->SendEncrypted(proto::AppPacketType::VideoIdrRequest, &idrReq, requestSize);
        }
    }

    bool ReportVideoDecodeFailure(OsmiumTransport* transport, const AssembledVideoFrame& frame,
                                  uint64_t nowMs, uint64_t& lastReportMs)
    {
        if (lastReportMs != 0 && nowMs - lastReportMs < 250) return false;
        lastReportMs = nowMs;
        SendReliableIdrRequest(transport, &frame);
        return true;
    }

    bool SendKeyframeNacksIfNeeded(
        OsmiumTransport* transport,
        std::map<uint32_t, PendingFrameChunks>& pending,
        uint32_t maxSeenFrameId,
        uint64_t nowMs,
        uint64_t rttMs,
        std::atomic<uint32_t>* nackSentCounter = nullptr,
        std::atomic<uint64_t>* activeKeyNackUntilMs = nullptr)
    {
        if (!transport ||
            transport->GetTransportRoute() == static_cast<int32_t>(TransportRoute::CloudRelay))
        {
            return false;
        }
        const bool lan = transport->GetTransportRoute() == static_cast<int32_t>(TransportRoute::LanIPv4);
        bool sentAny = false;

        for (auto it = pending.rbegin(); it != pending.rend(); ++it)
        {
            auto& pf = it->second;
            if (!pf.isKeyFrame || pf.totalChunks < 2 || pf.receivedCount >= pf.totalChunks) continue;


            if (pf.nackAttempts >= 5) break;
            const uint64_t idleMs = (nowMs >= pf.lastChunkMs) ? (nowMs - pf.lastChunkMs) : 0ULL;
            const bool newerFrameArrived = (maxSeenFrameId > it->first);
            const auto [reorderTriggerMs, stallTriggerMs, nackRetryMs] = video::NackTiming(lan, it->first, rttMs);
            const bool ready = (newerFrameArrived && idleMs >= reorderTriggerMs) || (idleMs >= stallTriggerMs);
            if (!ready) break;
            if (pf.lastNackMs != 0 && nowMs >= pf.lastNackMs && (nowMs - pf.lastNackMs) < nackRetryMs) break;

            proto::VideoKeyChunkNackPayload nack{};
            nack.frameId = it->first;
            nack.totalChunks = pf.totalChunks;
            uint16_t count = 0;
            for (uint16_t ci = 0; ci < pf.totalChunks && count < proto::kMaxNackChunksPerPacket; ++ci)
            {
                if (ci < pf.receivedMask.size() && pf.receivedMask[ci] == 0)
                {
                    nack.missingIndices[count++] = ci;
                }
            }
            if (count > 0)
            {
                nack.missingCount = count;
                const size_t pktSize =
                    proto::kVideoKeyChunkNackHeaderSize + static_cast<size_t>(count) * sizeof(uint16_t);
                transport->SendEncrypted(proto::AppPacketType::VideoKeyChunkNack, &nack, pktSize);
                pf.lastNackMs = nowMs;
                pf.nackAttempts++;
                if (nackSentCounter) nackSentCounter->fetch_add(1, std::memory_order_relaxed);


                if (activeKeyNackUntilMs && pf.nackAttempts == 1)
                {
                    activeKeyNackUntilMs->store(
                        nowMs + std::clamp<uint64_t>(rttMs + 220ULL, 260ULL, 650ULL),
                        std::memory_order_relaxed);
                }
                sentAny = true;
            }
            break;
        }
        return sentAny;
    }

    void EmbeddedClientCallbackLoop(EmbeddedClientContext* ctx)
    {
        while (!ctx->stopFlag.load(std::memory_order_acquire))
        {
            std::string statusJson;
            bool hasStatus = false;
            int32_t cursorShape = 32512;
            bool hasCursorShape = false;
            OsmiumClientCursorShapeCallback cursorCb = nullptr;
            std::optional<cursor::Image> cursorImage;
            OsmiumClientCursorImageCallback cursorImageCb = nullptr;
            std::vector<uint8_t> auxPkt;
            bool hasAux = false;

            {
                std::unique_lock<std::mutex> lock(ctx->callbackMutex);
                ctx->callbackCv.wait(lock, [ctx]
                {
                    return ctx->stopFlag.load(std::memory_order_acquire) ||
                        ctx->hasPendingStatusJson ||
                        !ctx->pendingDisplaySettingsJson.empty() ||
                        ctx->hasPendingCursorShape ||
                        ctx->pendingCursorImage.has_value() ||
                        !ctx->pendingAuxData.empty();
                });
                if (ctx->stopFlag.load(std::memory_order_acquire)) break;

                if (ctx->pendingCursorImage)
                {
                    cursorImage.swap(ctx->pendingCursorImage);
                    cursorImageCb = ctx->cursorImageCallback;
                }
                else if (ctx->hasPendingCursorShape)
                {
                    cursorShape = ctx->pendingCursorShape;
                    cursorCb = ctx->cursorShapeCallback;
                    ctx->hasPendingCursorShape = false;
                    hasCursorShape = true;
                }
                else if (ctx->hasPendingStatusJson)
                {
                    statusJson = std::move(ctx->pendingStatusJson);
                    ctx->pendingStatusJson.clear();
                    ctx->hasPendingStatusJson = false;
                    hasStatus = true;
                }
                else if (!ctx->pendingDisplaySettingsJson.empty())
                {
                    statusJson.swap(ctx->pendingDisplaySettingsJson);
                    hasStatus = true;
                }
                else if (!ctx->pendingAuxData.empty())
                {
                    auxPkt = std::move(ctx->pendingAuxData.front());
                    ctx->pendingAuxData.pop_front();
                    hasAux = true;
                }
            }

            if (hasCursorShape && cursorCb)
            {
                cursorCb(cursorShape);
            }
            if (cursorImage && cursorImageCb)
            {
                cursorImageCb(cursorImage->shapeId, cursorImage->width, cursorImage->height,
                              cursorImage->hotX, cursorImage->hotY, cursorImage->hasColor ? 1 : 0,
                              cursorImage->pixels.data(), static_cast<int32_t>(cursorImage->pixels.size()));
            }
            if (hasStatus && ctx->callbacks.onStatusJson)
            {
                ctx->callbacks.onStatusJson(statusJson.c_str());
            }
            if (hasAux && ctx->callbacks.onAuxData && !auxPkt.empty())
            {
                ctx->callbacks.onAuxData(auxPkt.data(), static_cast<int32_t>(auxPkt.size()));
            }
        }
    }

    bool FlushPendingUdpActions(EmbeddedClientContext* ctx);
    void MaybeSendInputStateSync(EmbeddedClientContext* ctx, uint64_t nowMs);

    void EmbeddedClientRecvLoop(EmbeddedClientContext* ctx)
    {
        SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_HIGHEST);
        std::map<uint32_t, PendingFrameChunks> pending;
        cursor::ImageReceiver cursorImages;
        CompletedFrameRing completedFrames;
        uint32_t lastCompletedKeyFrameId = 0;
        uint32_t maxSeenFrameId = 0;
        uint64_t lastStalePurgeMs = NowMillis();
        uint64_t lastKeyNackCheckMs = lastStalePurgeMs;
        uint64_t lastStaleKeyLogMs = 0;
        relaypath::VideoPingSampler videoPing;
        uint64_t lastMuxAudioPingMs = 0;
        auto lastTransportRoute = ctx->transport->GetTransportRoute();
        uint32_t lastPathMigration = ctx->transport->GetPathMigrationCount();
        uint64_t blackholeWindowStartMs = 0;
        uint32_t blackholeStreak = 0;
        uint64_t lastBlackholeHintMs = 0;
        uint64_t lastMultiChunkAssembledMs = 0;
        uint8_t lastPongVideoProg = 0;
        bool hasPongVideoProg = false;
        uint64_t videoStarveSinceMs = 0;
        std::vector<uint8_t> plain;

        while (!ctx->stopFlag.load())
        {
            const auto route = ctx->transport->GetTransportRoute();
            const uint32_t pathMig = ctx->transport->GetPathMigrationCount();
            if (route != lastTransportRoute || pathMig != lastPathMigration)
            {
                const bool routeChanged = (route != lastTransportRoute);
                lastTransportRoute = route;
                lastPathMigration = pathMig;
                blackholeWindowStartMs = 0;
                blackholeStreak = 0;
                lastBlackholeHintMs = 0;
                lastMultiChunkAssembledMs = 0;
                hasPongVideoProg = false;
                videoStarveSinceMs = 0;
                if (routeChanged && route == static_cast<int32_t>(TransportRoute::CloudRelay))
                    SendReliableIdrRequest(ctx->transport);
            }
            uint64_t preNowMs = NowMillis();
            if (videoPing.Due(preNowMs))
            {
                if (ctx->micDeadlineMs.load()) UpdateClientMic(ctx);
                videoPing.Send(*ctx->transport, preNowMs, NowMicros(), ctx->receivedFrames.load(std::memory_order_relaxed));
                SendCursorImageState(ctx, cursorImages.GetReceivedRevision());
            }

            if (!ctx->audioTransport.load(std::memory_order_acquire) &&
                preNowMs - lastMuxAudioPingMs >= 300ULL)
            {
                lastMuxAudioPingMs = preNowMs;
                uint16_t lossPermille = 0, jitterMs = 0, bufferMs = 0;
                ctx->audioPlayer.GetAudioTelemetry(lossPermille, jitterMs, bufferMs);
                proto::AudioPingPongPayload report{};
                report.hdr.flags = proto::kAudioPingFlagHasTelemetry;
                report.hdr.reserved = jitterMs;
                report.clientTimeUs = NowMicros();
                report.audioLossPermille = lossPermille;
                report.playoutBufferMs = bufferMs;
                ctx->transport->SendEncrypted(proto::AppPacketType::AudioPing, &report, sizeof(report));
            }

            int r = ctx->transport->ReceiveEncrypted(plain, 8);
            if (r < 0)
            {
                ctx->transportLost.store(true);
                ctx->remoteEnded.store(true);
                ctx->queueCv.notify_all();
                break;
            }
            uint64_t nowMs = NowMillis();

            FlushPendingUdpActions(ctx);
            MaybeSendInputStateSync(ctx, nowMs);
            if (!pending.empty() && (nowMs - lastKeyNackCheckMs) >= 15ULL)
            {
                lastKeyNackCheckMs = nowMs;
                SendKeyframeNacksIfNeeded(
                    ctx->transport,
                    pending,
                    maxSeenFrameId,
                    nowMs,
                    ctx->transport->GetLastRttMs(),
                    &ctx->keyNackSent,
                    &ctx->activeKeyNackUntilMs);
            }
            if (!pending.empty() && (nowMs - lastStalePurgeMs) >= 40)
            {
                lastStalePurgeMs = nowMs;
                const uint64_t rtt = ctx->transport->GetLastRttMs();
                const bool isRelay =
                    (ctx->transport->GetTransportRoute() == static_cast<int32_t>(TransportRoute::CloudRelay));
                const uint64_t pStaleTimeoutMs = std::clamp<uint64_t>(rtt * 3ULL + 100ULL, 150ULL, 650ULL);
                bool purged = false;
                for (auto it = pending.begin(); it != pending.end();)
                {
                    const auto& frame = it->second;
                    const uint64_t deadlineMs = frame.isKeyFrame && !isRelay
                        ? video::KeyframeRepairDeadlineMs(frame.createdMs, frame.lastChunkMs, frame.lastNackMs, rtt)
                        : frame.createdMs + pStaleTimeoutMs;
                    if (nowMs > deadlineMs)
                    {
                        const bool tailOnlyBlackhole = !isRelay && frame.totalChunks >= 4 &&
                            frame.receivedCount == 1 && frame.receivedMask.size() == frame.totalChunks &&
                            frame.receivedMask[frame.totalChunks - 1] != 0;
                        // A true MTU blackhole blocks all full-size chunks continuously; if multi-chunk
                        // frames assembled recently, this is transient congestion loss rather than MTU.
                        const bool noRecentMultiChunkSuccess =
                            (lastMultiChunkAssembledMs == 0) ||
                            (nowMs > lastMultiChunkAssembledMs && nowMs - lastMultiChunkAssembledMs >= 1500ULL);
                        if (tailOnlyBlackhole && noRecentMultiChunkSuccess && rtt > 0)
                        {
                            if (blackholeWindowStartMs == 0 || nowMs - blackholeWindowStartMs > 4000ULL)
                            {
                                blackholeWindowStartMs = nowMs;
                                blackholeStreak = 1;
                            }
                            else
                            {
                                ++blackholeStreak;
                            }
                            if (blackholeStreak >= 2 &&
                                (lastBlackholeHintMs == 0 || nowMs - lastBlackholeHintMs >= 2500ULL))
                            {
                                lastBlackholeHintMs = nowMs;
                                blackholeStreak = 0;
                                proto::MtuProbeAckPayload hint{};
                                hint.hdr.flags = proto::kMtuFlagBlackholeHint;
                                ctx->transport->SendEncrypted(proto::AppPacketType::MtuProbeAck, &hint, sizeof(hint));
                                OSM_LOG_WARN("Client detected 1/N tail-chunk MTU blackhole (frameId=%u, 1/%u); signaled host",
                                             it->first, frame.totalChunks);
                            }
                        }
                        if (it->second.isKeyFrame)
                        {
                            const uint32_t spK = ctx->reasmStalePurgedKey.fetch_add(1, std::memory_order_relaxed) + 1;
                            if (spK <= 5 || (nowMs - lastStaleKeyLogMs) >= 2000ULL)
                            {
                                lastStaleKeyLogMs = nowMs;
                                OSM_LOG_WARN(
                                    "Client reasm stale-purged IN-FLIGHT KEYFRAME frameId=%u (%u/%u chunks, nacks=%u, age=%llums, timeout=%llums, rtt=%llums, pending=%zu, spK=%u)",
                                    it->first, it->second.receivedCount, it->second.totalChunks,
                                    static_cast<unsigned>(it->second.nackAttempts),
                                    nowMs - frame.createdMs, deadlineMs - frame.createdMs, rtt, pending.size(), spK);
                            }
                        }
                        else
                        {
                            ctx->reasmStalePurgedP.fetch_add(1, std::memory_order_relaxed);
                        }
                        it = pending.erase(it);
                        purged = true;
                    }
                    else
                    {
                        ++it;
                    }
                }
                ctx->pendingSizeNow.store(static_cast<uint32_t>(pending.size()), std::memory_order_relaxed);
                if (purged)
                {
                    ctx->droppedFrames.fetch_add(1);
                }
            }
            if (r == 0 || plain.size() < sizeof(proto::AppPacketHeader)) continue;


            bool ended = false;
            for (int burst = 0; burst < 32 && !ctx->stopFlag.load(); ++burst)
            {
                if (burst > 0)
                {
                    r = ctx->transport->ReceiveEncrypted(plain, 0);
                    if (r < 0)
                    {
                        ctx->transportLost.store(true);
                        ctx->remoteEnded.store(true);
                        ctx->queueCv.notify_all();
                        ended = true;
                        break;
                    }
                    if (r == 0 || plain.size() < sizeof(proto::AppPacketHeader)) break;
                }

                ctx->lastRecvAnyPktMs.store(nowMs, std::memory_order_relaxed);
                ctx->bytesRecvWindow.fetch_add(plain.size());
                auto type = static_cast<proto::AppPacketType>(plain[0]);

                const bool isVideoData =
                    (type == proto::AppPacketType::VideoChunk && plain.size() > sizeof(proto::VideoChunkHeader));
                const bool isVideoParity =
                    (type == proto::AppPacketType::VideoFecChunk && plain.size() > sizeof(proto::VideoFecHeader));
                if (isVideoData || isVideoParity)
                {
                    AssembledVideoFrame frame;
                    bool assembled = false;
                    uint16_t chunkTotalForFrame = 0;
                    ctx->lastRecvVideoChunkMs.store(nowMs, std::memory_order_relaxed);
                    if (isVideoData)
                    {
                        const auto* hdr = reinterpret_cast<const proto::VideoChunkHeader*>(plain.data());
                        chunkTotalForFrame = hdr->totalChunks;
                        if (hdr->frameId > maxSeenFrameId) maxSeenFrameId = hdr->frameId;
                        ctx->videoChunksRecv.fetch_add(1, std::memory_order_relaxed);
                        ctx->lastVideoChunkFrameId.store(hdr->frameId, std::memory_order_relaxed);
                        ctx->lastVideoChunkTotal.store(hdr->totalChunks, std::memory_order_relaxed);
                        if (hdr->isKeyFrame != 0)
                        {
                            ctx->videoKeyChunksRecv.fetch_add(1, std::memory_order_relaxed);
                            ctx->lastKeyChunkFrameId.store(hdr->frameId, std::memory_order_relaxed);
                            ctx->lastKeyChunkTotal.store(hdr->totalChunks, std::memory_order_relaxed);
                        }
                        assembled = TryAssembleVideoChunk(
                            pending,
                            lastCompletedKeyFrameId,
                            hdr,
                            plain.data() + sizeof(proto::VideoChunkHeader),
                            plain.size() - sizeof(proto::VideoChunkHeader),
                            nowMs,
                            frame,
                            &ctx->reasmDiag,
                            &completedFrames);
                    }
                    else
                    {
                        const auto* fh = reinterpret_cast<const proto::VideoFecHeader*>(plain.data());
                        chunkTotalForFrame = fh->totalChunks;
                        if (fh->frameId > maxSeenFrameId) maxSeenFrameId = fh->frameId;
                        assembled = TryAssembleVideoFecChunk(
                            pending,
                            lastCompletedKeyFrameId,
                            fh,
                            plain.data() + sizeof(proto::VideoFecHeader),
                            plain.size() - sizeof(proto::VideoFecHeader),
                            nowMs,
                            frame,
                            &ctx->reasmDiag,
                            &completedFrames);
                    }
                    if (assembled)
                    {
                        if (chunkTotalForFrame >= 4)
                        {
                            lastMultiChunkAssembledMs = nowMs;
                            blackholeStreak = 0;
                        }
                        frame.assembledUs = NowMicros();
                        ctx->lastAssembledFrameMs.store(nowMs, std::memory_order_relaxed);
                        ctx->receivedFrames.fetch_add(1);
                        uint32_t queueDropped;
                        {
                            std::lock_guard<std::mutex> ql(ctx->queueMutex);
                            queueDropped = ctx->decodeGate.Enqueue(ctx->frameQueue, std::move(frame));
                        }
                        if (queueDropped)
                        {
                            ctx->gateQueueDropped.fetch_add(queueDropped, std::memory_order_relaxed);
                            ctx->droppedFrames.fetch_add(queueDropped);
                        }
                        ctx->queueCv.notify_one();
                    }
                    ctx->pendingSizeNow.store(static_cast<uint32_t>(pending.size()), std::memory_order_relaxed);
                }
                else if (type == proto::AppPacketType::HostStatusJson && plain.size() > sizeof(proto::AppPacketHeader))
                {
                    ctx->statusJsonRecvCount.fetch_add(1, std::memory_order_relaxed);
                    std::string json(
                        reinterpret_cast<const char*>(plain.data() + sizeof(proto::AppPacketHeader)),
                        plain.size() - sizeof(proto::AppPacketHeader));
                    if (!ParseStatusHintFields(ctx, json)) continue;
                    UpdateClientMic(ctx, reinterpret_cast<const proto::AppPacketHeader*>(plain.data()));
                    if (ctx->callbacks.onStatusJson)
                    {
                        {
                            std::lock_guard<std::mutex> lock(ctx->callbackMutex);
                            ctx->pendingStatusJson = std::move(json);
                            ctx->hasPendingStatusJson = true;
                        }
                        ctx->callbackCv.notify_one();
                    }
                }
                else if (type == proto::AppPacketType::HostDisplaySettings &&
                         plain.size() > sizeof(proto::AppPacketHeader) &&
                         plain.size() <= proto::kMaxVideoChunkPayload && ctx->callbacks.onStatusJson)
                {
                    {
                        std::lock_guard<std::mutex> lock(ctx->callbackMutex);
                        ctx->pendingDisplaySettingsJson.assign(
                            reinterpret_cast<const char*>(plain.data() + sizeof(proto::AppPacketHeader)),
                            plain.size() - sizeof(proto::AppPacketHeader));
                    }
                    ctx->callbackCv.notify_one();
                }
                else if (type == proto::AppPacketType::HostCursorImage &&
                         ctx->acceptsCursorImages.load())
                {
                    if (auto image = cursorImages.Receive(plain, ctx->requestedMouseMode.load()))
                    {
                        {
                            std::lock_guard<std::mutex> lock(ctx->callbackMutex);
                            ctx->hasPendingCursorShape = false;
                            ctx->pendingCursorImage = std::move(image);
                        }
                        ctx->callbackCv.notify_one();
                        SendCursorImageState(ctx, cursorImages.GetReceivedRevision());
                    }
                }
                else if (type == proto::AppPacketType::HostCursorShape &&
                    plain.size() >= sizeof(proto::HostCursorShapePayload) &&
                    (!ctx->acceptsCursorImages.load() || !cursorImages.HasImageFor(ctx->requestedMouseMode.load())))
                {
                    const auto* cp = reinterpret_cast<const proto::HostCursorShapePayload*>(plain.data());
                    bool shouldNotify = false;
                    {
                        std::lock_guard<std::mutex> lock(ctx->callbackMutex);
                        ctx->pendingCursorImage.reset();
                        ctx->pendingCursorShape = static_cast<int32_t>(cp->shapeId);
                        if (ctx->cursorShapeCallback)
                        {
                            ctx->hasPendingCursorShape = true;
                            shouldNotify = true;
                        }
                    }
                    if (shouldNotify)
                    {
                        ctx->callbackCv.notify_one();
                    }
                }
                else if (type == proto::AppPacketType::MtuProbe && plain.size() >= sizeof(proto::MtuProbeHeader))
                {
                    const auto* probe = reinterpret_cast<const proto::MtuProbeHeader*>(plain.data());
                    const size_t expectedBytes = video::PathMtuProber::ProbeAppPacketBytes(probe->payloadSize);
                    if (plain.size() >= expectedBytes)
                    {
                        proto::MtuProbeAckPayload ack{};
                        ack.probeId = probe->probeId;
                        ack.payloadSize = probe->payloadSize;
                        ctx->transport->SendEncrypted(proto::AppPacketType::MtuProbeAck, &ack, sizeof(ack));
                    }
                }
                else if (type == proto::AppPacketType::Pong && plain.size() >= sizeof(proto::PingPongPayload))
                {
                    ctx->pongRecvCount.fetch_add(1, std::memory_order_relaxed);
                    const auto* pong = reinterpret_cast<const proto::PingPongPayload*>(plain.data());
                    const uint64_t nowUs = NowMicros();
                    if (ctx->transport->RecordPongRtt(pong->timestampUs, nowUs, pong->hdr.flags, pong->hdr.reserved))
                    {
                        const uint64_t pongNowMs = NowMillis();
                        ctx->health.Pong(pongNowMs, pong->hdr.flags, pong->hdr.reserved);
                        // FEC-safe blackhole detector: small Pong packets return normally while host
                        // video frame progress advances, yet zero COMPLETE frames assemble on client
                        // (covers both 100% packet drop and partial-fragment / parity-only survival).
                        const bool isRelayNow =
                            (ctx->transport->GetTransportRoute() == static_cast<int32_t>(TransportRoute::CloudRelay));
                        if (!isRelayNow && pong->hdr.flags == recovery::progressFlag)
                        {
                            const uint8_t curVideoProg = static_cast<uint8_t>(pong->hdr.reserved & 0xFFU);
                            const uint64_t lastFrameMs = ctx->lastAssembledFrameMs.load(std::memory_order_relaxed);
                            const bool frameStarved = (lastFrameMs == 0) ||
                                (pongNowMs > lastFrameMs && pongNowMs - lastFrameMs >= 1800ULL);
                            if (hasPongVideoProg && curVideoProg != lastPongVideoProg && frameStarved)
                            {
                                if (videoStarveSinceMs == 0) videoStarveSinceMs = pongNowMs;
                                else if (pongNowMs - videoStarveSinceMs >= 1200ULL &&
                                         (lastBlackholeHintMs == 0 || pongNowMs - lastBlackholeHintMs >= 2500ULL))
                                {
                                    lastBlackholeHintMs = pongNowMs;
                                    videoStarveSinceMs = pongNowMs;
                                    proto::MtuProbeAckPayload hint{};
                                    hint.hdr.flags = proto::kMtuFlagBlackholeHint;
                                    ctx->transport->SendEncrypted(proto::AppPacketType::MtuProbeAck, &hint, sizeof(hint));
                                    OSM_LOG_WARN("Client detected zero-assembled-frame MTU blackhole while Pong progress advanced; signaled host");
                                }
                            }
                            else if (!frameStarved)
                            {
                                videoStarveSinceMs = 0;
                            }
                            lastPongVideoProg = curVideoProg;
                            hasPongVideoProg = true;
                        }
                        const uint64_t rttUs = nowUs - pong->timestampUs;
                        if (pong->hostTimeUs > 0)
                        {
                            const int64_t midClientUs = static_cast<int64_t>(pong->timestampUs + (rttUs / 2ULL));
                            ctx->audioPlayer.RecordClockOffset(
                                midClientUs - static_cast<int64_t>(pong->hostTimeUs),
                                static_cast<uint32_t>(std::min<uint64_t>(rttUs, UINT32_MAX)));
                        }
                    }
                }
                else if (type == proto::AppPacketType::AudioPong &&
                         plain.size() >= sizeof(proto::AudioPingPongPayload))
                {
                    const auto* pong = reinterpret_cast<const proto::AudioPingPongPayload*>(plain.data());
                    const uint64_t nowUs = NowMicros();
                    if (nowUs >= pong->clientTimeUs && pong->hostTimeUs > 0)
                    {
                        const uint64_t rttUs = nowUs - pong->clientTimeUs;
                        const auto offset = static_cast<int64_t>(pong->clientTimeUs + rttUs / 2) -
                            static_cast<int64_t>(pong->hostTimeUs);
                        ctx->audioPlayer.RecordClockOffset(offset, static_cast<uint32_t>(std::min<uint64_t>(rttUs, UINT32_MAX)));
                    }
                }
                else if (type == proto::AppPacketType::AudioFrame && plain.size() >= sizeof(proto::AudioFrameHeader))
                {
                    ctx->health.Audio(NowMillis());
                    const auto* hdr = reinterpret_cast<const proto::AudioFrameHeader*>(plain.data());
                    const size_t primaryEnd = sizeof(proto::AudioFrameHeader) + hdr->payloadBytes;
                    if (plain.size() >= primaryEnd)
                    {
                        const uint8_t* redPtr = nullptr;
                        int redLen = 0;
                        if ((hdr->hdr.flags & proto::kAudioFlagHasPrevRedundant) != 0 &&
                            hdr->redundantBytes > 0 &&
                            plain.size() >= primaryEnd + hdr->redundantBytes)
                        {
                            redPtr = plain.data() + primaryEnd;
                            redLen = hdr->redundantBytes;
                        }
                        const auto earlierBytes = redLen > 0
                            ? proto::EarlierAudioRepairBytes(*hdr, plain.size()) : uint16_t{0};
                        ctx->audioPlayer.PushOpusFrame(
                            plain.data() + sizeof(proto::AudioFrameHeader),
                            hdr->payloadBytes,
                            hdr->sampleRate,
                            hdr->channels,
                            hdr->sampleCount,
                            hdr->sequence,
                            hdr->captureTimeUs,
                            hdr->hdr.flags,
                            redPtr,
                            redLen,
                            earlierBytes ? plain.data() + primaryEnd + redLen : nullptr,
                            earlierBytes);
                    }
                }
                else if (type == proto::AppPacketType::AuxData && plain.size() > sizeof(proto::AppPacketHeader))
                {
                    if (ctx->callbacks.onAuxData)
                    {
                        {
                            std::lock_guard<std::mutex> lock(ctx->callbackMutex);
                            // Allow the eight file streams' receive windows plus control messages.
                            if (ctx->pendingAuxData.size() >= 12 * 1024)
                            {
                                ctx->pendingAuxData.pop_front();
                            }
                            ctx->pendingAuxData.emplace_back(
                                plain.data() + sizeof(proto::AppPacketHeader),
                                plain.data() + plain.size());
                        }
                        ctx->callbackCv.notify_one();
                    }
                }
                else if (type == proto::AppPacketType::Disconnect)
                {
                    if (plain.size() > sizeof(proto::AppPacketHeader))
                    {
                        const size_t n = std::min<size_t>(plain.size() - sizeof(proto::AppPacketHeader), 256);
                        std::string payload(
                            reinterpret_cast<const char*>(plain.data() + sizeof(proto::AppPacketHeader)), n);
                        while (!payload.empty() && payload.back() == '\0') payload.pop_back();
                        if (!payload.empty())
                        {
                            std::lock_guard<std::mutex> lock(ctx->endReasonMutex);
                            ctx->remoteEndReason = std::move(payload);
                        }
                    }
                    ctx->remoteEnded.store(true);
                    ctx->queueCv.notify_all();
                    ended = true;
                    break;
                }
            }
            if (ended) break;
        }
        UpdateClientMic(ctx);
    }

    void EmbeddedClientAudioRecvLoop(EmbeddedClientContext* ctx, OsmiumTransport* audioTransport)
    {
        if (!ctx || !audioTransport) return;
        SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_NORMAL);
        std::vector<uint8_t> plain;
        uint64_t lastAudioPingMs = 0;

        while (!ctx->stopFlag.load(std::memory_order_acquire))
        {
            if (ctx->audioTransport.load(std::memory_order_acquire) != audioTransport) break;

            const uint64_t preNowMs = NowMillis();
            if (preNowMs - lastAudioPingMs >= 300ULL)
            {
                lastAudioPingMs = preNowMs;
                uint16_t lossPermille = 0, jitterMs = 0, bufferMs = 0;
                ctx->audioPlayer.GetAudioTelemetry(lossPermille, jitterMs, bufferMs);

                proto::AudioPingPongPayload ping{};
                ping.hdr.flags = proto::kAudioPingFlagHasTelemetry;
                ping.hdr.reserved = jitterMs;
                ping.clientTimeUs = NowMicros();
                ping.hostTimeUs = 0;
                ping.audioLossPermille = lossPermille;
                ping.playoutBufferMs = bufferMs;
                audioTransport->SendEncrypted(proto::AppPacketType::AudioPing, &ping, sizeof(ping));
            }

            int r = audioTransport->ReceiveEncrypted(plain, 15);
            if (r < 0)
            {
                OSM_LOG_WARN("Client independent audio channel ended; video session remains unaffected");
                break;
            }
            if (r == 0 || plain.size() < sizeof(proto::AppPacketHeader)) continue;

            for (int burst = 0; burst < 16 && !ctx->stopFlag.load(std::memory_order_acquire); ++burst)
            {
                if (burst > 0)
                {
                    r = audioTransport->ReceiveEncrypted(plain, 0);
                    if (r <= 0 || plain.size() < sizeof(proto::AppPacketHeader)) break;
                }

                auto type = static_cast<proto::AppPacketType>(plain[0]);
                if (type == proto::AppPacketType::AudioFrame && plain.size() >= sizeof(proto::AudioFrameHeader))
                {
                    ctx->health.Audio(NowMillis());
                    const auto* hdr = reinterpret_cast<const proto::AudioFrameHeader*>(plain.data());
                    const size_t primaryEnd = sizeof(proto::AudioFrameHeader) + hdr->payloadBytes;
                    if (plain.size() >= primaryEnd)
                    {
                        const uint8_t* redPtr = nullptr;
                        int redLen = 0;
                        if ((hdr->hdr.flags & proto::kAudioFlagHasPrevRedundant) != 0 &&
                            hdr->redundantBytes > 0 &&
                            plain.size() >= primaryEnd + hdr->redundantBytes)
                        {
                            redPtr = plain.data() + primaryEnd;
                            redLen = hdr->redundantBytes;
                        }
                        const auto earlierBytes = redLen > 0
                            ? proto::EarlierAudioRepairBytes(*hdr, plain.size()) : uint16_t{0};
                        ctx->audioPlayer.PushOpusFrame(
                            plain.data() + sizeof(proto::AudioFrameHeader),
                            hdr->payloadBytes,
                            hdr->sampleRate,
                            hdr->channels,
                            hdr->sampleCount,
                            hdr->sequence,
                            hdr->captureTimeUs,
                            hdr->hdr.flags,
                            redPtr,
                            redLen,
                            earlierBytes ? plain.data() + primaryEnd + redLen : nullptr,
                            earlierBytes);
                    }
                }
                else if (type == proto::AppPacketType::AudioPong && plain.size() >= sizeof(proto::AudioPingPongPayload))
                {
                    const auto* pong = reinterpret_cast<const proto::AudioPingPongPayload*>(plain.data());
                    const uint64_t nowUs = NowMicros();
                    if (nowUs >= pong->clientTimeUs)
                    {
                        const uint64_t rttUs = nowUs - pong->clientTimeUs;
                        audioTransport->RecordRttMs(static_cast<uint32_t>(rttUs / 1000ULL));
                        if (pong->hostTimeUs > 0)
                        {
                            const int64_t midClientUs = static_cast<int64_t>(pong->clientTimeUs + (rttUs / 2ULL));
                            ctx->audioPlayer.RecordClockOffset(
                                midClientUs - static_cast<int64_t>(pong->hostTimeUs),
                                static_cast<uint32_t>(std::min<uint64_t>(rttUs, UINT32_MAX)));
                        }
                    }
                }
                else if (type == proto::AppPacketType::Disconnect)
                {
                    return;
                }
            }
        }
    }

    uint16_t AllocateActionSeq(EmbeddedClientContext* ctx)
    {
        uint32_t v = ctx->actionSeqCounter.fetch_add(1, std::memory_order_relaxed);
        uint16_t s = static_cast<uint16_t>(v & 0xFFFFU);
        if (s == 0)
        {
            v = ctx->actionSeqCounter.fetch_add(1, std::memory_order_relaxed);
            s = static_cast<uint16_t>(v & 0xFFFFU);
            if (s == 0) s = 1;
        }
        return s;
    }

    void SendMustExecuteAction(EmbeddedClientContext* ctx, proto::AppPacketType type, void* payload, size_t payloadLen)
    {
        if (!ctx || !ctx->transport || !payload || payloadLen < sizeof(proto::AppPacketHeader)) return;
        if (ctx->viewOnly && type != proto::AppPacketType::ControlVideoParams &&
            type != proto::AppPacketType::ControlSwitchDisplay &&
            type != proto::AppPacketType::ControlDesktopPair) return;

        auto* hdr = reinterpret_cast<proto::AppPacketHeader*>(payload);
        hdr->flags |= proto::kAppFlagHasActionSeq;
        hdr->reserved = AllocateActionSeq(ctx);
        if (type == proto::AppPacketType::ControlVirtualAudio)
        {
            // Never reuse the sequence the host is still echoing after a full wrap.
            if (hdr->reserved == ctx->lastAudioSeq) hdr->reserved = AllocateActionSeq(ctx);
            ctx->lastAudioSeq = hdr->reserved;
        }

        ctx->transport->SendEncrypted(type, payload, payloadLen);

        if (!ctx->transport->IsKcpActive() &&
            ctx->transport->GetTransportRoute() != static_cast<int32_t>(TransportRoute::CloudRelay))
        {
            PendingUdpAction item;
            item.type = type;
            item.payload.assign(reinterpret_cast<const uint8_t*>(payload),
                                reinterpret_cast<const uint8_t*>(payload) + payloadLen);
            item.firstSendUs = NowMicros();
            item.nextSendUs = item.firstSendUs + kUdpActionRetxOffsetsUs[0];
            {
                std::lock_guard<std::mutex> rl(ctx->retxMutex);
                if (ctx->udpRetxQueue.size() >= 96)
                {
                    ctx->udpRetxQueue.pop_front();
                }
                ctx->udpRetxQueue.push_back(std::move(item));
            }
            ctx->queueCv.notify_one();
        }
    }

    bool FlushPendingUdpActions(EmbeddedClientContext* ctx)
    {
        if (!ctx || !ctx->transport) return false;
        const uint64_t nowUs = NowMicros();
        std::vector<PendingUdpAction> toSend;
        bool hasMore = false;
        {
            std::lock_guard<std::mutex> rl(ctx->retxMutex);
            for (auto it = ctx->udpRetxQueue.begin(); it != ctx->udpRetxQueue.end();)
            {
                if (nowUs >= it->nextSendUs)
                {
                    PendingUdpAction copy;
                    copy.type = it->type;
                    copy.payload = it->payload;
                    toSend.push_back(std::move(copy));
                    it->copiesSent++;
                    if (it->copiesSent >= static_cast<int>(std::size(kUdpActionRetxOffsetsUs)))
                    {
                        it = ctx->udpRetxQueue.erase(it);
                        continue;
                    }
                    it->nextSendUs = it->firstSendUs + kUdpActionRetxOffsetsUs[it->copiesSent];
                }
                ++it;
            }
            hasMore = !ctx->udpRetxQueue.empty();
        }
        for (const auto& pkt : toSend)
        {
            ctx->transport->SendEncrypted(pkt.type, pkt.payload.data(), pkt.payload.size());
        }
        return hasMore;
    }


    void ScheduleInputSyncBurstLocked(EmbeddedClientContext* ctx)
    {
        ctx->inputSyncBurst = 2;
        ctx->nextInputSyncMs = std::min(ctx->nextInputSyncMs, NowMillis() + 40ULL);
    }

    void MaybeSendInputStateSync(EmbeddedClientContext* ctx, uint64_t nowMs)
    {
        if (!ctx || ctx->viewOnly || !ctx->transport ||
            (ctx->transport->GetPeerCaps() & proto::kPeerCapInputStateSync) == 0) return;
        proto::InputStateSyncPayload sync{};
        {
            std::lock_guard<std::mutex> il(ctx->inputStateMutex);
            if (nowMs < ctx->nextInputSyncMs) return;
            bool anyHeld = ctx->heldMouseButtons != 0;
            for (uint8_t b : ctx->heldKeys) anyHeld = anyHeld || b != 0;
            uint64_t intervalMs = anyHeld ? 250ULL : 1000ULL;
            if (ctx->inputSyncBurst > 0 && --ctx->inputSyncBurst > 0) intervalMs = 110ULL;
            ctx->nextInputSyncMs = nowMs + intervalMs;


            sync.lastActionSeq = static_cast<uint16_t>((ctx->actionSeqCounter.load(std::memory_order_relaxed) - 1U) &
                0xFFFFU);
            sync.mouseButtons = ctx->heldMouseButtons;
            memcpy(sync.heldKeys, ctx->heldKeys, sizeof(sync.heldKeys));
        }
        ctx->transport->SendEncrypted(proto::AppPacketType::InputStateSync, &sync, sizeof(sync));
    }

    void QueueKeyboardCommand(EmbeddedClientContext* ctx, KeyboardCommand command)
    {
        if (ctx->viewOnly || ctx->stopFlag.load() || ctx->remoteEnded.load()) return;
        {
            std::lock_guard<std::mutex> lock(ctx->keyboardMutex);
            if (command.kind == KeyboardCommandKind::Preference)
            {
                std::erase_if(ctx->keyboardQueue, [](const auto& item) { return item.kind == KeyboardCommandKind::Preference; });
            }
            if (command.kind == KeyboardCommandKind::Reset || ctx->keyboardQueue.size() >= 512)
            {
                std::erase_if(ctx->keyboardQueue, [](const auto& item) { return item.kind != KeyboardCommandKind::Preference; });
                ctx->keyboardQueue.push_back({KeyboardCommandKind::Reset});
            }
            if (command.kind != KeyboardCommandKind::Reset) ctx->keyboardQueue.push_back(std::move(command));
        }
        ctx->keyboardCv.notify_one();
    }

    void SendLegacyKeyboardEdge(EmbeddedClientContext* ctx, proto::InputKeyPayload packet)
    {
        std::lock_guard<std::mutex> lock(ctx->inputStateMutex);
        if (packet.vkCode >= 256) return;
        uint8_t& byte = ctx->heldKeys[packet.vkCode >> 3];
        const auto bit = static_cast<uint8_t>(1U << (packet.vkCode & 7));
        if (packet.isDown)
        {
            byte |= bit;
            ctx->heldKeyScan[packet.vkCode] = packet.scanCode;
            ctx->heldKeyExt[packet.vkCode] = packet.isExtended;
        }
        else
        {
            if (!(byte & bit)) return;
            byte &= static_cast<uint8_t>(~bit);
            ScheduleInputSyncBurstLocked(ctx);
        }
        SendMustExecuteAction(ctx, proto::AppPacketType::InputKey, &packet, sizeof(packet));
    }

    void ReleaseLegacyKeyboard(EmbeddedClientContext* ctx)
    {
        std::lock_guard<std::mutex> lock(ctx->inputStateMutex);
        for (uint16_t vk = 0; vk < 256; ++vk)
        {
            auto& byte = ctx->heldKeys[vk >> 3];
            const auto bit = static_cast<uint8_t>(1U << (vk & 7));
            if (!(byte & bit)) continue;
            byte &= static_cast<uint8_t>(~bit);
            proto::InputKeyPayload packet{};
            packet.vkCode = vk;
            packet.scanCode = ctx->heldKeyScan[vk];
            packet.isExtended = ctx->heldKeyExt[vk];
            SendMustExecuteAction(ctx, proto::AppPacketType::InputKey, &packet, sizeof(packet));
        }
        ScheduleInputSyncBurstLocked(ctx);
    }

    void EmbeddedClientKeyboardLoop(EmbeddedClientContext* ctx)
    {
        proto::InputKeyboardStatePayload state{};
        state.generation = 1;
        uint32_t request = 0;
        bool active = false;
        uint64_t lastStateSent = 0;
        while (!ctx->stopFlag.load() && !ctx->remoteEnded.load())
        {
            std::deque<KeyboardCommand> commands;
            {
                std::unique_lock<std::mutex> lock(ctx->keyboardMutex);
                ctx->keyboardCv.wait_for(lock, std::chrono::milliseconds(200), [&]
                {
                    return !ctx->keyboardQueue.empty() || ctx->stopFlag.load() || ctx->remoteEnded.load();
                });
                commands.swap(ctx->keyboardQueue);
            }
            for (auto& command : commands)
            {
                if (ctx->stopFlag.load() || ctx->remoteEnded.load()) break;
                switch (command.kind)
                {
                case KeyboardCommandKind::Reset:
                    ReleaseLegacyKeyboard(ctx);
                    if (active)
                    {
                        ++state.generation;
                        state.ordinal = 0;
                        memset(state.held, 0, sizeof(state.held));
                        SendMustExecuteAction(ctx, proto::AppPacketType::InputKeyboardState, &state, sizeof(state));
                        lastStateSent = NowMillis();
                    }
                    break;
                case KeyboardCommandKind::LegacyKey:
                    SendLegacyKeyboardEdge(ctx, command.legacy);
                    break;
                case KeyboardCommandKind::Text:
                    SendMustExecuteAction(ctx, proto::AppPacketType::InputUnicodeText, command.text.data(), command.text.size());
                    break;
                case KeyboardCommandKind::Preference:
                {
                    proto::ControlKeyboardPayload packet{};
                    packet.request = ++request;
                    packet.backend = command.backend;
                    SendMustExecuteAction(ctx, proto::AppPacketType::ControlKeyboard, &packet, sizeof(packet));
                    break;
                }
                case KeyboardCommandKind::Key:
                {
                    auto& packet = command.key;
                    const auto id = keyboard::KeyIndex(packet.scanCode, packet.virtualKey);
                    const bool held = keyboard::IsHeld(state.held, id);
                    if ((packet.edge == proto::KeyboardEdge::Down) == held) break;
                    keyboard::SetHeld(state.held, id, packet.edge != proto::KeyboardEdge::Up);
                    packet.generation = state.generation;
                    packet.ordinal = ++state.ordinal;
                    SendMustExecuteAction(ctx, proto::AppPacketType::InputKeyboardKey, &packet, sizeof(packet));
                    active = true;
                    break;
                }
                }
            }
            const uint64_t now = NowMillis();
            if (active && !ctx->stopFlag.load() && now - lastStateSent >= 200)
            {
                lastStateSent = now;
                auto snapshot = state;
                ctx->transport->SendEncrypted(proto::AppPacketType::InputKeyboardState, &snapshot, sizeof(snapshot));
            }
        }
    }

    void EmbeddedClientRenderLoop(EmbeddedClientContext* ctx)
    {
        ScopedHighResTimer hiResTimer;
        SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_ABOVE_NORMAL);
        OsmiumClientStats stats{};
        stats.transportRoute = ctx->transport->GetTransportRoute();
        stats.localPort = static_cast<int32_t>(ctx->transport->GetLocalPort());
        CopyStringSafe(stats.peerEndpoint, sizeof(stats.peerEndpoint), ctx->transport->GetActiveEndpointString());
        CopyStringSafe(stats.localEndpoint, sizeof(stats.localEndpoint), ctx->transport->GetLocalEndpointString());

        uint32_t decodedTotal = 0;
        uint32_t renderedTotal = 0;
        uint32_t renderedWindow = 0;
        double avgDecodeMs = 0.0;
        bool hasAcceptedFrame = false;
        bool hasRenderedFirstFrame = false;
        uint64_t lastIdrReqMs = 0;
        uint64_t lastDecodeFailureReportMs = 0;
        uint64_t lastBacklogIdrMs = 0;
        uint64_t backlogSinceMs = 0;
        uint32_t idrRetryCount = 0;
        uint64_t lastStatsMs = NowMillis();
        uint64_t lastDiagMs = lastStatsMs;
        uint64_t lastWaitKeyLogMs = 0;
        uint32_t diagPrevRendered = 0;
        video::StageTiming clientProcessing, clientPresent, clientIntervals, clientLatency;
        uint64_t peakDecodeWaitUs = 0;
        uint64_t lastVideoPresentUs = 0;
        uint32_t deferredPresents = 0;
        uint32_t resumedPresents = 0;
        size_t peakQueue = 0;
        uint64_t peakQueueMs = 0;
        bool prevGateWaiting = true;
        bool needsVideoAfterLinkGap = false;

        struct VideoStamp
        {
            uint64_t captureUs;
            uint64_t assembledUs;
            uint32_t id;
            uint8_t flags;
        };
        std::array<VideoStamp, 32> stamps{};
        auto recordPresentation = [&](uint32_t count, uint32_t frameId)
        {
            const uint64_t presentUs = NowMicros();
            if (lastVideoPresentUs) clientIntervals.Record(presentUs - lastVideoPresentUs);
            lastVideoPresentUs = presentUs;
            const auto& stamp = stamps[frameId % stamps.size()];
            if (stamp.id == frameId && stamp.assembledUs != 0)
            {
                if (presentUs >= stamp.assembledUs) clientLatency.Record(presentUs - stamp.assembledUs);
                if (stamp.captureUs > 0) ctx->audioPlayer.NotifyVideoFrameRendered(stamp.captureUs, presentUs);
                ctx->enableHdr.store((stamp.flags & proto::kVideoFlagHdr) != 0 ? 1 : 0);
                ctx->enableYuv444.store((stamp.flags & proto::kVideoFlagYuv444) != 0 ? 1 : 0);
            }
            ctx->presentedFrameId.store(frameId, std::memory_order_relaxed);
            ctx->lastRenderOkMs.store(NowMillis(), std::memory_order_relaxed);
            needsVideoAfterLinkGap = false;
            renderedTotal += count;
            renderedWindow += count;
            if (!hasRenderedFirstFrame && ctx->callbacks.onStarted)
                ctx->callbacks.onStarted(stats.videoWidth, stats.videoHeight, ctx->decoder.GetCodecName().c_str(),
                                         ctx->decoder.GetDecoderName().c_str());
            hasRenderedFirstFrame = true;
        };

        auto requestIdrBackoff = [&](uint64_t curMs, uint64_t curRttMs,
                                     const AssembledVideoFrame* rejectedFrame = nullptr)
        {
            if (rejectedFrame &&
                ReportVideoDecodeFailure(ctx->transport, *rejectedFrame, curMs, lastDecodeFailureReportMs))
            {
                lastIdrReqMs = curMs;
                ++idrRetryCount;
                ctx->idrReqSent.fetch_add(1, std::memory_order_relaxed);
                return;
            }
            if (curMs < ctx->activeKeyNackUntilMs.load(std::memory_order_relaxed))
            {
                return;
            }
            uint64_t gapMs = 0;
            if (!hasRenderedFirstFrame)
            {
                const uint64_t initGap = std::clamp<uint64_t>(curRttMs + 90ULL, 140ULL, 600ULL);
                gapMs = (idrRetryCount == 0) ? initGap : std::min<uint64_t>(initGap * 2ULL, 900ULL);
            }
            else
            {
                const uint64_t minRttGap = std::clamp<uint64_t>(curRttMs + 140ULL, 220ULL, 900ULL);
                gapMs = (idrRetryCount == 0)
                            ? minRttGap
                            : (idrRetryCount == 1
                                   ? std::max<uint64_t>(450ULL, minRttGap + 200ULL)
                                   : std::max<uint64_t>(850ULL, minRttGap * 2ULL));
            }
            if (lastIdrReqMs == 0 || (curMs - lastIdrReqMs) >= gapMs)
            {
                lastIdrReqMs = curMs;
                idrRetryCount++;
                ctx->idrReqSent.fetch_add(1, std::memory_order_relaxed);
                SendReliableIdrRequest(ctx->transport);
            }
        };

        lastIdrReqMs = NowMillis();
        ctx->idrReqSent.fetch_add(1, std::memory_order_relaxed);
        SendReliableIdrRequest(ctx->transport);

        while (!ctx->stopFlag.load() && !ctx->remoteEnded.load())
        {
            bool hasPendingRetx = FlushPendingUdpActions(ctx);
            if (ctx->recoverDecoder.exchange(false))
            {
                ctx->decoder.ReopenOnKeyframe();
                hasAcceptedFrame = false;
                SendReliableIdrRequest(ctx->transport);
            }

            uint64_t nowMs = NowMillis();
            const uint64_t rttMs = ctx->transport->GetLastRttMs();
            const uint64_t reorderGraceMs = VideoReorderWaitMs(
                ctx->transport->GetTransportRoute() == static_cast<int32_t>(TransportRoute::CloudRelay), rttMs);
            const uint64_t lastRx = ctx->lastRecvAnyPktMs.load(std::memory_order_relaxed);
            if (hasRenderedFirstFrame && lastRx != 0 && nowMs > lastRx && nowMs - lastRx >= 2000ULL)
            {
                needsVideoAfterLinkGap = true;
            }

            AssembledVideoFrame nextFrame;
            bool hasFrame = false;
            bool gateWaiting = false;
            uint32_t gateLastFed = 0;
            uint32_t headFrameId = 0;
            bool headIsKey = false;
            size_t queuedAfterPop = 0;
            uint64_t queueSpanMs = 0;
            {
                std::unique_lock<std::mutex> ql(ctx->queueMutex);
                if (ctx->frameQueue.empty())
                {
                    const int waitMs = ctx->decoder.RenderWaitMs(hasPendingRetx ? 3 : 8);
                    ctx->queueCv.wait_for(ql, std::chrono::milliseconds(waitMs));
                }
                uint32_t gateDropped = 0;
                hasFrame = ctx->decodeGate.SelectNext(
                    ctx->frameQueue, NowMillis(), gateDropped, nextFrame, reorderGraceMs);
                queuedAfterPop = ctx->frameQueue.size();
                gateWaiting = ctx->decodeGate.waitingForKeyframe;
                gateLastFed = ctx->decodeGate.LastFedFrameId();
                if (!ctx->frameQueue.empty())
                {
                    headFrameId = ctx->frameQueue.front().frameId;
                    headIsKey = ctx->frameQueue.front().isKeyFrame;
                    if (ctx->frameQueue.size() >= 2 &&
                        ctx->frameQueue.back().captureTimeUs > ctx->frameQueue.front().captureTimeUs)
                    {
                        queueSpanMs =
                            (ctx->frameQueue.back().captureTimeUs - ctx->frameQueue.front().captureTimeUs) / 1000ULL;
                    }
                }
                if (gateDropped != 0)
                {
                    ctx->gateSelectDropped.fetch_add(gateDropped, std::memory_order_relaxed);
                    ctx->droppedFrames.fetch_add(gateDropped);
                }
            }

            if (hasRenderedFirstFrame && !prevGateWaiting && gateWaiting && (nowMs - lastWaitKeyLogMs) >= 1000ULL)
            {
                lastWaitKeyLogMs = nowMs;
                OSM_LOG_WARN(
                    "Client DecodeGate entered waitingForKeyframe (lastFed=%u, headId=%u, headKey=%d, q=%zu, rtt=%llums, grace=%llums, pending=%u)",
                    gateLastFed, headFrameId, headIsKey ? 1 : 0, queuedAfterPop, rttMs, reorderGraceMs,
                    ctx->pendingSizeNow.load(std::memory_order_relaxed));
            }
            prevGateWaiting = gateWaiting;

            FlushPendingUdpActions(ctx);


            peakQueue = std::max(peakQueue, queuedAfterPop);
            peakQueueMs = std::max(peakQueueMs, queueSpanMs);
            const bool severeBacklog =
                !gateWaiting &&
                ((queueSpanMs >= 250ULL && queuedAfterPop >= 12) ||
                    queuedAfterPop >= (osmium::kVideoMaxQueuedFrames * 3) / 4);


            if (!severeBacklog) backlogSinceMs = 0;
            else if (backlogSinceMs == 0) backlogSinceMs = nowMs;
            const uint64_t backlogCooldownMs = std::max<uint64_t>(1500ULL, rttMs * 4ULL);
            if (severeBacklog && (nowMs - backlogSinceMs) >= 400ULL &&
                (lastBacklogIdrMs == 0 || (nowMs - lastBacklogIdrMs) >= backlogCooldownMs))
            {
                lastBacklogIdrMs = nowMs;
                requestIdrBackoff(nowMs, rttMs);
            }

            const bool reassemblyStalled = !hasFrame && video::IsVideoReassemblyStalled(
                nowMs, ctx->lastRenderOkMs.load(std::memory_order_relaxed),
                ctx->lastRecvVideoChunkMs.load(std::memory_order_relaxed), rttMs);
            ctx->transport->SetVideoReassemblyStalled(reassemblyStalled);
            const auto previousWidth = stats.videoWidth;
            const auto previousHeight = stats.videoHeight;
            if (!hasFrame)
            {
                uint32_t repaintFrameId = 0;
                const auto retryStartUs = NowMicros();
                if (ctx->decoder.PresentPending(stats.videoWidth, stats.videoHeight, &repaintFrameId))
                {
                    clientPresent.Record(NowMicros() - retryStartUs);
                    ++resumedPresents;
                    recordPresentation(1, repaintFrameId);
                }
                const bool linkIsBack = lastRx != 0 && lastRx <= nowMs && nowMs - lastRx < 1000ULL;
                if (!hasRenderedFirstFrame || gateWaiting || (needsVideoAfterLinkGap && linkIsBack) ||
                    reassemblyStalled)
                {
                    requestIdrBackoff(nowMs, rttMs);
                }


                if (queuedAfterPop > 0)
                {
                    std::unique_lock lock(ctx->queueMutex);
                    if (ctx->frameQueue.size() == queuedAfterPop && ctx->frameQueue.front().frameId == headFrameId)
                        ctx->queueCv.wait_for(lock, std::chrono::milliseconds(2));
                }
            }
            else
            {
                if (!hasAcceptedFrame && !nextFrame.isKeyFrame)
                {
                    requestIdrBackoff(nowMs, rttMs);
                }
                else
                {
                    double decMs = 0.0;
                    stats.receivedFrames = ctx->receivedFrames.load();
                    stats.droppedFrames = ctx->droppedFrames.load();
                    stats.rttMs = ctx->transport->GetLastRttMs();

                    bool videoFailure = false;
                    ClientVideoDecoder::FrameOutput output;
                    stamps[nextFrame.frameId % stamps.size()] =
                        {nextFrame.captureTimeUs, nextFrame.assembledUs, nextFrame.frameId, nextFrame.colorFlags};
                    const auto processStartUs = NowMicros();
                    if (nextFrame.assembledUs && processStartUs >= nextFrame.assembledUs)
                        peakDecodeWaitUs = std::max(peakDecodeWaitUs, processStartUs - nextFrame.assembledUs);
                    const bool hasNextConsecutive = queuedAfterPop > 0 &&
                        (headIsKey || headFrameId == nextFrame.frameId + 1U);
                    const bool skipStaleRender = hasRenderedFirstFrame && hasNextConsecutive &&
                        ((queuedAfterPop >= 2 && queueSpanMs >= 25ULL) || queuedAfterPop >= 3);
                    bool ok = ctx->decoder.DecodeAndRenderFrame(
                        nextFrame.codecId,
                        nextFrame.isKeyFrame,
                        nextFrame.width,
                        nextFrame.height,
                        nextFrame.colorFlags,
                        nextFrame.payload.data(),
                        nextFrame.payload.size(),
                        stats,
                        decMs,
                        videoFailure,
                        output,
                        hasNextConsecutive,
                        nextFrame.frameId,
                        skipStaleRender);

                    const auto processEndUs = NowMicros();
                    clientProcessing.Record(processEndUs - processStartUs - output.presentUs);
                    if (output.presented || output.deferred) clientPresent.Record(output.presentUs);
                    deferredPresents += output.deferred;
                    hasAcceptedFrame = hasAcceptedFrame || ok;
                    decodedTotal += output.decoded;
                    if (output.decoded != 0)
                    {
                        ctx->decodeOkCount.fetch_add(output.decoded, std::memory_order_relaxed);
                        avgDecodeMs = avgDecodeMs * 0.85 + decMs * 0.15;
                        if (nextFrame.isKeyFrame || (!gateWaiting && queuedAfterPop <= osmium::kVideoMaxOrderedBacklog))
                        {
                            idrRetryCount = 0;
                        }
                    }
                    if (output.presented != 0)
                    {
                        stats.videoWidth = nextFrame.width;
                        stats.videoHeight = nextFrame.height;
                        recordPresentation(output.presented, output.frameId);
                    }
                    if (!ok || videoFailure)
                    {
                        ctx->decodeFailCount.fetch_add(1, std::memory_order_relaxed);
                        if (videoFailure)
                        {
                            std::lock_guard<std::mutex> lock(ctx->queueMutex);
                            ctx->decodeGate.RequireKeyframe();
                        }
                        requestIdrBackoff(nowMs, rttMs, videoFailure ? &nextFrame : nullptr);
                    }
                }
            }

            nowMs = NowMillis();
            // Input mapping follows the displayed frame, including a successful repaint.
            const bool resized = previousWidth > 0 &&
                (stats.videoWidth != previousWidth || stats.videoHeight != previousHeight);
            if (nowMs - lastStatsMs >= 500 || (resized && nowMs > lastStatsMs))
            {
                double sec = static_cast<double>(nowMs - lastStatsMs) / 1000.0;
                lastStatsMs = nowMs;
                uint64_t bytesWin = ctx->bytesRecvWindow.exchange(0);

                uint64_t rxPkts = 0, lostPkts = 0;
                ctx->transport->GetPacketStats(rxPkts, lostPkts);
                double lossPct = static_cast<double>(ctx->transport->GetRecentLossPercentX100()) / 100.0;

                stats.receivedFrames = ctx->receivedFrames.load();
                stats.decodedFrames = decodedTotal;
                stats.renderedFrames = renderedTotal;
                stats.droppedFrames = ctx->droppedFrames.load();
                stats.fps = static_cast<double>(renderedWindow) / sec;
                stats.bitrateMbps = (static_cast<double>(bytesWin) * 8.0) / (sec * 1000000.0);
                stats.decodeLatencyMs = avgDecodeMs;
                stats.rttMs = ctx->transport->GetLastRttMs();
                stats.nativeWidth = ctx->nativeWidth.load() > 0 ? ctx->nativeWidth.load() : stats.videoWidth;
                stats.nativeHeight = ctx->nativeHeight.load() > 0 ? ctx->nativeHeight.load() : stats.videoHeight;
                stats.receivedPackets = rxPkts;
                stats.lostPackets = lostPkts;
                stats.packetLossPercent = lossPct;
                stats.activeDisplayIndex = ctx->activeDisplayIndex.load();
                stats.mouseMode = ctx->mouseMode.load();
                stats.virtualMouseEngaged = ctx->virtualMouseEngaged.load();
                stats.enableHdr = ctx->enableHdr.load();
                stats.enableYuv444 = ctx->enableYuv444.load();
                const uint64_t lastRxMs = ctx->lastRecvAnyPktMs.load(std::memory_order_relaxed);
                stats.linkSilentMs = (lastRxMs != 0 && nowMs > lastRxMs)
                                         ? static_cast<int32_t>(std::min<uint64_t>(nowMs - lastRxMs, 0x7FFFFFFFULL))
                                         : 0;
                stats.localPort = static_cast<int32_t>(ctx->transport->GetLocalPort());
                stats.transportRoute = ctx->transport->GetTransportRoute();
                ctx->transport->UpdateVideoRecovery(nowMs);
                CopyStringSafe(stats.codecName, sizeof(stats.codecName), ctx->decoder.GetCodecName());
                CopyStringSafe(stats.decoderName, sizeof(stats.decoderName), ctx->decoder.GetDecoderName());
                CopyStringSafe(stats.peerEndpoint, sizeof(stats.peerEndpoint),
                               ctx->transport->GetRemoteEndpointString());
                CopyStringSafe(stats.localEndpoint, sizeof(stats.localEndpoint),
                               ctx->transport->GetLocalEndpointString());
                renderedWindow = 0;

                if (ctx->callbacks.onStatsUpdated)
                {
                    ctx->callbacks.onStatsUpdated(&stats);
                }
            }

            if (nowMs - lastDiagMs >= 2000ULL)
            {
                const double diagSec = static_cast<double>(nowMs - lastDiagMs) / 1000.0;
                lastDiagMs = nowMs;
                const uint32_t diagRendered = renderedTotal - diagPrevRendered;
                diagPrevRendered = renderedTotal;
                const double diagFps = static_cast<double>(diagRendered) / std::max(0.1, diagSec);

                uint64_t rxPkts = 0, lostPkts = 0;
                ctx->transport->GetPacketStats(rxPkts, lostPkts);
                const auto txDiag = ctx->transport->GetDiagStats();
                const auto decDiag = ctx->decoder.GetDiagStats();
                if (clientProcessing.samples)
                {
                    OSM_LOG_INFO("Client frame pipeline decode+draw=%.2f/%.2f present=%.2f/%.2f "
                                 "interval=%.2f/%.2f ms (p95/p99) deferred=%u resumed=%u peakQueue=%zu "
                                 "peakSpanMs=%llu nonblocking=%d assembledToPresentMs=%.2f/%.2f (p95/max) "
                                 "maxMs(queue/decode+draw/present/interval)=%.2f/%.2f/%.2f/%.2f",
                                 clientProcessing.PercentileMs(95), clientProcessing.PercentileMs(99),
                                 clientPresent.PercentileMs(95), clientPresent.PercentileMs(99),
                                 clientIntervals.PercentileMs(95), clientIntervals.PercentileMs(99), deferredPresents,
                                 resumedPresents, peakQueue, peakQueueMs, decDiag.nonblocking ? 1 : 0,
                                 clientLatency.PercentileMs(95), clientLatency.MaxMs(), peakDecodeWaitUs / 1000.0,
                                 clientProcessing.MaxMs(), clientPresent.MaxMs(), clientIntervals.MaxMs());
                    clientProcessing = {};
                    clientPresent = {};
                    clientIntervals = {};
                    clientLatency = {};
                    peakDecodeWaitUs = 0;
                    deferredPresents = 0;
                    resumedPresents = 0;
                    peakQueue = 0;
                    peakQueueMs = 0;
                }

                const uint64_t lastAny = ctx->lastRecvAnyPktMs.load(std::memory_order_relaxed);
                const uint64_t lastVid = ctx->lastRecvVideoChunkMs.load(std::memory_order_relaxed);
                const uint64_t lastRen = ctx->lastRenderOkMs.load(std::memory_order_relaxed);
                const uint64_t idleAny = (lastAny > 0 && nowMs >= lastAny) ? (nowMs - lastAny) : 0ULL;
                const uint64_t idleVid = (lastVid > 0 && nowMs >= lastVid) ? (nowMs - lastVid) : 0ULL;
                const uint64_t idleRen = (lastRen > 0 && nowMs >= lastRen) ? (nowMs - lastRen) : 0ULL;

                const bool stalled = (diagRendered == 0);
                if (stalled)
                {
                    OSM_LOG_WARN(
                        "Client video diag [STALL] (route=%d, ep=%s): fps=%.1f, bw=%.2fMbps, rtt=%ums, loss=%.2f%% (rx=%llu lost=%llu seq=%llu), "
                        "chunks=%llu (keyCh=%llu lastF=%u/%uch lastK=%u/%uch), asm=(K:%u P:%u inv:%u dup:%u), pend=%u, "
                        "evict=(K:%u P:%u), stale=(K:%u P:%u), gate=(waitK=%d q=%zu lastFed=%u head=%u qDrop=%u selDrop=%u), "
                        "dec=(ok=%u fail=%u pres=%u eag=%u fl=%u needK=%d/%u hwF=%u swF=%u presF=%u presHr=0x%08X), "
                        "tx=(txE=%llu/%d rxE=%llu/%d decF=%llu/%d/0x%08X seqRej=%llu rDrop=%llu kcp=%llu/%llu), "
                        "udpRx=%llu/%lluB, "
                        "idrReq=%u keyNack=%u fec=(rx=%u rec=%u/%uf), idleMs=(any=%llu vid=%llu ren=%llu), pong=%llu status=%llu",
                        stats.transportRoute, stats.peerEndpoint, diagFps, stats.bitrateMbps, stats.rttMs,
                        stats.packetLossPercent, rxPkts, lostPkts, txDiag.maxRecvSeq,
                        ctx->videoChunksRecv.load(std::memory_order_relaxed),
                        ctx->videoKeyChunksRecv.load(std::memory_order_relaxed),
                        ctx->lastVideoChunkFrameId.load(std::memory_order_relaxed),
                        static_cast<unsigned>(ctx->lastVideoChunkTotal.load(std::memory_order_relaxed)),
                        ctx->lastKeyChunkFrameId.load(std::memory_order_relaxed),
                        static_cast<unsigned>(ctx->lastKeyChunkTotal.load(std::memory_order_relaxed)),
                        ctx->reasmDiag.assembledKey.load(std::memory_order_relaxed),
                        ctx->reasmDiag.assembledP.load(std::memory_order_relaxed),
                        ctx->reasmDiag.invalidChunk.load(std::memory_order_relaxed),
                        ctx->reasmDiag.dupChunk.load(std::memory_order_relaxed),
                        ctx->pendingSizeNow.load(std::memory_order_relaxed),
                        ctx->reasmDiag.evictedKey.load(std::memory_order_relaxed),
                        ctx->reasmDiag.evictedP.load(std::memory_order_relaxed),
                        ctx->reasmStalePurgedKey.load(std::memory_order_relaxed),
                        ctx->reasmStalePurgedP.load(std::memory_order_relaxed),
                        gateWaiting ? 1 : 0, queuedAfterPop, gateLastFed, headFrameId,
                        ctx->gateQueueDropped.load(std::memory_order_relaxed),
                        ctx->gateSelectDropped.load(std::memory_order_relaxed),
                        ctx->decodeOkCount.load(std::memory_order_relaxed),
                        ctx->decodeFailCount.load(std::memory_order_relaxed),
                        decDiag.actualPresents, decDiag.eagainNoOutputs, decDiag.flushes,
                        decDiag.needsKeyframeNow ? 1 : 0, decDiag.needsKeyRejects,
                        decDiag.presentHwFails, decDiag.presentSwFails, decDiag.swapPresentFails, decDiag.lastPresentHr,
                        txDiag.txErrCount, txDiag.lastTxErr, txDiag.rxErrCount, txDiag.lastRxErr,
                        txDiag.decryptFailCount, txDiag.lastDecryptFailStage, txDiag.lastDecryptNtStatus,
                        txDiag.seqRejectCount, txDiag.relayQueueDropCount, txDiag.kcpTxSegs, txDiag.kcpRxSegs,
                        txDiag.udpRxDatagrams, txDiag.udpRxBytes,
                        ctx->idrReqSent.load(std::memory_order_relaxed),
                        ctx->keyNackSent.load(std::memory_order_relaxed),
                        ctx->reasmDiag.fecParityRecv.load(std::memory_order_relaxed),
                        ctx->reasmDiag.fecRecoveredChunks.load(std::memory_order_relaxed),
                        ctx->reasmDiag.fecRecoveredFrames.load(std::memory_order_relaxed), idleAny, idleVid, idleRen,
                        ctx->pongRecvCount.load(std::memory_order_relaxed),
                        ctx->statusJsonRecvCount.load(std::memory_order_relaxed));
                }
                else
                {
                    OSM_LOG_INFO(
                        "Client video diag (route=%d, ep=%s): fps=%.1f, bw=%.2fMbps, rtt=%ums, loss=%.2f%% (rx=%llu lost=%llu), "
                        "chunks=%llu (keyCh=%llu lastF=%u/%uch lastK=%u/%uch), asm=(K:%u P:%u), pend=%u, "
                        "evict=(K:%u P:%u), stale=(K:%u P:%u), gate=(waitK=%d q=%zu lastFed=%u qDrop=%u selDrop=%u), "
                        "dec=(ok=%u fail=%u pres=%u eag=%u fl=%u), idrReq=%u keyNack=%u fec=(rx=%u rec=%u/%uf), pong=%llu",
                        stats.transportRoute, stats.peerEndpoint, diagFps, stats.bitrateMbps, stats.rttMs,
                        stats.packetLossPercent, rxPkts, lostPkts,
                        ctx->videoChunksRecv.load(std::memory_order_relaxed),
                        ctx->videoKeyChunksRecv.load(std::memory_order_relaxed),
                        ctx->lastVideoChunkFrameId.load(std::memory_order_relaxed),
                        static_cast<unsigned>(ctx->lastVideoChunkTotal.load(std::memory_order_relaxed)),
                        ctx->lastKeyChunkFrameId.load(std::memory_order_relaxed),
                        static_cast<unsigned>(ctx->lastKeyChunkTotal.load(std::memory_order_relaxed)),
                        ctx->reasmDiag.assembledKey.load(std::memory_order_relaxed),
                        ctx->reasmDiag.assembledP.load(std::memory_order_relaxed),
                        ctx->pendingSizeNow.load(std::memory_order_relaxed),
                        ctx->reasmDiag.evictedKey.load(std::memory_order_relaxed),
                        ctx->reasmDiag.evictedP.load(std::memory_order_relaxed),
                        ctx->reasmStalePurgedKey.load(std::memory_order_relaxed),
                        ctx->reasmStalePurgedP.load(std::memory_order_relaxed),
                        gateWaiting ? 1 : 0, queuedAfterPop, gateLastFed,
                        ctx->gateQueueDropped.load(std::memory_order_relaxed),
                        ctx->gateSelectDropped.load(std::memory_order_relaxed),
                        ctx->decodeOkCount.load(std::memory_order_relaxed),
                        ctx->decodeFailCount.load(std::memory_order_relaxed),
                        decDiag.actualPresents, decDiag.eagainNoOutputs, decDiag.flushes,
                        ctx->idrReqSent.load(std::memory_order_relaxed),
                        ctx->keyNackSent.load(std::memory_order_relaxed),
                        ctx->reasmDiag.fecParityRecv.load(std::memory_order_relaxed),
                        ctx->reasmDiag.fecRecoveredChunks.load(std::memory_order_relaxed),
                        ctx->reasmDiag.fecRecoveredFrames.load(std::memory_order_relaxed),
                        ctx->pongRecvCount.load(std::memory_order_relaxed));
                }
            }
        }

        if (ctx->callbacks.onEnded && ctx->remoteEnded.load())
        {
            std::string reason;
            {
                std::lock_guard<std::mutex> lock(ctx->endReasonMutex);
                reason = ctx->remoteEndReason;
            }
            if (ctx->transportLost.load())
                ctx->callbacks.onEnded(-1, "Transport closed");
            else
                ctx->callbacks.onEnded(0, reason.empty() ? "Host ended the session" : reason.c_str());
        }
    }
}

OSMIUM_API int32_t Osmium_Init(const char* gameControllerDbPath, OsmiumLogCallback logCallback)
{
    Logger::SetCallback(logCallback);
    if (g_Initialized) return 1;

    WSADATA wsa{};
    if (WSAStartup(MAKEWORD(2, 2), &wsa) != 0)
    {
        OSM_LOG_ERROR("WSAStartup failed");
        return 0;
    }

    av_log_set_callback(FfmpegLogBridge);

    if (!SDL_Init(SDL_INIT_GAMEPAD | SDL_INIT_JOYSTICK | SDL_INIT_EVENTS))
    {
        OSM_LOG_WARN("SDL_Init partial failure: %s", SDL_GetError());
    }

    if (gameControllerDbPath && *gameControllerDbPath)
    {
        int added = SDL_AddGamepadMappingsFromFile(gameControllerDbPath);
        OSM_LOG_INFO("Loaded %d gamepad mappings from %s", added, gameControllerDbPath);
    }

    g_Initialized = true;
    OSM_LOG_INFO("Osmium native engine initialized (FFmpeg %s, SDL %d.%d.%d)",
                 av_version_info(), SDL_MAJOR_VERSION, SDL_MINOR_VERSION, SDL_MICRO_VERSION);
    return 1;
}

OSMIUM_API void Osmium_Shutdown(void)
{
    if (!g_Initialized) return;
    VirtualDisplayManager::Instance().UnplugAll();
    SDL_Quit();
    WSACleanup();
    g_Initialized = false;
}

static bool SafeProbeHardwareEncoder(const char* name)
{
    const AVCodec* c = avcodec_find_encoder_by_name(name);
    if (!c) return false;

    AVCodecContext* ctx = avcodec_alloc_context3(c);
    if (!ctx) return false;

    ctx->width = 1280;
    ctx->height = 720;
    ctx->time_base = {1, 60};
    ctx->framerate = {60, 1};
    ctx->pix_fmt = AV_PIX_FMT_NV12;

    bool ok = false;
    __try
    {
        ok = (avcodec_open2(ctx, c, nullptr) >= 0);
    }
    __except (EXCEPTION_EXECUTE_HANDLER)
    {
        ok = false;
    }

    avcodec_free_context(&ctx);
    return ok;
}

static bool SafeProbeD3D11VideoDevice()
{
    bool supported = false;
    __try
    {
        ID3D11Device* d3dRaw = nullptr;
        D3D_FEATURE_LEVEL fl{};
        if (SUCCEEDED(D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr,
            D3D11_CREATE_DEVICE_VIDEO_SUPPORT, nullptr, 0,
            D3D11_SDK_VERSION, &d3dRaw, &fl, nullptr)) && d3dRaw)
        {
            ID3D11VideoDevice* vdevRaw = nullptr;
            if (SUCCEEDED(d3dRaw->QueryInterface(__uuidof(ID3D11VideoDevice), reinterpret_cast<void**>(&vdevRaw))) &&
                vdevRaw)
            {
                supported = true;
                vdevRaw->Release();
            }
            d3dRaw->Release();
        }
    }
    __except (EXCEPTION_EXECUTE_HANDLER)
    {
        supported = false;
    }
    return supported;
}

OSMIUM_API int32_t Osmium_ProbeCapabilities(OsmiumCapabilities* outCaps)
{
    if (!outCaps) return 0;
    memset(outCaps, 0, sizeof(*outCaps));
    outCaps->maxWidth = video::kMaxStreamWidth;
    outCaps->maxHeight = video::kMaxStreamHeight;

    std::string chosenEnc;
    std::string chosenDec;
    std::thread probeThread([&]()
    {
        HRESULT hrCom = CoInitializeEx(nullptr, COINIT_MULTITHREADED);

        if (SafeProbeD3D11VideoDevice())
        {
            outCaps->hasHardwareDecoder = 1;
            chosenDec = "D3D11VA Hardware Decoder";
        }
        else
        {
            chosenDec = "FFmpeg Software Decoder";
        }

        outCaps->decoderSupportsH264 = avcodec_find_decoder(AV_CODEC_ID_H264) ? 1 : 0;
        outCaps->decoderSupportsHevc = avcodec_find_decoder(AV_CODEC_ID_HEVC) ? 1 : 0;
        outCaps->decoderSupportsAv1 = avcodec_find_decoder(AV_CODEC_ID_AV1) ? 1 : 0;

        const char* hwH264[] = {"h264_nvenc", "h264_amf", "h264_qsv", "h264_mf"};
        const char* hwHevc[] = {"hevc_nvenc", "hevc_amf", "hevc_qsv", "hevc_mf"};
        const char* hwAv1[] = {"av1_nvenc", "av1_amf", "av1_qsv", "av1_mf"};

        for (const char* n : hwHevc)
        {
            if (SafeProbeHardwareEncoder(n))
            {
                outCaps->encoderSupportsHevc = 1;
                outCaps->hasHardwareEncoder = 1;
                if (chosenEnc.empty()) chosenEnc = n;
                break;
            }
        }
        for (const char* n : hwH264)
        {
            if (SafeProbeHardwareEncoder(n))
            {
                outCaps->encoderSupportsH264 = 1;
                outCaps->hasHardwareEncoder = 1;
                if (chosenEnc.empty()) chosenEnc = n;
                break;
            }
        }
        for (const char* n : hwAv1)
        {
            if (SafeProbeHardwareEncoder(n))
            {
                outCaps->encoderSupportsAv1 = 1;
                outCaps->hasHardwareEncoder = 1;
                break;
            }
        }

        if (!outCaps->encoderSupportsH264 && avcodec_find_encoder_by_name("libopenh264"))
        {
            outCaps->encoderSupportsH264 = 1;
            if (chosenEnc.empty()) chosenEnc = "libopenh264";
        }
        if (!outCaps->encoderSupportsAv1 && avcodec_find_encoder_by_name("libsvtav1"))
        {
            outCaps->encoderSupportsAv1 = 1;
        }
        outCaps->supportsHdr = (outCaps->encoderSupportsHevc || outCaps->encoderSupportsAv1) ? 1 : 0;

        if (SUCCEEDED(hrCom))
        {
            CoUninitialize();
        }
    });
    probeThread.join();

    CopyStringSafe(outCaps->preferredDecoderName, sizeof(outCaps->preferredDecoderName), chosenDec);
    CopyStringSafe(outCaps->preferredEncoderName, sizeof(outCaps->preferredEncoderName),
                   chosenEnc.empty() ? "libopenh264" : chosenEnc);

    return 1;
}

OSMIUM_API int32_t Osmium_EnumDisplays(OsmiumDisplayInfo* outDisplays, int32_t maxCount)
{
    if (!outDisplays || maxCount <= 0) return 0;
    auto list = HostCapture::EnumerateDisplays();
    int32_t count = static_cast<int32_t>(std::min<size_t>(list.size(), static_cast<size_t>(maxCount)));
    for (int32_t i = 0; i < count; ++i)
    {
        outDisplays[i] = list[static_cast<size_t>(i)];
    }
    return count;
}

OSMIUM_API int32_t Osmium_EnumMicDevices(OsmiumAudioDeviceInfo* outDevices, int32_t maxCount)
{
    if (!outDevices || maxCount <= 0) return 0;
    auto list = ClientMicCapture::EnumerateMicDevices();
    int32_t count = static_cast<int32_t>(std::min<size_t>(list.size(), static_cast<size_t>(maxCount)));
    for (int32_t i = 0; i < count; ++i)
    {
        outDevices[i] = list[static_cast<size_t>(i)];
    }
    return count;
}

OSMIUM_API void* Osmium_AcquireVideoWarmup(const char* preferredGpuId)
{
    try
    {
        return PrepareVideoAdapter(preferredGpuId).Detach();
    }
    catch (...)
    {
        return nullptr;
    }
}

OSMIUM_API int32_t Osmium_EnumGpus(OsmiumGpuInfo* outGpus, int32_t maxCount)
{
    if (!outGpus || maxCount <= 0) return 0;
    auto list = EnumerateGpuInfos();
    int32_t count = static_cast<int32_t>(std::min<size_t>(list.size(), static_cast<size_t>(maxCount)));
    for (int32_t i = 0; i < count; ++i)
    {
        outGpus[i] = list[static_cast<size_t>(i)];
    }
    return count;
}

OSMIUM_API int32_t Osmium_GetDriverStatus(int32_t* outHasUsbIp, int32_t* outIsElevated, int32_t* outIsSystem)
{
    bool usbRun = UsbIpVirtualDevices::IsDriverAvailable();

    if (outHasUsbIp) *outHasUsbIp = usbRun ? 1 : 0;
    if (outIsElevated) *outIsElevated = DriverSetupHelper::IsProcessElevated() ? 1 : 0;
    if (outIsSystem) *outIsSystem = DriverSetupHelper::IsRunningAsSystem() ? 1 : 0;
    return 1;
}

OSMIUM_API int32_t Osmium_InstallUsbIpDriver(void)
{
    return UsbIpVirtualDevices::EnsureDriverInstalled() ? 1 : 0;
}

OSMIUM_API int32_t Osmium_UninstallUsbIpDriver(void)
{
    return UsbIpVirtualDevices::UninstallDriver() ? 1 : 0;
}

OSMIUM_API int32_t Osmium_InstallVirtualDrivers(void)
{
    const std::wstring usbInf = DriverSetupHelper::GetDriversBaseDir() + L"\\usbip2_ude\\usbip2_ude.inf";
    const bool hasUsbPkg = GetFileAttributesW(usbInf.c_str()) != INVALID_FILE_ATTRIBUTES;
    bool usbOk = hasUsbPkg ? UsbIpVirtualDevices::EnsureDriverInstalled() : false;
    bool vddOk = VirtualDisplayManager::Instance().EnsureDriverInstalled();
    if (!hasUsbPkg) return vddOk ? 1 : 0;
    return (usbOk && vddOk) ? 1 : (usbOk ? 1 : 0);
}

OSMIUM_API int32_t Osmium_UninstallVirtualDrivers(void)
{
    bool usbOk = UsbIpVirtualDevices::UninstallDriver();
    bool vddOk = VirtualDisplayManager::Instance().UninstallDriver();
    return (usbOk || vddOk) ? 1 : 0;
}

OSMIUM_API int32_t Osmium_GetVirtualDisplayDriverStatus(
    int32_t* outInstalled,
    int32_t* outReady,
    int32_t* outActiveCount)
{
    bool running = false;
    bool installed = VirtualDisplayManager::Instance().IsDriverInstalled(&running);
    uint32_t activeCount = 0;
    bool ready = VirtualDisplayManager::Instance().IsDriverReady(&activeCount);
    if (outInstalled) *outInstalled = installed ? 1 : 0;
    if (outReady) *outReady = ready ? 1 : 0;
    if (outActiveCount) *outActiveCount = static_cast<int32_t>(activeCount);
    return 1;
}

OSMIUM_API int32_t Osmium_InstallVirtualDisplayDriver(void)
{
    return VirtualDisplayManager::Instance().EnsureDriverInstalled() ? 1 : 0;
}

OSMIUM_API int32_t Osmium_UninstallVirtualDisplayDriver(void)
{
    return VirtualDisplayManager::Instance().UninstallDriver() ? 1 : 0;
}

OSMIUM_API int32_t Osmium_PlugVirtualDisplay(
    int32_t width,
    int32_t height,
    int32_t refreshHz,
    int32_t physicalWidthMm,
    int32_t physicalHeightMm,
    OsmiumVirtualDisplayInfo* outInfo)
{
    if (!outInfo) return 0;
    return VirtualDisplayManager::Instance().PlugDisplay(
        width, height, refreshHz, physicalWidthMm, physicalHeightMm, *outInfo)
        ? 1
        : 0;
}

OSMIUM_API int32_t Osmium_UnplugVirtualDisplay(uint32_t slotId)
{
    return VirtualDisplayManager::Instance().UnplugDisplay(slotId) ? 1 : 0;
}

OSMIUM_API void Osmium_UnplugAllVirtualDisplays(void)
{
    VirtualDisplayManager::Instance().UnplugAll();
}

OSMIUM_API int32_t Osmium_GetVirtualDisplayPlacement(uint32_t slotId, OsmiumVirtualDisplayPlacement* placement)
{
    return placement && VirtualDisplayManager::Instance().GetDisplayPlacement(slotId, *placement) ? 1 : 0;
}

OSMIUM_API int32_t Osmium_RestoreVirtualDisplayPlacement(uint32_t slotId, const OsmiumVirtualDisplayPlacement* placement)
{
    return placement && VirtualDisplayManager::Instance().RestoreDisplayPlacement(slotId, *placement) ? 1 : 0;
}

OSMIUM_API int32_t Osmium_BeginHostDisplayBehavior(
    int32_t behavior, int32_t width, int32_t height, int32_t refreshHz, OsmiumVirtualDisplayInfo* outInfo)
{
    return outInfo && VirtualDisplayManager::Instance().BeginHostDisplayBehavior(
        static_cast<HostDisplayBehavior>(behavior), width, height, refreshHz, *outInfo) ? 1 : 0;
}

OSMIUM_API int32_t Osmium_EndHostDisplayBehavior(uint32_t slotId)
{
    return VirtualDisplayManager::Instance().EndHostDisplayBehavior(slotId) ? 1 : 0;
}

OSMIUM_API int32_t Osmium_RunSystemService(void)
{
    return HostSystemAgent::RunSystemServiceMain();
}

OSMIUM_API int32_t Osmium_RunOneShotSasService(void)
{
    return HostSystemAgent::RunOneShotSasServiceMain();
}

OSMIUM_API int32_t Osmium_RunInputAgent(void)
{
    return HostSystemAgent::RunInputAgentMain();
}

OSMIUM_API int32_t Osmium_InstallSystemService(void)
{
    return HostSystemAgent::InstallSystemService() ? 1 : 0;
}

OSMIUM_API int32_t Osmium_UninstallSystemService(void)
{
    return HostSystemAgent::UninstallSystemService() ? 1 : 0;
}

OSMIUM_API int32_t Osmium_IsSystemServiceRunning(void)
{
    return HostSystemAgent::IsSystemServiceRunning() ? 1 : 0;
}

OSMIUM_API int32_t Osmium_GetConnectedGamepads(OsmiumGamepadInfo* outGamepads, int32_t maxCount)
{
    if (!outGamepads || maxCount <= 0) return 0;
    SDL_PumpEvents();

    int count = 0;
    SDL_JoystickID* ids = SDL_GetJoysticks(&count);
    if (!ids) return 0;

    int written = 0;
    for (int i = 0; i < count && written < maxCount; ++i)
    {
        SDL_JoystickID jid = ids[i];
        OsmiumGamepadInfo info{};
        info.joystickIndex = i;
        info.instanceId = static_cast<int32_t>(jid);
        info.isGameController = SDL_IsGamepad(jid) ? 1 : 0;

        const char* name = SDL_GetJoystickNameForID(jid);
        CopyStringSafe(info.name, sizeof(info.name), name ? name : "Unknown Controller");

        SDL_GUID guid = SDL_GetJoystickGUIDForID(jid);
        SDL_GUIDToString(guid, info.guid, sizeof(info.guid));

        SDL_Joystick* joy = SDL_OpenJoystick(jid);
        if (joy)
        {
            info.buttonCount = SDL_GetNumJoystickButtons(joy);
            info.axisCount = SDL_GetNumJoystickAxes(joy);
            info.hatCount = SDL_GetNumJoystickHats(joy);
            SDL_CloseJoystick(joy);
        }

        outGamepads[written++] = info;
    }
    SDL_free(ids);
    return written;
}

static int32_t PollJoystickForId(SDL_JoystickID id, OsmiumGamepadLiveState* outState, OsmiumGamepadLiveState* mapped)
{
    if (!outState) return 0;
    memset(outState, 0, sizeof(*outState));
    if (mapped) memset(mapped, 0, sizeof(*mapped));
    outState->lastPressedButton = -1;
    outState->lastMovedAxis = -1;
    SDL_Joystick* joy = SDL_OpenJoystick(id);
    if (!joy) return 0;

    outState->connected = 1;
    int nb = std::min(32, SDL_GetNumJoystickButtons(joy));
    for (int b = 0; b < nb; ++b)
    {
        if (SDL_GetJoystickButton(joy, b))
        {
            outState->buttonsMask |= (1 << b);
            outState->lastPressedButton = b;
        }
    }

    int na = std::min(8, SDL_GetNumJoystickAxes(joy));
    for (int a = 0; a < na; ++a)
    {
        int16_t val = SDL_GetJoystickAxis(joy, a);
        outState->axes[a] = val;
        if (abs(val) > 16000 && outState->lastMovedAxis == -1)
        {
            outState->lastMovedAxis = a;
            outState->lastMovedAxisDirection = val > 0 ? 1 : -1;
        }
    }

    int nh = std::min(4, SDL_GetNumJoystickHats(joy));
    for (int h = 0; h < nh; ++h)
    {
        outState->hats[h] = SDL_GetJoystickHat(joy, h);
    }

    if (mapped && SDL_IsGamepad(id))
    {
        if (SDL_Gamepad* pad = SDL_OpenGamepad(id))
        {
            mapped->connected = 1;
            for (int axis = 0; axis < SDL_GAMEPAD_AXIS_COUNT && axis < 8; ++axis)
                mapped->axes[axis] = SDL_GetGamepadAxis(pad, static_cast<SDL_GamepadAxis>(axis));
            for (int button = 0; button < SDL_GAMEPAD_BUTTON_COUNT && button < 32; ++button)
                if (SDL_GetGamepadButton(pad, static_cast<SDL_GamepadButton>(button)))
                    mapped->buttonsMask |= (1u << button);
            SDL_CloseGamepad(pad);
        }
    }
    SDL_CloseJoystick(joy);
    return 1;
}

OSMIUM_API int32_t Osmium_PollGamepadState(int32_t joystickIndex, OsmiumGamepadLiveState* outState)
{
    SDL_PumpEvents();
    int count = 0;
    SDL_JoystickID* ids = SDL_GetJoysticks(&count);
    const SDL_JoystickID id = ids && joystickIndex >= 0 && joystickIndex < count ? ids[joystickIndex] : 0;
    SDL_free(ids);
    return PollJoystickForId(id, outState, nullptr);
}

OSMIUM_API int32_t Osmium_PollGamepadForId(int32_t instanceId, OsmiumGamepadLiveState* raw, OsmiumGamepadLiveState* mapped)
{
    SDL_PumpEvents();
    return PollJoystickForId(static_cast<SDL_JoystickID>(instanceId), raw, mapped);
}

OSMIUM_API int32_t Osmium_GetGamepadMappingForId(int32_t instanceId, char* output, int32_t capacity)
{
    if (!output || capacity < 2) return 0;
    output[0] = 0;
    char* mapping = SDL_GetGamepadMappingForID(static_cast<SDL_JoystickID>(instanceId));
    if (!mapping) return 0;
    const size_t length = SDL_strlen(mapping);
    const bool fits = length < static_cast<size_t>(capacity);
    if (fits) SDL_memcpy(output, mapping, length + 1);
    SDL_free(mapping);
    return fits ? static_cast<int32_t>(length) : 0;
}

OSMIUM_API int32_t Osmium_AddGamepadMapping(const char* mappingString)
{
    if (!mappingString || !*mappingString) return 0;
    return SDL_AddGamepadMapping(mappingString) >= 0 ? 1 : 0;
}

OSMIUM_API int32_t Osmium_CreateSessionTransport(
    const char* stunHost, uint16_t stunPort, int32_t interfaceOnly, int32_t enableIPv6Direct,
    void** outTransport, char* outLocalCandidatesJson, int32_t jsonBufLen)
{
    return Osmium_CreateSessionTransportWithPolicy(stunHost, stunPort, interfaceOnly, enableIPv6Direct,
                                                    0, outTransport, outLocalCandidatesJson, jsonBufLen);
}

OSMIUM_API int32_t Osmium_CreateSessionTransportWithPolicy(
    const char* stunHost, uint16_t stunPort, int32_t interfaceOnly, int32_t enableIPv6Direct,
    int32_t bypassLocalProxy, void** outTransport, char* outLocalCandidatesJson, int32_t jsonBufLen)
{
    if (!outTransport) return 0;
    *outTransport = nullptr;
    auto transport = std::make_unique<OsmiumTransport>(enableIPv6Direct == 1, bypassLocalProxy == 1);
    std::string candidates = "[]";
    if ((interfaceOnly || stunHost || stunPort) &&
        !transport->InitializeAndProbeStun(stunHost, stunPort, candidates, !interfaceOnly)) return 0;
    CopyStringSafe(outLocalCandidatesJson, static_cast<size_t>(jsonBufLen), candidates);
    *outTransport = transport.release();
    return 1;
}

OSMIUM_API int32_t Osmium_CreateTransport(
    const char* stunHost, uint16_t stunPort, void** outTransport, char* outLocalCandidatesJson, int32_t jsonBufLen)
{
    return Osmium_CreateSessionTransport(stunHost, stunPort, 0, 0, outTransport, outLocalCandidatesJson, jsonBufLen);
}

OSMIUM_API int32_t Osmium_CreateLocalTransport(void** outTransport, char* outLocalCandidatesJson, int32_t jsonBufLen)
{
    return Osmium_CreateSessionTransport(nullptr, 0, 1, 0, outTransport, outLocalCandidatesJson, jsonBufLen);
}

OSMIUM_API int32_t Osmium_CreateLanTransport(uint32_t localAddress, void** outTransport, uint16_t* outPort)
{
    if (!outTransport || !outPort) return 0;
    *outTransport = nullptr;
    auto transport = std::make_unique<OsmiumTransport>();
    if (!transport->InitializeLan(localAddress, *outPort)) return 0;
    *outTransport = transport.release();
    return 1;
}

OSMIUM_API int32_t Osmium_ConnectLanTransport(
    void* transport, uint32_t peerAddress, uint16_t peerPort, int32_t localRole, const uint8_t* key32,
    int32_t isVirtualLan)
{
    if (!transport || !key32 || (localRole != 1 && localRole != 2)) return 0;
    auto role = localRole == 2 ? proto::PeerRole::Host : proto::PeerRole::Client;
    return static_cast<OsmiumTransport*>(transport)->ConnectLanPeer(
        peerAddress, peerPort, role, key32, isVirtualLan != 0) ? 1 : 0;
}

OSMIUM_API int32_t Osmium_ResolveRelayProbeIpv4Route(
    uint32_t destination, uint32_t* outInterfaceIndex, uint32_t* outSource)
{
    return outInterfaceIndex && outSource &&
        OsmiumTransport::ResolveRelayProbeIpv4Route(destination, *outInterfaceIndex, *outSource) ? 1 : 0;
}

OSMIUM_API void Osmium_SetNatPunchConservative(int32_t enabled)
{
    osmium::natpunch::SetConservativePunchMode(enabled != 0);
}

OSMIUM_API void Osmium_SetAdvancedTuning(const OsmiumAdvancedTuning* tuning)
{
    auto& state = osmium::GetAdvancedTuning();
    if (!tuning)
    {
        state.kcpIntervalMs.store(10, std::memory_order_relaxed);
        state.kcpMinRtoMs.store(20, std::memory_order_relaxed);
        state.kcpWndSize.store(128, std::memory_order_relaxed);
        state.swapChainBufferCount.store(2, std::memory_order_relaxed);
        state.presentSyncMode.store(0, std::memory_order_relaxed);
        state.swDecodeThreads.store(4, std::memory_order_relaxed);
        state.hostGpuZeroCopyEncode.store(1, std::memory_order_relaxed);
        state.hostFecMode.store(0, std::memory_order_relaxed);
        state.hostCaptureMode.store(0, std::memory_order_relaxed);
        return;
    }

    state.kcpIntervalMs.store(std::clamp(tuning->kcpIntervalMs, 5, 40), std::memory_order_relaxed);
    state.kcpMinRtoMs.store(std::clamp(tuning->kcpMinRtoMs, 10, 100), std::memory_order_relaxed);
    state.kcpWndSize.store(std::clamp(tuning->kcpWndSize, 32, 512), std::memory_order_relaxed);
    state.swapChainBufferCount.store(std::clamp(tuning->swapChainBufferCount, 2, 3), std::memory_order_relaxed);
    state.presentSyncMode.store(std::clamp(tuning->presentSyncMode, 0, 2), std::memory_order_relaxed);
    state.swDecodeThreads.store(std::clamp(tuning->swDecodeThreads, 0, 16), std::memory_order_relaxed);
    state.hostGpuZeroCopyEncode.store(tuning->hostGpuZeroCopyEncode != 0 ? 1 : 0, std::memory_order_relaxed);
    state.hostFecMode.store(std::clamp(tuning->hostFecMode, 0, 1), std::memory_order_relaxed);
    state.hostCaptureMode.store(std::clamp(tuning->hostCaptureMode, 0, 1), std::memory_order_relaxed);
}

OSMIUM_API void Osmium_SetNetworkPreferences(
    int32_t packetSizeOverride, int32_t adapterPolicy, const char* preferredAdapterId)
{
    auto& prefs = osmium::GetNetworkPreferences();
    const int32_t clampedPkt = (packetSizeOverride <= 0)
        ? 0
        : std::clamp<int32_t>(packetSizeOverride, 512, static_cast<int32_t>(osmium::proto::kMaxLanVideoChunkPayload));
    prefs.packetSizeOverride.store(clampedPkt, std::memory_order_relaxed);
    prefs.adapterPolicy.store(std::clamp(adapterPolicy, 0, 2), std::memory_order_relaxed);
    prefs.SetPreferredAdapterId(preferredAdapterId);
}

OSMIUM_API void Osmium_SetDataDirectory(const char* dataDirectoryUtf8)
{
    osmium::GetNetworkPreferences().SetDataDirectory(dataDirectoryUtf8);
}

OSMIUM_API void Osmium_ConfigureTransportP2pUpgrade(
    void* transport, int32_t enabled, const char* stunHost, uint16_t stunPort,
    int32_t initialDelayMs, int32_t intervalMs)
{
    if (!transport) return;
    auto* t = static_cast<OsmiumTransport*>(transport);
    const int32_t initMs = initialDelayMs > 0 ? initialDelayMs : 38000;
    const int32_t ivMs = intervalMs > 0 ? intervalMs : 45000;
    t->ConfigureP2pUpgrade(enabled, stunHost, stunPort, initMs, ivMs);
}

OSMIUM_API int32_t Osmium_GetTransportRoute(void* transport)
{
    if (!transport) return 0;
    return static_cast<OsmiumTransport*>(transport)->GetTransportRoute();
}

OSMIUM_API int32_t Osmium_GetTransportLossSample(void* transport)
{
    return transport ? static_cast<OsmiumTransport*>(transport)->GetCongestionFeedbackLossX100() : -1;
}

OSMIUM_API void Osmium_EnableVideoRecovery(void* transport)
{
    if (transport) static_cast<OsmiumTransport*>(transport)->EnableVideoRecovery();
}

OSMIUM_API void Osmium_SetAutomaticRelayFallback(void* transport, int32_t enabled)
{
    if (transport) static_cast<OsmiumTransport*>(transport)->SetAutomaticRelayFallback(enabled != 0);
}

OSMIUM_API int32_t Osmium_SetTransportRelayPreference(void* transport, int32_t enabled)
{
    // 3 leaves the relay and clears earlier direct-upgrade declines on both ends.
    constexpr int32_t resumeDirectPreference = 3;
    if (!transport) return 0;
    auto* t = static_cast<OsmiumTransport*>(transport);
    if (enabled == resumeDirectPreference) return t->SetRelayPreference(false, true);
    return t->SetRelayPreference(enabled != 0);
}

OSMIUM_API int32_t Osmium_GetDirectRecoveryState(void* transport)
{
    return transport ? static_cast<OsmiumTransport*>(transport)->GetDirectRecoveryState() : 0;
}

OSMIUM_API void Osmium_ConfigureMainlandP2p(void* transport, int32_t hint)
{
    if (transport) static_cast<OsmiumTransport*>(transport)->ConfigureMainlandP2p(hint);
}

OSMIUM_API void Osmium_SetTransportPunchHint(
    void* transport, int32_t punchDelayMs, int32_t samePublicNetwork)
{
    if (!transport) return;
    static_cast<OsmiumTransport*>(transport)->SetPunchHint(punchDelayMs, samePublicNetwork != 0);
}

OSMIUM_API void Osmium_CancelDirectProbe(void* transport)
{
    if (transport) static_cast<OsmiumTransport*>(transport)->CancelDirectProbe();
}

OSMIUM_API void Osmium_CloseTransport(void* transport)
{
    if (!transport) return;
    static_cast<OsmiumTransport*>(transport)->Close();
}

OSMIUM_API void Osmium_DestroyTransport(void* transport)
{
    if (!transport) return;
    auto* t = static_cast<OsmiumTransport*>(transport);
    t->Close();
    delete t;
}

OSMIUM_API int32_t Osmium_ConnectPeerP2P(
    void* transport,
    const uint8_t* sessionToken16,
    int32_t localRole,
    const char* peerCandidatesJson,
    int32_t punchTimeoutMs,
    int32_t* outTransportRoute,
    char* outActiveEndpoint,
    int32_t endpointBufLen)
{
    if (!transport || !sessionToken16) return 0;
    auto* t = static_cast<OsmiumTransport*>(transport);
    int32_t route = 0;
    std::string ep;
    auto role = (localRole == 2) ? proto::PeerRole::Host : proto::PeerRole::Client;
    if (!t->ConnectPeer(sessionToken16, role, peerCandidatesJson, punchTimeoutMs, route, ep))
    {
        return 0;
    }
    if (outTransportRoute) *outTransportRoute = route;
    CopyStringSafe(outActiveEndpoint, static_cast<size_t>(endpointBufLen), ep);
    return 1;
}

OSMIUM_API int32_t Osmium_EnableTransportRelay(
    void* transport,
    const uint8_t* sessionToken16,
    int32_t localRole,
    OsmiumRelaySendCallback onSendRelay,
    const char* relayEndpointLabel)
{
    if (!transport || !sessionToken16 || !onSendRelay) return 0;
    auto* t = static_cast<OsmiumTransport*>(transport);
    auto role = (localRole == 2) ? proto::PeerRole::Host : proto::PeerRole::Client;
    return t->EnableRelay(
               sessionToken16,
               role,
               [onSendRelay](const uint8_t* data, size_t len, int32_t dropGroupId) -> int
               {
                   return onSendRelay(data, static_cast<int32_t>(len), dropGroupId);
               },
               relayEndpointLabel)
               ? 1
               : 0;
}

OSMIUM_API int32_t Osmium_PushTransportRelayPacket(
    void* transport,
    const uint8_t* data,
    int32_t length)
{
    if (!transport || !data || length <= 0) return 0;
    return static_cast<OsmiumTransport*>(transport)->PushRelayPacket(data, static_cast<size_t>(length)) ? 1 : 0;
}

OSMIUM_API int32_t Osmium_PushTransportRelayBatch(
    void* transport,
    const uint8_t* batchData,
    int32_t batchLength)
{
    if (!transport || !batchData || batchLength <= 0) return 0;
    return static_cast<OsmiumTransport*>(transport)->PushRelayBatch(batchData, static_cast<size_t>(batchLength))
               ? 1
               : 0;
}

OSMIUM_API int32_t Osmium_SetTransportKey(void* transport, const uint8_t* aesKey32)
{
    if (!transport || !aesKey32) return 0;
    return static_cast<OsmiumTransport*>(transport)->SetSessionKey(aesKey32) ? 1 : 0;
}

OSMIUM_API int32_t Osmium_SetTransportEncryption(void* transport, int32_t enableEncryption)
{
    if (!transport) return 0;
    static_cast<OsmiumTransport*>(transport)->SetEncryptionEnabled(enableEncryption != 0);
    return 1;
}

OSMIUM_API int32_t Osmium_SetTransportKcpEnabled(void* transport, int32_t enableKcp)
{
    if (!transport) return 0;
    static_cast<OsmiumTransport*>(transport)->SetKcpEnabled(enableKcp != 0);
    return 1;
}

OSMIUM_API int32_t Osmium_TransportGetKcpWaitSnd(void* transport)
{
    if (!transport) return 0;
    return static_cast<OsmiumTransport*>(transport)->GetAuxKcpWaitSnd();
}

OSMIUM_API int32_t Osmium_TransportSendPacket(
    void* transport,
    uint8_t packetType,
    const uint8_t* payload,
    int32_t payloadLen)
{
    if (!transport || payloadLen < 0 || payloadLen > 128 * 1024) return 0;
    if (payloadLen > 0 && !payload) return 0;
    auto* t = static_cast<OsmiumTransport*>(transport);
    std::vector<uint8_t> buf(sizeof(proto::AppPacketHeader) + static_cast<size_t>(payloadLen));
    buf[0] = packetType;
    buf[1] = 0;
    buf[2] = 0;
    buf[3] = 0;
    if (payloadLen > 0)
    {
        memcpy(buf.data() + sizeof(proto::AppPacketHeader), payload, static_cast<size_t>(payloadLen));
    }
    return t->SendEncrypted(static_cast<proto::AppPacketType>(packetType), buf.data(), buf.size()) ? 1 : 0;
}

OSMIUM_API int32_t Osmium_TransportReceivePacket(
    void* transport,
    uint8_t* outPacketType,
    uint8_t* outPayload,
    int32_t maxPayloadLen,
    int32_t timeoutMs,
    int32_t* outPayloadLen)
{
    if (!transport) return -1;
    auto* t = static_cast<OsmiumTransport*>(transport);
    std::vector<uint8_t> plain;
    const int n = t->ReceiveEncrypted(plain, timeoutMs);
    if (n <= 0) return n;
    if (plain.size() < sizeof(proto::AppPacketHeader)) return 0;
    const size_t bodyLen = plain.size() - sizeof(proto::AppPacketHeader);
    if (outPacketType) *outPacketType = plain[0];
    if (outPayloadLen) *outPayloadLen = static_cast<int32_t>(bodyLen);
    if (bodyLen > 0)
    {
        if (!outPayload || static_cast<int32_t>(bodyLen) > maxPayloadLen) return -2;
        memcpy(outPayload, plain.data() + sizeof(proto::AppPacketHeader), bodyLen);
    }
    return 1;
}

OSMIUM_API int32_t Osmium_AuthenticateClient(
    void* transport,
    const uint8_t* authTag32,
    const OsmiumClientConfig* requestedProfile,
    int32_t timeoutMs)
{
    if (!transport || !authTag32) return 0;
    auto* t = static_cast<OsmiumTransport*>(transport);

    proto::AuthRequestPayload req{};
    req.hdr.flags = kWindowsPeerCaps;
    memcpy(req.authTag, authTag32, 32);
    if (requestedProfile)
    {
        req.desiredWidth = requestedProfile->targetWidth;
        req.desiredHeight = requestedProfile->targetHeight;
        req.desiredFps = requestedProfile->fps;
        req.desiredBitrateKbps = requestedProfile->bitrateKbps;
        req.codecPreference = requestedProfile->codecPreference;
        req.enableHdr = requestedProfile->enableHdr;
    }

    const uint64_t deadline = NowMillis() + static_cast<uint64_t>(std::max(1000, timeoutMs));
    uint64_t lastSend = 0;
    int sendCount = 0;
    std::vector<uint8_t> plain;

    while (NowMillis() < deadline)
    {
        uint64_t now = NowMillis();
        const uint64_t retryInterval = (sendCount < 5) ? 35ULL : 80ULL;
        if (lastSend == 0 || now - lastSend >= retryInterval)
        {
            lastSend = now;
            sendCount++;
            t->SendEncrypted(proto::AppPacketType::AuthRequest, &req, sizeof(req));
        }

        int r = t->ReceiveEncrypted(plain, 25);
        if (r > 0 && plain.size() >= sizeof(proto::AuthResponsePayload) &&
            static_cast<proto::AppPacketType>(plain[0]) == proto::AppPacketType::AuthResponse)
        {
            const auto* resp = reinterpret_cast<const proto::AuthResponsePayload*>(plain.data());
            if (resp->accepted)
            {
                t->SetPeerCaps(resp->hdr.flags);
                return 1;
            }
            OSM_LOG_WARN("Host rejected access code: %s", resp->message);
            return -1;
        }
    }

    return 0;
}

OSMIUM_API int32_t Osmium_WaitClientAuthHost(
    void* transport,
    const uint8_t* expectedTempTag32,
    const uint8_t* expectedFixedTag32,
    int32_t hasFixedCode,
    int32_t timeoutMs,
    OsmiumClientConfig* outNegotiatedProfile)
{
    if (!transport || !expectedTempTag32) return 0;
    auto* t = static_cast<OsmiumTransport*>(transport);

    const uint64_t deadline = NowMillis() + static_cast<uint64_t>(std::max(1000, timeoutMs));
    std::vector<uint8_t> plain;

    auto constantTimeEq = [](const uint8_t* a, const uint8_t* b)
    {
        uint8_t diff = 0;
        for (int i = 0; i < 32; ++i) diff |= (a[i] ^ b[i]);
        return diff == 0;
    };

    while (NowMillis() < deadline)
    {
        int r = t->ReceiveEncrypted(plain, 25);
        if (r < 0) return 0;
        if (r > 0 && plain.size() >= sizeof(proto::AuthRequestPayload) &&
            static_cast<proto::AppPacketType>(plain[0]) == proto::AppPacketType::AuthRequest)
        {
            const auto* req = reinterpret_cast<const proto::AuthRequestPayload*>(plain.data());

            bool matched = constantTimeEq(req->authTag, expectedTempTag32) ||
                (hasFixedCode && expectedFixedTag32 && constantTimeEq(req->authTag, expectedFixedTag32));

            proto::AuthResponsePayload resp{};
            if (matched)
            {
                t->SetPeerCaps(req->hdr.flags);
                resp.hdr.flags = kWindowsPeerCaps;
                resp.accepted = 1;
                resp.errorCode = 0;
                CopyStringSafe(resp.message, sizeof(resp.message), "Authenticated");
                const bool isRelay = (t->GetTransportRoute() == static_cast<int32_t>(TransportRoute::CloudRelay));
                const int sendCount = isRelay ? 1 : 2;
                for (int i = 0; i < sendCount; ++i)
                {
                    if (i > 0) Sleep(2);
                    t->SendEncrypted(proto::AppPacketType::AuthResponse, &resp, sizeof(resp));
                }
                if (outNegotiatedProfile)
                {
                    memset(outNegotiatedProfile, 0, sizeof(*outNegotiatedProfile));
                    outNegotiatedProfile->targetWidth = req->desiredWidth;
                    outNegotiatedProfile->targetHeight = req->desiredHeight;
                    outNegotiatedProfile->fps = req->desiredFps;
                    outNegotiatedProfile->bitrateKbps = req->desiredBitrateKbps;
                    outNegotiatedProfile->codecPreference = req->codecPreference;
                    outNegotiatedProfile->enableHdr = req->enableHdr;
                }
                return 1;
            }
            else
            {
                resp.accepted = 0;
                resp.errorCode = 403;
                CopyStringSafe(resp.message, sizeof(resp.message), "Invalid remote access code");
                t->SendEncrypted(proto::AppPacketType::AuthResponse, &resp, sizeof(resp));
                return -1;
            }
        }
    }

    return 0;
}

static int32_t StartHostSessionImpl(
    bool mirror,
    void* transport,
    const OsmiumHostConfig* config,
    const OsmiumClientConfig* negotiatedClientProfile,
    const OsmiumHostCallbacks* callbacks,
    void** outHostHandle)
{
    if (!transport || !config || !outHostHandle) return 0;

    auto* ctx = new HostSessionContext();
    ctx->transport = static_cast<OsmiumTransport*>(transport);
    ctx->clientSupportsFec.store((ctx->transport->GetPeerCaps() & proto::kPeerCapVideoFec) != 0);
    ctx->config = *config;
    if (config->preferredEncoderGpuId)
    {
        ctx->preferredEncoderGpuId = config->preferredEncoderGpuId;
    }
    ctx->config.preferredEncoderGpuId = nullptr;
    ctx->injector.SetEnabled(ctx->config.allowInputControl != 0);
    ctx->isExtendedDisplay = (config->isExtendedDisplay != 0);
    if (config->targetDisplayDeviceName && config->targetDisplayDeviceName[0] != '\0')
    {
        int wlen = MultiByteToWideChar(CP_UTF8, 0, config->targetDisplayDeviceName, -1, nullptr, 0);
        if (wlen > 1)
        {
            ctx->targetDisplayDeviceName.resize(static_cast<size_t>(wlen - 1));
            MultiByteToWideChar(CP_UTF8, 0, config->targetDisplayDeviceName, -1, ctx->targetDisplayDeviceName.data(), wlen);
        }
    }
    ctx->config.targetDisplayDeviceName = nullptr;
    if (!ctx->isExtendedDisplay) ctx->sessionDisplayName = ctx->targetDisplayDeviceName;
    if (ctx->isExtendedDisplay)
    {
        ctx->config.allowRemoteDriverMgmt = 0;
        ctx->config.captureAudio = OSMIUM_HOST_AUDIO_DISABLED;
    }
    if (negotiatedClientProfile)
    {
        ctx->clientProfile = *negotiatedClientProfile;
        ctx->clientProfile.windowTitle = nullptr;
        ctx->clientProfile.localMicDeviceId = nullptr;
        ctx->clientProfile.preferredDecoderGpuId = nullptr;
    }
    if (callbacks) ctx->callbacks = *callbacks;

    const auto& profile = ctx->clientProfile;
    ctx->activeDisplayIndex = ctx->config.displayIndex;
    ctx->allowMirroring = mirror && ctx->config.allowInputControl && !ctx->isExtendedDisplay &&
        ctx->targetDisplayDeviceName.empty() && ctx->transport->IsEncryptionEnabled();
    ctx->requestedVideoSettings = {
        profile.targetWidth, profile.targetHeight, profile.fps, profile.bitrateKbps,
        profile.enableHdr != 0, profile.enableYuv444 != 0
    };
    ctx->videoSettings = ApplyHostVideoLimits(ctx->config, ctx->requestedVideoSettings,
                                             ctx->transport->GetTransportRoute());
    ctx->mouseMode = profile.mouseMode;
    ctx->hideHostCursorInHostMode = (ctx->mouseMode != 1);
    ctx->sessionLocked = HostSystemAgent::IsSessionLocked();
    ctx->secureDesktopActive = HostSystemAgent::IsInputDesktopSecure();

    ctx->sysActionThread = std::thread(HostSysActionLoop, ctx);
    ctx->statusThread = std::thread(HostStatusLoop, ctx);
    ctx->videoThread = std::thread([ctx]
    {
        const HRESULT apartment = RoInitialize(RO_INIT_MULTITHREADED);
        HostVideoLoop(ctx);
        ctx->capture.Shutdown();
        if (SUCCEEDED(apartment)) RoUninitialize();
    });
    ctx->recvThread = std::thread(HostRecvLoop, ctx);

    *outHostHandle = ctx;
    return 1;
}

OSMIUM_API int32_t Osmium_StartHostSession(void* transport, const OsmiumHostConfig* config,
    const OsmiumClientConfig* profile, const OsmiumHostCallbacks* callbacks, void** outHostHandle)
{
    return StartHostSessionImpl(false, transport, config, profile, callbacks, outHostHandle);
}

OSMIUM_API int32_t Osmium_StartMirroredHostSession(void* transport, const OsmiumHostConfig* config,
    const OsmiumClientConfig* profile, const OsmiumHostCallbacks* callbacks, void** outHostHandle)
{
    return StartHostSessionImpl(true, transport, config, profile, callbacks, outHostHandle);
}

OSMIUM_API int32_t Osmium_AttachHostAudioTransport(void* hostHandle, void* audioTransport)
{
    if (!hostHandle || !audioTransport) return 0;
    auto* ctx = static_cast<HostSessionContext*>(hostHandle);
    auto* at = static_cast<OsmiumTransport*>(audioTransport);
    std::lock_guard<std::mutex> lock(ctx->audioAttachMutex);
    if (ctx->stopFlag.load(std::memory_order_acquire)) return 0;

    OsmiumTransport* prev = ctx->audioTransport.exchange(nullptr, std::memory_order_acq_rel);
    if (prev && prev != at)
    {
        prev->Close();
    }
    if (ctx->audioRecvThread.joinable())
    {
        if (ctx->audioRecvThread.get_id() == std::this_thread::get_id()) ctx->audioRecvThread.detach();
        else ctx->audioRecvThread.join();
    }

    at->SetKcpEnabled(false);
    ctx->audioTransport.store(at, std::memory_order_release);
    ctx->audioRecvThread = std::thread(HostAudioRecvLoop, ctx, at);
    OSM_LOG_INFO("Host independent audio transport attached (route=%d)", at->GetTransportRoute());
    return 1;
}

static void StopHostSessionImpl(void* hostHandle, bool videoStalled)
{
    if (!hostHandle) return;
    auto* ctx = static_cast<HostSessionContext*>(hostHandle);
    try
    {
        ctx->stopFlag.store(true, std::memory_order_release);
        ctx->sysActionCv.notify_all();
        ctx->statusCv.notify_all();


        ctx->textFocus.RequestStop();
        ctx->audio.RequestStop();

        {
            std::lock_guard<std::mutex> lock(ctx->audioAttachMutex);
            OsmiumTransport* at = ctx->audioTransport.exchange(nullptr, std::memory_order_acq_rel);
            if (at)
            {
                proto::AppPacketHeader bye{};
                at->SendEncrypted(proto::AppPacketType::Disconnect, &bye, sizeof(bye));
                at->Close();
            }
        }

        if (ctx->transport)
        {
            std::string fatalReason;
            if (videoStalled) fatalReason = "HOST_VIDEO_STALLED";
            else
            {
                std::lock_guard<std::mutex> lock(ctx->cfgMutex);
                fatalReason = ctx->fatalEndReason;
            }
            const size_t reasonLen = std::min<size_t>(fatalReason.size(), 256);
            std::vector<uint8_t> byePkt(sizeof(proto::AppPacketHeader) + reasonLen, 0);
            if (reasonLen > 0)
            {
                memcpy(byePkt.data() + sizeof(proto::AppPacketHeader), fatalReason.data(), reasonLen);
            }
            for (int i = 0; i < 4; ++i)
            {
                ctx->transport->SendEncrypted(proto::AppPacketType::Disconnect, byePkt.data(), byePkt.size());
                if (i < 3) Sleep(3);
            }
            ctx->transport->Close();
        }

        auto safeJoin = [](std::thread& t)
        {
            if (!t.joinable()) return;
            try
            {
                if (t.get_id() == std::this_thread::get_id()) t.detach();
                else t.join();
            }
            catch (const std::exception& ex)
            {
                OSM_LOG_WARN("Osmium_StopHostSession thread join warning: %s", ex.what());
            }
            catch (...)
            {
            }
        };

        const bool videoStalled = ctx->videoThread.joinable() &&
            ctx->videoThread.get_id() != std::this_thread::get_id() &&
            WaitForSingleObject(ctx->videoThread.native_handle(), 3000) == WAIT_TIMEOUT;
        const bool qsvStalled = videoStalled && ctx->Encoder().IsUsingQsv();
        if (qsvStalled) ++g_StalledQsvStops;
        if (videoStalled)
        {
            CheckHostVideoProgress(ctx, NowMillis(), true);
            OSM_LOG_WARN("Host video thread still stopping after 3000ms (QSV in use=%d)", qsvStalled ? 1 : 0);
        }
        safeJoin(ctx->videoThread);
        if (videoStalled) OSM_LOG_INFO("Host video thread finished delayed cleanup");
        if (qsvStalled) --g_StalledQsvStops;
        safeJoin(ctx->recvThread);
        {
            std::lock_guard<std::mutex> lock(ctx->audioAttachMutex);
            safeJoin(ctx->audioRecvThread);
        }
        safeJoin(ctx->statusThread);
        safeJoin(ctx->sysActionThread);
        SecureZeroMemory(&ctx->pendingLockPin, sizeof(ctx->pendingLockPin));

        if (ctx->sessionVirtualDisplay)
            VirtualDisplayManager::Instance().UnplugDisplay(ctx->sessionVirtualDisplay->info.slotId);

        ctx->textFocus.Stop();
        ctx->audio.Stop();
        delete ctx;
    }
    catch (const std::exception& ex)
    {
        OSM_LOG_ERROR("Osmium_StopHostSession caught exception: %s", ex.what());
    }
    catch (...)
    {
        OSM_LOG_ERROR("Osmium_StopHostSession caught unknown exception");
    }
}

OSMIUM_API void Osmium_StopHostSession(void* hostHandle)
{
    StopHostSessionImpl(hostHandle, false);
}

OSMIUM_API void Osmium_StopStalledHostSession(void* hostHandle)
{
    StopHostSessionImpl(hostHandle, true);
}

OSMIUM_API void Osmium_HostSetFixedFrameRate(void* hostHandle, int32_t enabled)
{
    if (!hostHandle) return;
    auto* ctx = static_cast<HostSessionContext*>(hostHandle);
    ctx->fixedFrameRate.store(enabled != 0, std::memory_order_relaxed);
}

OSMIUM_API void Osmium_HostConfigureInputDrivers(void* hostHandle, OsmiumHidMaestroCallback callback)
{
    if (!hostHandle) return;
    auto* ctx = static_cast<HostSessionContext*>(hostHandle);
    {
        std::lock_guard lock(ctx->cfgMutex);
        if (ctx->stopFlag || ctx->inputSelection.allowed || !ctx->config.allowInputControl ||
            ctx->isExtendedDisplay || !ctx->transport || !ctx->transport->IsEncryptionEnabled()) return;
        ctx->inputSelection.allowed = true;
        ctx->injector.SetHidMaestroCallback(callback);
        SelectInputBackendLocked(ctx, proto::InputBackend::UserMode);
    }
    NotifyHostStatusDirty(ctx);
}

OSMIUM_API void Osmium_HostSetVirtualKeyboardPermission(void* hostHandle, int32_t allowed)
{
    if (!hostHandle) return;
    auto* ctx = static_cast<HostSessionContext*>(hostHandle);
    {
        std::lock_guard lock(ctx->cfgMutex);
        ctx->inputSelection.allowed = allowed && ctx->config.allowInputControl && !ctx->isExtendedDisplay &&
            ctx->transport && ctx->transport->IsEncryptionEnabled();
        if (!ctx->inputSelection.allowed) SelectInputBackendLocked(ctx, proto::InputBackend::UserMode);
    }
    NotifyHostStatusDirty(ctx);
}

OSMIUM_API void Osmium_HostAllowPrivacyScreen(void* hostHandle, const wchar_t* wallpaperPath)
{
    if (!hostHandle || !HostPrivacyScreen::IsSupported()) return;
    auto* ctx = static_cast<HostSessionContext*>(hostHandle);
    if (!ctx->config.allowInputControl) return;
    {
        std::lock_guard<std::mutex> lock(ctx->cfgMutex);
        ctx->privacyWallpaperPath = wallpaperPath ? wallpaperPath : L"";
    }
    ctx->allowPrivacyScreen.store(true);
    NotifyHostStatusDirty(ctx);
}

OSMIUM_API void Osmium_HostSetSessionVirtualDisplayPermission(void* hostHandle, int32_t allowed)
{
    if (!hostHandle) return;
    auto* ctx = static_cast<HostSessionContext*>(hostHandle);
    {
        std::lock_guard<std::mutex> lock(ctx->cfgMutex);
        if (!allowed) ctx->allowMirroring = false;
        const bool authorized = ctx->config.allowInputControl &&
            !ctx->isExtendedDisplay && ctx->transport->IsEncryptionEnabled() &&
            (ctx->transport->GetPeerCaps() & proto::kPeerCapSystemDisplaySettings) != 0;
        ctx->allowSessionVirtualDisplay = authorized && (allowed & 1) && !ctx->allowMirroring;
        ctx->allowSuperScreen = authorized && (allowed & 2);
        if (ctx->sessionVirtualDisplay && !(IsSuperScreen(ctx) ? ctx->allowSuperScreen : ctx->allowSessionVirtualDisplay))
            ctx->virtualDisplayWork.store(true, std::memory_order_release);
    }
    NotifyHostStatusDirty(ctx);
}

OSMIUM_API void Osmium_LocalConsent(int32_t begin)
{
    if (begin) LocalConsent::Enter();
    else LocalConsent::Leave();
}

OSMIUM_API int32_t Osmium_HostSendAuxData(void* hostHandle, const uint8_t* data, int32_t length)
{
    if (!hostHandle || !data || length <= 0 ||
        static_cast<size_t>(length) > proto::kMaxAuxDataPayload)
    {
        return 0;
    }

    auto* ctx = static_cast<HostSessionContext*>(hostHandle);
    if (!ctx->transport || ctx->stopFlag.load(std::memory_order_acquire))
    {
        return 0;
    }

    uint8_t pkt[sizeof(proto::AppPacketHeader) + proto::kMaxAuxDataPayload];
    memset(pkt, 0, sizeof(proto::AppPacketHeader));
    memcpy(pkt + sizeof(proto::AppPacketHeader), data, static_cast<size_t>(length));
    return ctx->transport->SendEncrypted(
               proto::AppPacketType::AuxData,
               pkt,
               sizeof(proto::AppPacketHeader) + static_cast<size_t>(length))
               ? 1
               : 0;
}

static int32_t StartEmbeddedClient(
    bool viewOnly,
    void* transport,
    void* swapChainPanelIUnknown,
    int32_t initialWidth,
    int32_t initialHeight,
    float dpiScale,
    const OsmiumClientConfig* config,
    const OsmiumClientCallbacks* callbacks,
    void** outClientHandle)
{
    if (!transport || !swapChainPanelIUnknown || !config || !outClientHandle) return 0;

    auto* ctx = new EmbeddedClientContext(viewOnly);
    ctx->transport = static_cast<OsmiumTransport*>(transport);
    ctx->config = *config;
    if (config->preferredDecoderGpuId)
    {
        ctx->preferredDecoderGpuId = config->preferredDecoderGpuId;
    }
    ctx->config.windowTitle = nullptr;
    ctx->config.localMicDeviceId = nullptr;
    ctx->config.preferredDecoderGpuId = nullptr;
    if (callbacks) ctx->callbacks = *callbacks;
    ctx->requestedMouseMode.store(config->mouseMode);
    ctx->mouseMode.store(config->mouseMode);
    ctx->enableHdr.store(0);
    ctx->enableYuv444.store(config->enableYuv444);

    if (!ctx->decoder.InitializeCompositionRenderer(
        static_cast<IUnknown*>(swapChainPanelIUnknown),
        initialWidth, initialHeight, dpiScale,
        config->enableVsync != 0,
        config->decoderPreference,
        config->enableHdr != 0,
        ctx->preferredDecoderGpuId))
    {
        delete ctx;
        return 0;
    }

    ctx->decoder.SetOverlayVisible(config->showPerformanceOverlay != 0);


    ctx->callbackThread = std::thread(EmbeddedClientCallbackLoop, ctx);
    ctx->recvThread = std::thread(EmbeddedClientRecvLoop, ctx);
    ctx->renderThread = std::thread(EmbeddedClientRenderLoop, ctx);
    if (!viewOnly) ctx->keyboardThread = std::thread(EmbeddedClientKeyboardLoop, ctx);

    {
        proto::ControlVideoParamsPayload vp{};
        vp.targetWidth = config->targetWidth;
        vp.targetHeight = config->targetHeight;
        vp.fps = config->fps;
        vp.bitrateKbps = config->bitrateKbps;
        vp.enableHdr = config->enableHdr;
        vp.enableYuv444 = config->enableYuv444;
        SendMustExecuteAction(ctx, proto::AppPacketType::ControlVideoParams, &vp, sizeof(vp));

        proto::ControlMouseModePayload mp{};
        mp.mouseMode = config->mouseMode;
        mp.hideHostCursor = (config->mouseMode != 1) ? 1 : 0;
        SendMustExecuteAction(ctx, proto::AppPacketType::ControlMouseMode, &mp, sizeof(mp));
    }

    ctx->audioPlayer.Initialize();

    int count = 0;
    SDL_JoystickID* ids = viewOnly ? nullptr : SDL_GetJoysticks(&count);
    if (ids)
    {
        int slot = 0;
        for (int i = 0; i < count && slot < 4; ++i)
        {
            if (SDL_IsGamepad(ids[i]))
            {
                ctx->gamepads[slot] = SDL_OpenGamepad(ids[i]);
                ctx->gamepadIds[slot] = ids[i];
                if (ctx->gamepads[slot]) slot++;
                if (!config->multiController) break;
            }
        }
        SDL_free(ids);
    }

    *outClientHandle = ctx;
    return 1;
}

OSMIUM_API int32_t Osmium_StartClientEmbedded(
    void* transport, void* swapChainPanelIUnknown, int32_t initialWidth, int32_t initialHeight, float dpiScale,
    const OsmiumClientConfig* config, const OsmiumClientCallbacks* callbacks, void** outClientHandle)
{
    return StartEmbeddedClient(false, transport, swapChainPanelIUnknown, initialWidth, initialHeight, dpiScale,
                               config, callbacks, outClientHandle);
}

OSMIUM_API int32_t Osmium_StartViewerEmbedded(
    void* transport, void* swapChainPanelIUnknown, int32_t initialWidth, int32_t initialHeight, float dpiScale,
    const OsmiumClientConfig* config, const OsmiumClientCallbacks* callbacks, void** outClientHandle)
{
    return StartEmbeddedClient(true, transport, swapChainPanelIUnknown, initialWidth, initialHeight, dpiScale,
                               config, callbacks, outClientHandle);
}

OSMIUM_API int32_t Osmium_AttachClientAudioTransport(void* clientHandle, void* audioTransport)
{
    if (!clientHandle || !audioTransport) return 0;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    auto* at = static_cast<OsmiumTransport*>(audioTransport);
    std::lock_guard<std::mutex> lock(ctx->audioAttachMutex);
    if (ctx->stopFlag.load(std::memory_order_acquire)) return 0;

    OsmiumTransport* prev = ctx->audioTransport.exchange(nullptr, std::memory_order_acq_rel);
    if (prev && prev != at)
    {
        prev->Close();
    }
    if (ctx->audioRecvThread.joinable())
    {
        if (ctx->audioRecvThread.get_id() == std::this_thread::get_id()) ctx->audioRecvThread.detach();
        else ctx->audioRecvThread.join();
    }

    at->SetKcpEnabled(false);
    ctx->audioTransport.store(at, std::memory_order_release);


    proto::AudioControlPayload ctrl{};
    ctrl.muted = ctx->audioMuted.load(std::memory_order_acquire) ? 1 : 0;
    at->SendEncrypted(proto::AppPacketType::AudioControl, &ctrl, sizeof(ctrl));

    ctx->audioRecvThread = std::thread(EmbeddedClientAudioRecvLoop, ctx, at);
    OSM_LOG_INFO("Client independent audio transport attached (route=%d)", at->GetTransportRoute());
    return 1;
}

OSMIUM_API void Osmium_StopClientEmbedded(void* clientHandle)
{
    if (!clientHandle) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    ctx->stopFlag.store(true, std::memory_order_release);
    ctx->queueCv.notify_all();
    ctx->callbackCv.notify_all();
    ctx->keyboardCv.notify_all();

    UpdateClientMic(ctx);

    {
        std::lock_guard<std::mutex> lock(ctx->audioAttachMutex);
        OsmiumTransport* at = ctx->audioTransport.exchange(nullptr, std::memory_order_acq_rel);
        if (at)
        {
            proto::AppPacketHeader bye{};
            at->SendEncrypted(proto::AppPacketType::Disconnect, &bye, sizeof(bye));
            at->Close();
        }
    }

    if (ctx->transport)
    {
        proto::AppPacketHeader bye{};
        if (ctx->interrupted.load()) bye.flags = recovery::interruptedFlag;
        for (int i = 0; i < 4; ++i)
        {
            ctx->transport->SendEncrypted(proto::AppPacketType::Disconnect, &bye, sizeof(bye));
            if (i < 3) Sleep(3);
        }
        ctx->transport->Close();
    }

    auto curTid = std::this_thread::get_id();
    if (ctx->keyboardThread.joinable()) ctx->keyboardThread.join();
    if (ctx->recvThread.joinable())
    {
        if (ctx->recvThread.get_id() == curTid) ctx->recvThread.detach();
        else ctx->recvThread.join();
    }
    if (ctx->audioRecvThread.joinable())
    {
        if (ctx->audioRecvThread.get_id() == curTid) ctx->audioRecvThread.detach();
        else ctx->audioRecvThread.join();
    }
    if (ctx->renderThread.joinable())
    {
        if (ctx->renderThread.get_id() == curTid) ctx->renderThread.detach();
        else ctx->renderThread.join();
    }
    if (ctx->callbackThread.joinable())
    {
        if (ctx->callbackThread.get_id() == curTid) ctx->callbackThread.detach();
        else ctx->callbackThread.join();
    }

    for (int i = 0; i < 4; ++i)
    {
        if (ctx->gamepads[i])
        {
            SDL_CloseGamepad(ctx->gamepads[i]);
            ctx->gamepads[i] = nullptr;
            ctx->gamepadIds[i] = 0;
        }
    }

    ctx->audioPlayer.Shutdown();
    ctx->decoder.Shutdown();
    delete ctx;
}

OSMIUM_API void Osmium_ClientResize(void* clientHandle, int32_t width, int32_t height, float dpiScale)
{
    if (!clientHandle) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    ctx->decoder.OnWindowResized(width, height, dpiScale);
    ctx->queueCv.notify_all();
}

OSMIUM_API void Osmium_ClientSetDisplayMode(void* clientHandle, int32_t mode)
{
    if (!clientHandle) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    ctx->decoder.SetDisplayMode(mode);
    ctx->queueCv.notify_all();
}

OSMIUM_API void Osmium_ClientSetViewPan(void* clientHandle, float panX, float panY)
{
    if (!clientHandle) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    ctx->decoder.SetViewPan(panX, panY);
    ctx->queueCv.notify_all();
}

OSMIUM_API void Osmium_ClientSetViewRotation(void* clientHandle, int32_t quarterTurns)
{
    if (!clientHandle) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    ctx->decoder.SetViewRotation(quarterTurns);
    ctx->queueCv.notify_all();
}

OSMIUM_API uint32_t Osmium_ClientPresentedFrameId(void* clientHandle)
{
    if (!clientHandle) return 0;
    return static_cast<EmbeddedClientContext*>(clientHandle)->presentedFrameId.load(std::memory_order_relaxed);
}

OSMIUM_API void Osmium_ClientSwitchDisplay(void* clientHandle, int32_t displayIndex)
{
    if (!clientHandle) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    if (!ctx->transport) return;
    proto::ControlSwitchDisplayPayload pkt{};
    pkt.displayIndex = displayIndex;
    SendMustExecuteAction(ctx, proto::AppPacketType::ControlSwitchDisplay, &pkt, sizeof(pkt));
}

OSMIUM_API void Osmium_ClientRequestDesktopPair(void* clientHandle, uint32_t requestId, int32_t enabled)
{
    if (!clientHandle || requestId == 0) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    if (!ctx->transport) return;
    proto::ControlDesktopPairPayload packet{};
    packet.requestId = requestId;
    packet.enabled = enabled != 0 ? 1 : 0;
    SendMustExecuteAction(ctx, proto::AppPacketType::ControlDesktopPair, &packet, sizeof(packet));
}

OSMIUM_API void Osmium_ClientSetDesktopPairViews(void* clientHandle, int32_t enabled,
                                               const OsmiumDesktopPairView* first, const OsmiumDesktopPairView* second)
{
    if (!clientHandle) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    ctx->decoder.SetDesktopPairViews(enabled ? first : nullptr, enabled ? second : nullptr);
    ctx->queueCv.notify_all();
}

OSMIUM_API int32_t Osmium_ClientIsDesktopPairDisplayed(void* clientHandle)
{
    return clientHandle && static_cast<EmbeddedClientContext*>(clientHandle)->decoder.IsDesktopPairDisplayed() ? 1 : 0;
}

static int32_t SendVirtualDisplayRequest(proto::AppPacketType type, void* clientHandle,
                                         uint32_t requestId, int32_t width, int32_t height, int32_t refreshRate)
{
    if (!clientHandle || requestId == 0) return 0;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    if (ctx->viewOnly || !ctx->transport || !ctx->transport->IsEncryptionEnabled()) return 0;
    proto::ControlSessionVirtualDisplayPayload packet{};
    packet.requestId = requestId;
    packet.width = width;
    packet.height = height;
    packet.refreshRate = refreshRate;
    SendMustExecuteAction(ctx, type, &packet, sizeof(packet));
    return 1;
}

OSMIUM_API void Osmium_ClientSetSessionVirtualDisplay(
    void* clientHandle, uint32_t requestId, int32_t width, int32_t height, int32_t refreshRate)
{
    SendVirtualDisplayRequest(proto::AppPacketType::ControlSessionVirtualDisplay, clientHandle,
                              requestId, width, height, refreshRate);
}

OSMIUM_API int32_t Osmium_ClientSetSuperScreen(
    void* clientHandle, uint32_t requestId, int32_t width, int32_t height, int32_t refreshRate)
{
    return SendVirtualDisplayRequest(proto::AppPacketType::ControlSuperScreen, clientHandle,
                                     requestId, width, height, refreshRate);
}

OSMIUM_API void Osmium_ClientSetHostDisplaySetting(void* clientHandle, uint32_t displayToken,
                                                  int32_t displayIndex, int32_t setting, int32_t value)
{
    if (!clientHandle || displayToken == 0) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    if (!ctx->transport || (ctx->transport->GetPeerCaps() & proto::kPeerCapSystemDisplaySettings) == 0) return;
    proto::ControlDisplaySettingsPayload packet{};
    packet.displayToken = displayToken;
    packet.displayIndex = displayIndex;
    packet.setting = setting;
    packet.value = value;
    SendMustExecuteAction(ctx, proto::AppPacketType::ControlDisplaySettings, &packet, sizeof(packet));
}
OSMIUM_API void Osmium_ClientUpdateVideoParams(
    void* clientHandle,
    int32_t targetWidth,
    int32_t targetHeight,
    int32_t fps,
    int32_t bitrateKbps,
    int32_t enableHdr,
    int32_t enableYuv444)
{
    if (!clientHandle) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    ctx->enableYuv444.store(enableYuv444);
    ctx->decoder.SetHdrRequested(enableHdr != 0);
    if (!ctx->transport) return;

    proto::ControlVideoParamsPayload pkt{};
    pkt.targetWidth = targetWidth;
    pkt.targetHeight = targetHeight;
    pkt.fps = fps;
    pkt.bitrateKbps = bitrateKbps;
    pkt.enableHdr = enableHdr;
    pkt.enableYuv444 = enableYuv444;
    SendMustExecuteAction(ctx, proto::AppPacketType::ControlVideoParams, &pkt, sizeof(pkt));
}

OSMIUM_API void Osmium_ClientSetMouseMode(void* clientHandle, int32_t mouseMode, int32_t hideHostCursor)
{
    if (!clientHandle) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    ctx->requestedMouseMode.store(mouseMode);
    ctx->mouseMode.store(mouseMode);
    if (!ctx->transport) return;
    proto::ControlMouseModePayload pkt{};
    pkt.mouseMode = mouseMode;
    pkt.hideHostCursor = hideHostCursor;
    SendMustExecuteAction(ctx, proto::AppPacketType::ControlMouseMode, &pkt, sizeof(pkt));
    SendCursorImageState(ctx, 0);
}

OSMIUM_API void Osmium_ClientSetCursorShapeCallback(void* clientHandle, OsmiumClientCursorShapeCallback cb)
{
    if (!clientHandle) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    bool shouldNotify = false;
    {
        std::lock_guard<std::mutex> lock(ctx->callbackMutex);
        ctx->cursorShapeCallback = cb;
        if (cb)
        {
            ctx->hasPendingCursorShape = true;
            shouldNotify = true;
        }
    }
    if (shouldNotify)
    {
        ctx->callbackCv.notify_one();
    }
}

OSMIUM_API void Osmium_ClientSetCursorImageCallback(void* clientHandle, OsmiumClientCursorImageCallback cb)
{
    if (!clientHandle) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    {
        std::lock_guard<std::mutex> lock(ctx->callbackMutex);
        ctx->cursorImageCallback = cb;
        if (!cb) ctx->pendingCursorImage.reset();
        ctx->acceptsCursorImages.store(cb != nullptr, std::memory_order_release);
    }
    if (cb) SendCursorImageState(ctx, 0);
}

OSMIUM_API void Osmium_ClientSetVirtualAudio(
    void* clientHandle,
    int32_t virtualSpeaker,
    int32_t virtualMic,
    const char* localMicDeviceId)
{
    if (!clientHandle || static_cast<EmbeddedClientContext*>(clientHandle)->viewOnly) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    std::lock_guard<std::mutex> lock(ctx->micMutex);
    StopClientMicLocked(ctx);
    if (!ctx->transport || ctx->stopFlag.load() || ctx->remoteEnded.load()) return;

    proto::ControlVirtualAudioPayload pkt{};
    pkt.virtualSpeakerEnabled = virtualSpeaker ? 1 : 0;
    pkt.virtualMicEnabled = virtualMic ? 1 : 0;
    SendMustExecuteAction(ctx, proto::AppPacketType::ControlVirtualAudio, &pkt, sizeof(pkt));
    if (virtualMic)
    {
        ctx->micRequestSeq = pkt.hdr.reserved;
        ctx->micDeviceId = localMicDeviceId ? localMicDeviceId : "";
        ctx->micDeadlineMs.store(NowMillis() + kMicStatusTimeoutMs);
    }
}

OSMIUM_API int32_t Osmium_ClientGetMicState(void* clientHandle)
{
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    if (!ctx || ctx->micDeadlineMs.load() <= NowMillis()) return 0;
    return ctx->micCapture.IsRunning() ? 2 : 1;
}

OSMIUM_API int32_t Osmium_ClientSendLockPin(void* clientHandle, uint64_t readyAtMs, const uint8_t* digits, int32_t length)
{
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    if (!ctx || ctx->viewOnly || ctx->stopFlag.load() || ctx->remoteEnded.load() || !ctx->transport ||
        !ctx->transport->IsEncryptionEnabled() || !readyAtMs || !proto::ValidLockPin(digits, length))
        return 0;
    proto::InputLockPinPayload packet{};
    packet.readyAtMs = readyAtMs;
    packet.length = static_cast<uint8_t>(length);
    memcpy(packet.digits, digits, length);
    const bool sent = ctx->transport->SendEncrypted(proto::AppPacketType::InputLockPin, &packet, sizeof(packet));
    SecureZeroMemory(&packet, sizeof(packet));
    return sent ? 1 : 0;
}

OSMIUM_API void Osmium_ClientSendSystemAction(void* clientHandle, int32_t action)
{
    if (!clientHandle) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    if (!ctx->transport) return;
    proto::ControlSystemActionPayload pkt{};
    pkt.action = action;
    SendMustExecuteAction(ctx, proto::AppPacketType::ControlSystemAction, &pkt, sizeof(pkt));
}

OSMIUM_API void Osmium_ClientSendKey(void* clientHandle, uint16_t vkCode, uint16_t scanCode, int32_t isDown,
                                     int32_t isExtended)
{
    if (!clientHandle) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    KeyboardCommand command{KeyboardCommandKind::LegacyKey};
    command.legacy.vkCode = vkCode;
    command.legacy.scanCode = scanCode;
    command.legacy.isDown = isDown != 0;
    command.legacy.isExtended = isExtended != 0;
    QueueKeyboardCommand(ctx, command);
}

OSMIUM_API void Osmium_ClientSendKeyboardKey(void* clientHandle, uint16_t scanCode, uint16_t vkCode, int32_t edge, int32_t mapping)
{
    if (!clientHandle || keyboard::KeyIndex(scanCode, vkCode) == keyboard::kInvalidKey ||
        edge < 1 || edge > 3 || mapping < 0 || mapping > 1) return;
    KeyboardCommand command{KeyboardCommandKind::Key};
    command.key.scanCode = scanCode;
    command.key.virtualKey = vkCode;
    command.key.edge = static_cast<proto::KeyboardEdge>(edge);
    command.key.mapping = static_cast<proto::KeyboardMapping>(mapping);
    if (vkCode == VK_NUMLOCK || keyboard::IsNumericKeypadScan(scanCode))
    {
        command.key.mapping = proto::KeyboardMapping::Physical;
        if (command.key.edge == proto::KeyboardEdge::Down)
        {
            command.key.hdr.flags |= proto::kKeyboardFlagHasNumLock;
            if ((GetKeyState(VK_NUMLOCK) & 1) != 0) command.key.hdr.flags |= proto::kKeyboardFlagNumLockOn;
        }
    }
    QueueKeyboardCommand(static_cast<EmbeddedClientContext*>(clientHandle), command);
}

OSMIUM_API void Osmium_ClientResetKeyboard(void* clientHandle)
{
    if (clientHandle) QueueKeyboardCommand(static_cast<EmbeddedClientContext*>(clientHandle), {KeyboardCommandKind::Reset});
}

OSMIUM_API void Osmium_ClientPreferVirtualKeyboard(void* clientHandle, int32_t preferred)
{
    if (!clientHandle) return;
    KeyboardCommand command{KeyboardCommandKind::Preference};
    command.backend = preferred ? proto::InputBackend::VirtualKeyboard : proto::InputBackend::UserMode;
    QueueKeyboardCommand(static_cast<EmbeddedClientContext*>(clientHandle), std::move(command));
}

OSMIUM_API void Osmium_ClientSetInputBackend(void* clientHandle, int32_t useDriver)
{
    Osmium_ClientSelectInputBackend(clientHandle, static_cast<int32_t>(
        useDriver ? proto::InputBackend::VirtualHid : proto::InputBackend::UserMode));
}

OSMIUM_API void Osmium_ClientSelectInputBackend(void* clientHandle, int32_t backend)
{
    if (!clientHandle || !proto::IsSelectableInputBackend(backend)) return;
    KeyboardCommand command{KeyboardCommandKind::Preference};
    command.backend = static_cast<proto::InputBackend>(backend);
    QueueKeyboardCommand(static_cast<EmbeddedClientContext*>(clientHandle), command);
}

OSMIUM_API void Osmium_ClientSendUnicodeText(void* clientHandle, const uint8_t* text, int32_t length)
{
    if (!clientHandle || !text || length <= 0 || static_cast<size_t>(length) > proto::kMaxKeyboardTextBytes) return;
    KeyboardCommand command{KeyboardCommandKind::Text};
    command.text.resize(sizeof(proto::AppPacketHeader) + static_cast<size_t>(length));
    memcpy(command.text.data() + sizeof(proto::AppPacketHeader), text, static_cast<size_t>(length));
    QueueKeyboardCommand(static_cast<EmbeddedClientContext*>(clientHandle), std::move(command));
}

OSMIUM_API void Osmium_ClientSendMouseMove(void* clientHandle, int32_t isAbsolute, float xOrDeltaX, float yOrDeltaY)
{
    if (!clientHandle) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    if (ctx->viewOnly || !ctx->transport) return;
    std::lock_guard<std::mutex> lock(ctx->inputStateMutex);
    ctx->SetMouseMotionMode(isAbsolute != 0);
    if (isAbsolute)
    {
        ctx->lastAbsMouseX = xOrDeltaX;
        ctx->lastAbsMouseY = yOrDeltaY;
        ctx->hasLastAbsMouse = true;
    }
    else if (xOrDeltaX == 0 && yOrDeltaY == 0)
    {
        return;
    }
    proto::InputMouseMovePayload pkt{};
    pkt.isAbsolute = isAbsolute ? 1 : 0;
    pkt.motionEpoch = ctx->mouseMotionEpoch;
    if (isAbsolute) mouse::StampPosition(pkt, ++ctx->mousePositionSeq);
    pkt.xOrDeltaX = xOrDeltaX;
    pkt.yOrDeltaY = yOrDeltaY;
    ctx->transport->SendEncrypted(proto::AppPacketType::InputMouseMove, &pkt, sizeof(pkt));
}

OSMIUM_API void Osmium_ClientSetMouseMotionMode(void* clientHandle, int32_t isAbsolute)
{
    if (!clientHandle) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    if (ctx->viewOnly || !ctx->transport) return;
    std::lock_guard<std::mutex> lock(ctx->inputStateMutex);
    if (!ctx->SetMouseMotionMode(isAbsolute != 0)) return;

    proto::InputMouseMovePayload pkt{};
    pkt.isAbsolute = isAbsolute ? 1 : 0;
    pkt.motionEpoch = ctx->mouseMotionEpoch;
    pkt.motionFlags = proto::kMouseMotionFlagModeChange;
    ctx->transport->SendEncrypted(proto::AppPacketType::InputMouseMove, &pkt, sizeof(pkt));
}

OSMIUM_API void Osmium_ClientSendMouseButton(void* clientHandle, uint8_t button, int32_t isDown)
{
    if (!clientHandle || button == 0 || button > proto::kMouseButtonCount) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    if (ctx->viewOnly || !ctx->transport) return;
    std::lock_guard<std::mutex> il(ctx->inputStateMutex);
    const bool down = isDown != 0;
    const auto bit = static_cast<uint8_t>(1U << (button - 1));
    if (down == ((ctx->heldMouseButtons & bit) != 0)) return;

    auto& pressId = ctx->mousePressIds[button - 1];
    if (down)
    {
        ctx->heldMouseButtons |= bit;
        if (++pressId == 0) ++pressId;
    }
    else
    {
        ctx->heldMouseButtons &= static_cast<uint8_t>(~bit);
        ScheduleInputSyncBurstLocked(ctx);
    }
    if (ctx->transport->GetTransportRoute() != static_cast<int32_t>(TransportRoute::CloudRelay) &&
        ctx->hasLastAbsMouse)
    {
        proto::InputMouseMovePayload mv{};
        mv.isAbsolute = 1;
        mv.motionEpoch = ctx->mouseMotionEpoch;
        // Repeat the last sample for loss protection, not as a new position.
        mouse::StampPosition(mv, ctx->mousePositionSeq);
        mv.xOrDeltaX = ctx->lastAbsMouseX;
        mv.yOrDeltaY = ctx->lastAbsMouseY;
        ctx->transport->SendEncrypted(proto::AppPacketType::InputMouseMove, &mv, sizeof(mv));
    }
    proto::InputMouseButtonPayload pkt{};
    pkt.button = button;
    pkt.isDown = down ? 1 : 0;
    pkt.pressId = pressId;
    SendMustExecuteAction(ctx, proto::AppPacketType::InputMouseButton, &pkt, sizeof(pkt));
}

OSMIUM_API void Osmium_ClientReleaseHeldInput(void* clientHandle, int32_t includeKeys)
{
    if (!clientHandle) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    if (ctx->viewOnly || !ctx->transport) return;
    if (includeKeys) QueueKeyboardCommand(ctx, {KeyboardCommandKind::Reset});
    std::lock_guard<std::mutex> il(ctx->inputStateMutex);
    bool released = false;
    for (uint8_t button = 1; button <= proto::kMouseButtonCount; ++button)
    {
        const uint8_t bit = static_cast<uint8_t>(1U << (button - 1));
        if ((ctx->heldMouseButtons & bit) == 0) continue;
        ctx->heldMouseButtons &= static_cast<uint8_t>(~bit);
        proto::InputMouseButtonPayload pkt{};
        pkt.button = button;
        pkt.pressId = ctx->mousePressIds[button - 1];
        SendMustExecuteAction(ctx, proto::AppPacketType::InputMouseButton, &pkt, sizeof(pkt));
        released = true;
    }
    if (released) ScheduleInputSyncBurstLocked(ctx);
}

OSMIUM_API void Osmium_ClientSendMouseWheel(void* clientHandle, int16_t deltaX, int16_t deltaY)
{
    if (!clientHandle) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    if (ctx->viewOnly || !ctx->transport) return;
    proto::InputMouseWheelPayload pkt{};
    pkt.deltaX = deltaX;
    pkt.deltaY = deltaY;
    SendMustExecuteAction(ctx, proto::AppPacketType::InputMouseWheel, &pkt, sizeof(pkt));
}

OSMIUM_API void Osmium_ClientPollInput(void* clientHandle, int32_t windowFocused)
{
    if (!clientHandle) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    if (ctx->viewOnly || !ctx->transport) return;

    SDL_PumpEvents();
    const bool suspended = !windowFocused && !ctx->config.backgroundGamepad;
    // Release held controls once on focus loss. A modal (-1) still forces neutral input.
    if (suspended && !ctx->gamepadsActive) return;
    ctx->gamepadsActive = !suspended && windowFocused >= 0;

    for (int i = 0; i < 4; ++i)
    {
        SDL_Gamepad* gp = ctx->gamepads[i];
        if (!gp) continue;

        proto::InputGamepadPayload pkt{};
        pkt.controllerIndex = static_cast<uint8_t>(i);
        pkt.connected = 1;
        if (!ctx->gamepadsActive)
        {
            ctx->transport->SendEncrypted(proto::AppPacketType::InputGamepad, &pkt, sizeof(pkt));
            continue;
        }

        uint16_t mask = 0;
        bool swapFace = ctx->config.swapFaceButtons != 0;
        if (SDL_GetGamepadButton(gp, swapFace ? SDL_GAMEPAD_BUTTON_EAST : SDL_GAMEPAD_BUTTON_SOUTH)) mask |= 0x1000;
        if (SDL_GetGamepadButton(gp, swapFace ? SDL_GAMEPAD_BUTTON_SOUTH : SDL_GAMEPAD_BUTTON_EAST)) mask |= 0x2000;
        if (SDL_GetGamepadButton(gp, swapFace ? SDL_GAMEPAD_BUTTON_NORTH : SDL_GAMEPAD_BUTTON_WEST)) mask |= 0x4000;
        if (SDL_GetGamepadButton(gp, swapFace ? SDL_GAMEPAD_BUTTON_WEST : SDL_GAMEPAD_BUTTON_NORTH)) mask |= 0x8000;
        if (SDL_GetGamepadButton(gp, SDL_GAMEPAD_BUTTON_DPAD_UP)) mask |= 0x0001;
        if (SDL_GetGamepadButton(gp, SDL_GAMEPAD_BUTTON_DPAD_DOWN)) mask |= 0x0002;
        if (SDL_GetGamepadButton(gp, SDL_GAMEPAD_BUTTON_DPAD_LEFT)) mask |= 0x0004;
        if (SDL_GetGamepadButton(gp, SDL_GAMEPAD_BUTTON_DPAD_RIGHT)) mask |= 0x0008;
        if (SDL_GetGamepadButton(gp, SDL_GAMEPAD_BUTTON_START)) mask |= 0x0010;
        if (SDL_GetGamepadButton(gp, SDL_GAMEPAD_BUTTON_BACK)) mask |= 0x0020;
        if (SDL_GetGamepadButton(gp, SDL_GAMEPAD_BUTTON_LEFT_STICK)) mask |= 0x0040;
        if (SDL_GetGamepadButton(gp, SDL_GAMEPAD_BUTTON_RIGHT_STICK))mask |= 0x0080;
        if (SDL_GetGamepadButton(gp, SDL_GAMEPAD_BUTTON_LEFT_SHOULDER)) mask |= 0x0100;
        if (SDL_GetGamepadButton(gp, SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER)) mask |= 0x0200;
        if (SDL_GetGamepadButton(gp, SDL_GAMEPAD_BUTTON_GUIDE)) mask |= 0x0400;

        pkt.buttonsMask = mask;
        pkt.leftTrigger = static_cast<uint8_t>(SDL_GetGamepadAxis(gp, SDL_GAMEPAD_AXIS_LEFT_TRIGGER) >> 7);
        pkt.rightTrigger = static_cast<uint8_t>(SDL_GetGamepadAxis(gp, SDL_GAMEPAD_AXIS_RIGHT_TRIGGER) >> 7);
        pkt.leftThumbX = SDL_GetGamepadAxis(gp, SDL_GAMEPAD_AXIS_LEFTX);
        pkt.leftThumbY = SDL_GetGamepadAxis(gp, SDL_GAMEPAD_AXIS_LEFTY);
        pkt.rightThumbX = SDL_GetGamepadAxis(gp, SDL_GAMEPAD_AXIS_RIGHTX);
        pkt.rightThumbY = SDL_GetGamepadAxis(gp, SDL_GAMEPAD_AXIS_RIGHTY);
        ctx->transport->SendEncrypted(proto::AppPacketType::InputGamepad, &pkt, sizeof(pkt));
    }
}

OSMIUM_API void Osmium_ClientSetOverlayVisible(void* clientHandle, int32_t visible)
{
    if (!clientHandle) return;
    static_cast<EmbeddedClientContext*>(clientHandle)->decoder.SetOverlayVisible(visible != 0);
}

OSMIUM_API void Osmium_ClientSetVsync(void* clientHandle, int32_t enableVsync)
{
    if (!clientHandle) return;
    static_cast<EmbeddedClientContext*>(clientHandle)->decoder.SetVsync(enableVsync != 0);
}

OSMIUM_API void Osmium_ClientSetOutputVolume(void* clientHandle, float volume)
{
    if (!clientHandle) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    // Local playback gain only: the host keeps capturing and sending audio.
    ctx->audioPlayer.SetOutputVolume(volume);
}

OSMIUM_API void Osmium_ClientMarkInterrupted(void* clientHandle)
{
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    if (ctx) ctx->interrupted.store(true);
}

OSMIUM_API int32_t Osmium_ClientPollRecovery(void* clientHandle, int32_t visible)
{
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    if (!ctx || !ctx->transport || ctx->remoteEnded.load() || ctx->stopFlag.load()) return 0;
    const auto nowMs = NowMillis();
    const auto actions = ctx->health.Poll(nowMs, ctx->transport->GetTransportRoute(),
        ctx->lastRecvAnyPktMs.load(), ctx->lastRecvVideoChunkMs.load(), ctx->lastRenderOkMs.load(),
        visible != 0, ctx->audioMuted.load());
    if (actions & recovery::resetCodec) ctx->recoverDecoder.store(true);
    else if (actions & recovery::requestFrame)
    {
        const auto lastVideo = ctx->lastRecvVideoChunkMs.load();
        OSM_LOG_INFO("Client requesting fresh video (route=%d, videoIdleMs=%llu)",
                     ctx->transport->GetTransportRoute(), lastVideo && nowMs > lastVideo ? nowMs - lastVideo : 0ULL);
        SendReliableIdrRequest(ctx->transport);
    }
    if (actions & recovery::restoreAudio)
    {
        proto::AudioControlPayload request{};
        request.hdr.flags = recovery::audioOnPrimary;
        request.muted = ctx->audioMuted.load() ? 1 : 0;
        ctx->transport->SendEncrypted(proto::AppPacketType::AudioControl, &request, sizeof(request));
    }
    return actions;
}

OSMIUM_API void Osmium_ClientSetMute(void* clientHandle, int32_t muted)
{
    if (!clientHandle) return;
    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    const bool isMuted = (muted != 0);
    ctx->audioMuted.store(isMuted, std::memory_order_release);
    ctx->audioPlayer.SetMuted(isMuted);

    proto::AudioControlPayload ctrl{};
    ctrl.muted = isMuted ? 1 : 0;
    OsmiumTransport* audioTx = ctx->audioTransport.load(std::memory_order_acquire);
    if (audioTx && audioTx->IsConnected())
    {
        audioTx->SendEncrypted(proto::AppPacketType::AudioControl, &ctrl, sizeof(ctrl));
    }
    else if (ctx->transport)
    {
        ctx->transport->SendEncrypted(proto::AppPacketType::AudioControl, &ctrl, sizeof(ctrl));
    }
}

OSMIUM_API int32_t Osmium_ClientSendAuxData(void* clientHandle, const uint8_t* data, int32_t length)
{
    if (!clientHandle || !data || length <= 0 ||
        static_cast<size_t>(length) > proto::kMaxAuxDataPayload)
    {
        return 0;
    }

    auto* ctx = static_cast<EmbeddedClientContext*>(clientHandle);
    if ((ctx->viewOnly && !ink::Valid(data, static_cast<size_t>(length))) ||
        !ctx->transport || ctx->stopFlag.load(std::memory_order_acquire) ||
        ctx->remoteEnded.load(std::memory_order_acquire))
    {
        return 0;
    }

    uint8_t pkt[sizeof(proto::AppPacketHeader) + proto::kMaxAuxDataPayload];
    memset(pkt, 0, sizeof(proto::AppPacketHeader));
    memcpy(pkt + sizeof(proto::AppPacketHeader), data, static_cast<size_t>(length));
    return ctx->transport->SendEncrypted(
               proto::AppPacketType::AuxData,
               pkt,
               sizeof(proto::AppPacketHeader) + static_cast<size_t>(length))
               ? 1
               : 0;
}

OSMIUM_API int32_t Osmium_RunClientSession(
    void* transport,
    const OsmiumClientConfig* config,
    const OsmiumClientCallbacks* callbacks)
{
    if (!transport || !config) return -1;
    auto* t = static_cast<OsmiumTransport*>(transport);

    g_ClientStopRequested.store(false);
    g_ClientOverlayToggleRequested.store(false);

    if (!SDL_WasInit(SDL_INIT_VIDEO))
    {
        if (!SDL_InitSubSystem(SDL_INIT_VIDEO))
        {
            OSM_LOG_ERROR("SDL_InitSubSystem(VIDEO) failed: %s", SDL_GetError());
            return -2;
        }
    }

    int initW = config->targetWidth > 0 ? std::min(config->targetWidth, 1600) : 1280;
    int initH = config->targetHeight > 0 ? std::min(config->targetHeight, 900) : 720;

    SDL_WindowFlags winFlags = SDL_WINDOW_RESIZABLE | SDL_WINDOW_HIGH_PIXEL_DENSITY;
    if (config->windowMode == 0) winFlags |= SDL_WINDOW_FULLSCREEN;
    else if (config->windowMode == 1) winFlags |= SDL_WINDOW_BORDERLESS | SDL_WINDOW_MAXIMIZED;

    const char* title = (config->windowTitle && *config->windowTitle) ? config->windowTitle : "Osmium Remote Session";
    SDL_Window* window = SDL_CreateWindow(title, initW, initH, winFlags);
    if (!window) return -3;

    HWND hwnd = static_cast<HWND>(SDL_GetPointerProperty(SDL_GetWindowProperties(window),
                                                         SDL_PROP_WINDOW_WIN32_HWND_POINTER, nullptr));
    if (!hwnd)
    {
        SDL_DestroyWindow(window);
        return -4;
    }

    if (config->keepAwake) SDL_DisableScreenSaver();

    ClientVideoDecoder decoder;
    const std::string preferredGpuId = config->preferredDecoderGpuId ? config->preferredDecoderGpuId : "";
    if (!decoder.InitializeRenderer(hwnd, config->enableVsync != 0, config->decoderPreference, preferredGpuId))
    {
        SDL_DestroyWindow(window);
        return -5;
    }
    decoder.SetOverlayVisible(config->showPerformanceOverlay != 0);

    ClientAudioPlayer audioPlayer;
    audioPlayer.Initialize();

    bool isFullscreen = (config->windowMode == 0);
    ClientInputCapture inputCapture;
    inputCapture.Initialize(window, t, *config, {
                                []() { g_ClientStopRequested.store(true); },
                                []() { g_ClientOverlayToggleRequested.store(true); },
                                [window, &isFullscreen]()
                                {
                                    isFullscreen = !isFullscreen;
                                    SDL_SetWindowFullscreen(window, isFullscreen);
                                }
                            });

    std::atomic<bool> recvStop{false};
    std::mutex queueMutex;
    std::condition_variable queueCv;
    std::deque<AssembledVideoFrame> frameQueue;
    SessionVideoDecodeGate decodeGate;
    std::atomic<uint32_t> receivedFrames{0};
    std::atomic<uint32_t> droppedFrames{0};
    std::atomic<uint64_t> bytesRecvWindow{0};
    std::atomic<bool> remoteEnded{false};
    std::mutex remoteEndReasonMutex;
    std::string remoteEndReason;

    std::thread recvThread([&]()
    {
        SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_HIGHEST);
        std::map<uint32_t, PendingFrameChunks> pending;
        CompletedFrameRing completedFrames;
        uint32_t lastCompletedKeyFrameId = 0;
        uint32_t maxSeenFrameId = 0;
        uint64_t lastStalePurgeMs = NowMillis();
        uint64_t lastKeyNackCheckMs = lastStalePurgeMs;
        uint64_t lastAudioFeedbackMs = 0;
        relaypath::VideoPingSampler videoPing;
        auto lastSdlRoute = t->GetTransportRoute();
        uint32_t lastSdlMigration = t->GetPathMigrationCount();
        uint64_t sdlBlackholeWindowStartMs = 0;
        uint32_t sdlBlackholeStreak = 0;
        uint64_t sdlLastBlackholeHintMs = 0;
        uint64_t sdlLastAssembledFrameMs = 0;
        uint64_t sdlLastMultiChunkAssembledMs = 0;
        uint8_t sdlLastPongVideoProg = 0;
        bool sdlHasPongVideoProg = false;
        uint64_t sdlVideoStarveSinceMs = 0;
        std::vector<uint8_t> plain;

        while (!recvStop.load() && !g_ClientStopRequested.load())
        {
            const auto curSdlRoute = t->GetTransportRoute();
            const uint32_t curSdlMig = t->GetPathMigrationCount();
            if (curSdlRoute != lastSdlRoute || curSdlMig != lastSdlMigration)
            {
                lastSdlRoute = curSdlRoute;
                lastSdlMigration = curSdlMig;
                sdlBlackholeWindowStartMs = 0;
                sdlBlackholeStreak = 0;
                sdlLastBlackholeHintMs = 0;
                sdlLastMultiChunkAssembledMs = 0;
                sdlHasPongVideoProg = false;
                sdlVideoStarveSinceMs = 0;
            }
            uint64_t preNowMs = NowMillis();
            if (videoPing.Due(preNowMs))
                videoPing.Send(*t, preNowMs, NowMicros(), receivedFrames.load(std::memory_order_relaxed));

            if (preNowMs - lastAudioFeedbackMs >= 300ULL)
            {
                lastAudioFeedbackMs = preNowMs;
                uint16_t loss = 0, jitter = 0, buffer = 0;
                audioPlayer.GetAudioTelemetry(loss, jitter, buffer);
                proto::AudioPingPongPayload report{};
                report.hdr.flags = proto::kAudioPingFlagHasTelemetry;
                report.hdr.reserved = jitter;
                report.clientTimeUs = NowMicros();
                report.audioLossPermille = loss;
                report.playoutBufferMs = buffer;
                t->SendEncrypted(proto::AppPacketType::AudioPing, &report, sizeof(report));
            }
            int r = t->ReceiveEncrypted(plain, 8);
            if (r < 0)
            {
                remoteEnded.store(true);
                break;
            }
            uint64_t nowMs = NowMillis();
            if (!pending.empty() && (nowMs - lastKeyNackCheckMs) >= 15ULL)
            {
                lastKeyNackCheckMs = nowMs;
                SendKeyframeNacksIfNeeded(t, pending, maxSeenFrameId, nowMs, t->GetLastRttMs());
            }
            if (!pending.empty() && (nowMs - lastStalePurgeMs) >= 40)
            {
                lastStalePurgeMs = nowMs;
                const uint64_t rtt = t->GetLastRttMs();
                const bool isRelay = (t->GetTransportRoute() == static_cast<int32_t>(TransportRoute::CloudRelay));
                const uint64_t pStaleTimeoutMs = std::clamp<uint64_t>(rtt * 3ULL + 100ULL, 150ULL, 650ULL);
                bool purged = false;
                for (auto it = pending.begin(); it != pending.end();)
                {
                    const auto& frame = it->second;
                    const uint64_t deadlineMs = frame.isKeyFrame && !isRelay
                        ? video::KeyframeRepairDeadlineMs(frame.createdMs, frame.lastChunkMs, frame.lastNackMs, rtt)
                        : frame.createdMs + pStaleTimeoutMs;
                    if (nowMs > deadlineMs)
                    {
                        const bool tailOnlyBlackhole = !isRelay && frame.totalChunks >= 4 &&
                            frame.receivedCount == 1 && frame.receivedMask.size() == frame.totalChunks &&
                            frame.receivedMask[frame.totalChunks - 1] != 0;
                        // A true MTU blackhole blocks all full-size chunks continuously; if multi-chunk
                        // frames assembled recently, this is transient congestion loss rather than MTU.
                        const bool noRecentMultiChunkSuccess =
                            (sdlLastMultiChunkAssembledMs == 0) ||
                            (nowMs > sdlLastMultiChunkAssembledMs && nowMs - sdlLastMultiChunkAssembledMs >= 1500ULL);
                        if (tailOnlyBlackhole && noRecentMultiChunkSuccess && rtt > 0)
                        {
                            if (sdlBlackholeWindowStartMs == 0 || nowMs - sdlBlackholeWindowStartMs > 4000ULL)
                            {
                                sdlBlackholeWindowStartMs = nowMs;
                                sdlBlackholeStreak = 1;
                            }
                            else
                            {
                                ++sdlBlackholeStreak;
                            }
                            if (sdlBlackholeStreak >= 2 &&
                                (sdlLastBlackholeHintMs == 0 || nowMs - sdlLastBlackholeHintMs >= 2500ULL))
                            {
                                sdlLastBlackholeHintMs = nowMs;
                                sdlBlackholeStreak = 0;
                                proto::MtuProbeAckPayload hint{};
                                hint.hdr.flags = proto::kMtuFlagBlackholeHint;
                                t->SendEncrypted(proto::AppPacketType::MtuProbeAck, &hint, sizeof(hint));
                                OSM_LOG_WARN("SDL client detected 1/N tail-chunk MTU blackhole (frameId=%u, 1/%u); signaled host",
                                             it->first, frame.totalChunks);
                            }
                        }
                        it = pending.erase(it);
                        purged = true;
                    }
                    else
                    {
                        ++it;
                    }
                }
                if (purged)
                {
                    droppedFrames.fetch_add(1);
                }
            }
            if (r == 0 || plain.size() < sizeof(proto::AppPacketHeader)) continue;

            bytesRecvWindow.fetch_add(plain.size());
            auto type = static_cast<proto::AppPacketType>(plain[0]);

            const bool isVideoData =
                (type == proto::AppPacketType::VideoChunk && plain.size() > sizeof(proto::VideoChunkHeader));
            const bool isVideoParity =
                (type == proto::AppPacketType::VideoFecChunk && plain.size() > sizeof(proto::VideoFecHeader));
            if (isVideoData || isVideoParity)
            {
                AssembledVideoFrame frame;
                bool assembled = false;
                uint16_t sdlChunkTotal = 0;
                if (isVideoData)
                {
                    const auto* hdr = reinterpret_cast<const proto::VideoChunkHeader*>(plain.data());
                    sdlChunkTotal = hdr->totalChunks;
                    if (hdr->frameId > maxSeenFrameId) maxSeenFrameId = hdr->frameId;
                    assembled = TryAssembleVideoChunk(
                        pending,
                        lastCompletedKeyFrameId,
                        hdr,
                        plain.data() + sizeof(proto::VideoChunkHeader),
                        plain.size() - sizeof(proto::VideoChunkHeader),
                        nowMs,
                        frame,
                        nullptr,
                        &completedFrames);
                }
                else
                {
                    const auto* fh = reinterpret_cast<const proto::VideoFecHeader*>(plain.data());
                    sdlChunkTotal = fh->totalChunks;
                    if (fh->frameId > maxSeenFrameId) maxSeenFrameId = fh->frameId;
                    assembled = TryAssembleVideoFecChunk(
                        pending,
                        lastCompletedKeyFrameId,
                        fh,
                        plain.data() + sizeof(proto::VideoFecHeader),
                        plain.size() - sizeof(proto::VideoFecHeader),
                        nowMs,
                        frame,
                        nullptr,
                        &completedFrames);
                }
                if (assembled)
                {
                    sdlLastAssembledFrameMs = nowMs;
                    if (sdlChunkTotal >= 4)
                    {
                        sdlLastMultiChunkAssembledMs = nowMs;
                        sdlBlackholeStreak = 0;
                    }
                    receivedFrames.fetch_add(1);
                    uint32_t queueDropped;
                    {
                        std::lock_guard<std::mutex> ql(queueMutex);
                        queueDropped = decodeGate.Enqueue(frameQueue, std::move(frame));
                    }
                    if (queueDropped) droppedFrames.fetch_add(queueDropped);
                    queueCv.notify_one();
                }
            }
            else if (type == proto::AppPacketType::AudioFrame && plain.size() >= sizeof(proto::AudioFrameHeader))
            {
                const auto* hdr = reinterpret_cast<const proto::AudioFrameHeader*>(plain.data());
                const size_t primaryEnd = sizeof(proto::AudioFrameHeader) + hdr->payloadBytes;
                if (plain.size() >= primaryEnd)
                {
                    const uint8_t* redPtr = nullptr;
                    int redLen = 0;
                    if ((hdr->hdr.flags & proto::kAudioFlagHasPrevRedundant) != 0 &&
                        hdr->redundantBytes > 0 &&
                        plain.size() >= primaryEnd + hdr->redundantBytes)
                    {
                        redPtr = plain.data() + primaryEnd;
                        redLen = hdr->redundantBytes;
                    }
                    const auto earlierBytes = redLen > 0
                        ? proto::EarlierAudioRepairBytes(*hdr, plain.size()) : uint16_t{0};
                    audioPlayer.PushOpusFrame(
                        plain.data() + sizeof(proto::AudioFrameHeader),
                        hdr->payloadBytes, hdr->sampleRate, hdr->channels, hdr->sampleCount,
                        hdr->sequence, hdr->captureTimeUs, hdr->hdr.flags, redPtr, redLen,
                        earlierBytes ? plain.data() + primaryEnd + redLen : nullptr,
                        earlierBytes);
                }
            }
            else if (type == proto::AppPacketType::MtuProbe && plain.size() >= sizeof(proto::MtuProbeHeader))
            {
                const auto* probe = reinterpret_cast<const proto::MtuProbeHeader*>(plain.data());
                const size_t expectedBytes = video::PathMtuProber::ProbeAppPacketBytes(probe->payloadSize);
                if (plain.size() >= expectedBytes)
                {
                    proto::MtuProbeAckPayload ack{};
                    ack.probeId = probe->probeId;
                    ack.payloadSize = probe->payloadSize;
                    t->SendEncrypted(proto::AppPacketType::MtuProbeAck, &ack, sizeof(ack));
                }
            }
            else if (type == proto::AppPacketType::Pong && plain.size() >= sizeof(proto::PingPongPayload))
            {
                const auto* pong = reinterpret_cast<const proto::PingPongPayload*>(plain.data());
                const uint64_t nowUs = NowMicros();
                if (t->RecordPongRtt(pong->timestampUs, nowUs, pong->hdr.flags, pong->hdr.reserved))
                {
                    const uint64_t pongNowMs = NowMillis();
                    const bool isRelayNow =
                        (t->GetTransportRoute() == static_cast<int32_t>(TransportRoute::CloudRelay));
                    if (!isRelayNow && pong->hdr.flags == recovery::progressFlag)
                    {
                        const uint8_t curVideoProg = static_cast<uint8_t>(pong->hdr.reserved & 0xFFU);
                        const bool frameStarved = (sdlLastAssembledFrameMs == 0) ||
                            (pongNowMs > sdlLastAssembledFrameMs && pongNowMs - sdlLastAssembledFrameMs >= 1800ULL);
                        if (sdlHasPongVideoProg && curVideoProg != sdlLastPongVideoProg && frameStarved)
                        {
                            if (sdlVideoStarveSinceMs == 0) sdlVideoStarveSinceMs = pongNowMs;
                            else if (pongNowMs - sdlVideoStarveSinceMs >= 1200ULL &&
                                     (sdlLastBlackholeHintMs == 0 || pongNowMs - sdlLastBlackholeHintMs >= 2500ULL))
                            {
                                sdlLastBlackholeHintMs = pongNowMs;
                                sdlVideoStarveSinceMs = pongNowMs;
                                proto::MtuProbeAckPayload hint{};
                                hint.hdr.flags = proto::kMtuFlagBlackholeHint;
                                t->SendEncrypted(proto::AppPacketType::MtuProbeAck, &hint, sizeof(hint));
                                OSM_LOG_WARN("SDL client detected zero-assembled-frame MTU blackhole; signaled host");
                            }
                        }
                        else if (!frameStarved)
                        {
                            sdlVideoStarveSinceMs = 0;
                        }
                        sdlLastPongVideoProg = curVideoProg;
                        sdlHasPongVideoProg = true;
                    }
                    const uint64_t rttUs = nowUs - pong->timestampUs;
                    if (pong->hostTimeUs > 0)
                    {
                        const int64_t midClientUs = static_cast<int64_t>(pong->timestampUs + (rttUs / 2ULL));
                        audioPlayer.RecordClockOffset(
                            midClientUs - static_cast<int64_t>(pong->hostTimeUs),
                            static_cast<uint32_t>(std::min<uint64_t>(rttUs, UINT32_MAX)));
                    }
                }
            }
            else if (type == proto::AppPacketType::Disconnect)
            {
                if (plain.size() > sizeof(proto::AppPacketHeader))
                {
                    const size_t n = std::min<size_t>(plain.size() - sizeof(proto::AppPacketHeader), 256);
                    std::string payload(
                        reinterpret_cast<const char*>(plain.data() + sizeof(proto::AppPacketHeader)), n);
                    while (!payload.empty() && payload.back() == '\0') payload.pop_back();
                    if (!payload.empty())
                    {
                        std::lock_guard<std::mutex> lock(remoteEndReasonMutex);
                        remoteEndReason = std::move(payload);
                    }
                }
                remoteEnded.store(true);
                break;
            }
        }
    });

    SendReliableIdrRequest(t);

    OsmiumClientStats stats{};
    stats.transportRoute = t->GetTransportRoute();
    CopyStringSafe(stats.peerEndpoint, sizeof(stats.peerEndpoint), t->GetActiveEndpointString());

    uint32_t decodedTotal = 0, renderedTotal = 0, renderedWindow = 0;
    double avgDecodeMs = 0.0;
    bool hasRenderedFirstFrame = false, hasAcceptedFrame = false;
    auto recordPresentation = [&](uint32_t count)
    {
        renderedTotal += count;
        renderedWindow += count;
        if (!hasRenderedFirstFrame && callbacks && callbacks->onStarted)
            callbacks->onStarted(stats.videoWidth, stats.videoHeight,
                                 decoder.GetCodecName().c_str(), decoder.GetDecoderName().c_str());
        hasRenderedFirstFrame = true;
    };
    uint64_t lastIdrReqMs = 0, lastStatsMs = NowMillis(), lastGamepadPollMs = 0;
    uint64_t lastDecodeFailureReportMs = 0;

    while (!g_ClientStopRequested.load() && !remoteEnded.load())
    {
        SDL_Event ev;
        while (SDL_PollEvent(&ev))
        {
            if (ev.type == SDL_EVENT_QUIT || ev.type == SDL_EVENT_WINDOW_CLOSE_REQUESTED)
            {
                g_ClientStopRequested.store(true);
                break;
            }
            if (ev.type == SDL_EVENT_WINDOW_RESIZED) decoder.OnWindowResized(ev.window.data1, ev.window.data2);
            else if (ev.type == SDL_EVENT_WINDOW_FOCUS_GAINED)
            {
                inputCapture.OnFocusChanged(true, isFullscreen);
                if (config->muteOnFocusLoss) audioPlayer.SetMuted(false);
            }
            else if (ev.type == SDL_EVENT_WINDOW_FOCUS_LOST)
            {
                inputCapture.OnFocusChanged(false, isFullscreen);
                if (config->muteOnFocusLoss) audioPlayer.SetMuted(true);
            }
            inputCapture.ProcessSdlEvent(ev);
        }

        if (g_ClientOverlayToggleRequested.exchange(false)) decoder.ToggleOverlay();

        uint64_t nowMs = NowMillis();
        if (nowMs - lastGamepadPollMs >= 8)
        {
            lastGamepadPollMs = nowMs;
            inputCapture.PollGamepads();
        }

        const uint64_t curRttMs = t->GetLastRttMs();
        const uint64_t reorderGraceMs = VideoReorderWaitMs(
            t->GetTransportRoute() == static_cast<int32_t>(TransportRoute::CloudRelay), curRttMs);
        const uint64_t idrMinGapMs = std::clamp<uint64_t>(curRttMs + 140ULL, 220ULL, 900ULL);
        AssembledVideoFrame nextFrame;
        bool hasFrame = false;
        size_t queuedAfterPop = 0;
        bool newerFrameReady = false;
        uint32_t queuedHead = 0;
        {
            std::unique_lock<std::mutex> ql(queueMutex);
            if (frameQueue.empty()) queueCv.wait_for(ql, std::chrono::milliseconds(decoder.RenderWaitMs(4)));
            uint32_t gateDropped = 0;
            hasFrame = decodeGate.SelectNext(
                frameQueue, NowMillis(), gateDropped, nextFrame, reorderGraceMs);
            queuedAfterPop = frameQueue.size();
            if (queuedAfterPop) queuedHead = frameQueue.front().frameId;
            newerFrameReady = hasFrame && !frameQueue.empty() &&
                (frameQueue.front().isKeyFrame || frameQueue.front().frameId == nextFrame.frameId + 1U);
            if (gateDropped != 0) droppedFrames.fetch_add(gateDropped);
        }

        if (!hasFrame)
        {
            if (decoder.PresentPending(stats.videoWidth, stats.videoHeight)) recordPresentation(1);
            if ((!hasRenderedFirstFrame || decodeGate.waitingForKeyframe) && (nowMs - lastIdrReqMs >= idrMinGapMs))
            {
                lastIdrReqMs = nowMs;
                SendReliableIdrRequest(t);
            }


            if (queuedAfterPop > 0)
            {
                std::unique_lock lock(queueMutex);
                if (frameQueue.size() == queuedAfterPop && frameQueue.front().frameId == queuedHead)
                    queueCv.wait_for(lock, std::chrono::milliseconds(2));
            }
        }
        else
        {
            if (!hasAcceptedFrame && !nextFrame.isKeyFrame)
            {
                if (nowMs - lastIdrReqMs >= idrMinGapMs)
                {
                    lastIdrReqMs = nowMs;
                    SendReliableIdrRequest(t);
                }
            }
            else
            {
                double decMs = 0.0;
                stats.receivedFrames = receivedFrames.load();
                stats.droppedFrames = droppedFrames.load();
                stats.rttMs = t->GetLastRttMs();

                bool videoFailure = false;
                ClientVideoDecoder::FrameOutput output;
                bool ok = decoder.DecodeAndRenderFrame(
                    nextFrame.codecId, nextFrame.isKeyFrame, nextFrame.width, nextFrame.height, nextFrame.colorFlags,
                    nextFrame.payload.data(), nextFrame.payload.size(), stats, decMs, videoFailure, output,
                    newerFrameReady, nextFrame.frameId);

                hasAcceptedFrame = hasAcceptedFrame || ok;
                decodedTotal += output.decoded;
                if (output.decoded != 0) avgDecodeMs = avgDecodeMs * 0.85 + decMs * 0.15;
                if (output.presented != 0)
                {
                    stats.videoWidth = nextFrame.width;
                    stats.videoHeight = nextFrame.height;
                    recordPresentation(output.presented);
                }
                if (!ok || videoFailure)
                {
                    if (videoFailure)
                    {
                        std::lock_guard<std::mutex> lock(queueMutex);
                        decodeGate.RequireKeyframe();
                    }
                    if (videoFailure && ReportVideoDecodeFailure(t, nextFrame, nowMs, lastDecodeFailureReportMs))
                    {
                        lastIdrReqMs = nowMs;
                    }
                    else if (nowMs - lastIdrReqMs >= idrMinGapMs)
                    {
                        lastIdrReqMs = nowMs;
                        SendReliableIdrRequest(t);
                    }
                }
            }
        }

        if (nowMs - lastStatsMs >= 500)
        {
            double sec = static_cast<double>(nowMs - lastStatsMs) / 1000.0;
            lastStatsMs = nowMs;
            uint64_t bytesWin = bytesRecvWindow.exchange(0);

            stats.receivedFrames = receivedFrames.load();
            stats.decodedFrames = decodedTotal;
            stats.renderedFrames = renderedTotal;
            stats.droppedFrames = droppedFrames.load();
            stats.fps = static_cast<double>(renderedWindow) / sec;
            stats.bitrateMbps = (static_cast<double>(bytesWin) * 8.0) / (sec * 1000000.0);
            stats.decodeLatencyMs = avgDecodeMs;
            stats.rttMs = t->GetLastRttMs();
            t->UpdateVideoRecovery(nowMs);
            CopyStringSafe(stats.codecName, sizeof(stats.codecName), decoder.GetCodecName());
            CopyStringSafe(stats.decoderName, sizeof(stats.decoderName), decoder.GetDecoderName());
            renderedWindow = 0;

            if (callbacks && callbacks->onStatsUpdated) callbacks->onStatsUpdated(&stats);
        }
    }

    recvStop.store(true);
    proto::AppPacketHeader bye{};
    for (int i = 0; i < 4; ++i)
    {
        t->SendEncrypted(proto::AppPacketType::Disconnect, &bye, sizeof(bye));
        if (i < 3) Sleep(3);
    }
    t->Close();
    if (recvThread.joinable()) recvThread.join();

    inputCapture.Shutdown();
    audioPlayer.Shutdown();
    decoder.Shutdown();
    if (config->keepAwake) SDL_EnableScreenSaver();
    SDL_DestroyWindow(window);

    if (callbacks && callbacks->onEnded)
    {
        std::string reason;
        if (remoteEnded.load())
        {
            std::lock_guard<std::mutex> lock(remoteEndReasonMutex);
            reason = remoteEndReason;
        }
        callbacks->onEnded(
            0,
            remoteEnded.load()
                ? (reason.empty() ? "Host ended the session" : reason.c_str())
                : "Session closed by user");
    }
    return 0;
}

OSMIUM_API void Osmium_StopClientSession(void)
{
    g_ClientStopRequested.store(true);
}

OSMIUM_API void Osmium_ToggleClientOverlay(void)
{
    g_ClientOverlayToggleRequested.store(true);
}
