#include "OsmiumMobileApi.h"
#include "AndroidAudioEngine.h"
#if defined(__ANDROID__)
#include "AndroidVideoDecoder.h"
#elif defined(__APPLE__)
// Apple clients use VideoToolbox and the Core Audio-backed AAudio shim.
#include "AppleVideoDecoder.h"
#elif defined(OSMIUM_OHOS_CLIENT)
#include "HarmonyVideoDecoder.h"
#elif defined(__linux__)
#include "LinuxVideoDecoder.h"
#endif
#include "MobileCrypto.h"
#include "MobileTransport.h"
#include "OsmiumProtocol.h"
#include "SessionHealth.h"
#include "VideoDecodeGate.h"
#include "VideoReassembler.h"

#include <android/log.h>
#if defined(__ANDROID__)
#include <android/native_window.h>
#include <android/native_window_jni.h>
#include <jni.h>
#elif defined(__APPLE__)
#include <pthread.h>
#include <pthread/qos.h>
#endif
#include <sys/resource.h>
#include <mbedtls/platform_util.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <condition_variable>
#include <cstring>
#include <deque>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <vector>

#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, "OsmiumMobileApi", __VA_ARGS__)
#define LOGW(...) __android_log_print(ANDROID_LOG_WARN, "OsmiumMobileApi", __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, "OsmiumMobileApi", __VA_ARGS__)

namespace
{
    using namespace osmium::mobile;

    constexpr int32_t kHostDisplaySettingsEvent = 10;

#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
    constexpr uint32_t kYuv420FallbackActive = 1u << 8;
#endif

#if defined(__ANDROID__)
    using PlatformVideoDecoder = AndroidVideoDecoder;

    // Linux applies PRIO_PROCESS with pid 0 to the calling thread only.
    void RaiseThreadPriority(int nice) { setpriority(PRIO_PROCESS, 0, nice); }

    // Surface handle registry managed via JNI from Kotlin VideoSurfaceBridge
    std::mutex g_SurfaceMutex;
    int64_t g_NextSurfaceId = 1;
    std::map<int64_t, ANativeWindow*> g_Surfaces;

    ANativeWindow* AcquireSurfaceById(int64_t id)
    {
        if (id <= 0) return nullptr;
        std::lock_guard<std::mutex> lock(g_SurfaceMutex);
        auto it = g_Surfaces.find(id);
        if (it == g_Surfaces.end() || !it->second) return nullptr;
        ANativeWindow_acquire(it->second);
        return it->second;
    }
#elif defined(__APPLE__)
    using PlatformVideoDecoder = AppleVideoDecoder;
    auto AcquireDesktopFrameSink(int64_t id) { return AcquireAppleFrameSink(id); }

    // Darwin's setpriority(PRIO_PROCESS, 0) would target the whole process and
    // needs root for negative values; QoS classes are the per-thread equivalent.
    void RaiseThreadPriority(int nice)
    {
        pthread_set_qos_class_self_np(
            nice <= -6 ? QOS_CLASS_USER_INTERACTIVE : QOS_CLASS_USER_INITIATED, 0);
    }
#elif defined(OSMIUM_OHOS_CLIENT)
    using PlatformVideoDecoder = HarmonyVideoDecoder;
    auto AcquireDesktopFrameSink(int64_t id) { return HarmonyVideoDecoder::Acquire(id); }
    void RaiseThreadPriority(int nice) { setpriority(PRIO_PROCESS, 0, nice); }
#elif defined(__linux__)
    using PlatformVideoDecoder = LinuxVideoDecoder;
    auto AcquireDesktopFrameSink(int64_t id) { return AcquireLinuxFrameSink(id); }

    void RaiseThreadPriority(int nice) { setpriority(PRIO_PROCESS, 0, nice); }
#endif

    struct SessionDiagnostics
    {
        std::atomic<bool> enabled{false};
        std::atomic<uint32_t> videoPackets{0};
        std::atomic<uint32_t> parityPackets{0};
        std::atomic<uint32_t> completedKeyframes{0};
        std::atomic<uint32_t> framesPassedToDecoder{0};
        std::atomic<uint32_t> renderedFrames{0};
        std::atomic<uint32_t> idrRequests{0};
        std::atomic<uint32_t> keyframeNacks{0};
        std::atomic<uint32_t> pipelineRecoveries{0};
        std::atomic<uint32_t> hardRecoveries{0};
    };

    struct QueuedEvent
    {
        int32_t type = 0;
        int32_t flags = 0;
        std::vector<uint8_t> payload;
    };

    struct MobileSessionContext
    {
        const uint64_t sessionStartMs = MobileTransport::NowMillis();
        // RecvLoop records each milestone once. DecodeLoop reports them on first output.
        std::atomic<uint32_t> firstVideoChunkMs{UINT32_MAX};
        std::atomic<uint32_t> firstKeyframeMs{UINT32_MAX};

        uint32_t SessionElapsedMs(uint64_t nowMs) const
        {
            if (!nowMs || nowMs < sessionStartMs) return UINT32_MAX;
            return static_cast<uint32_t>(std::min<uint64_t>(nowMs - sessionStartMs, UINT32_MAX - 1));
        }

        MobileTransport* transport = nullptr;
        std::atomic<MobileTransport*> audioTransport{nullptr};
        std::mutex audioAttachMutex;
        std::atomic<bool> audioMuted{false};
        OsmiumMobileClientConfig config{};
        PlatformVideoDecoder decoder;
#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
        std::mutex videoParamsMutex;
        uint64_t lastCompatibleVideoRequestMs = 0;
        bool yuv420Fallback = false;
#endif
        AndroidAudioEngine audio;
        VideoReassembler reassembler;

        std::atomic<bool> stopFlag{false};
        std::atomic<bool> firstFrameRendered{false};
        std::atomic<uint32_t> presentedFrameId{0};
        std::atomic<bool> sessionActive{true};

        std::mutex frameQueueMutex;
        std::condition_variable frameQueueCv;
        std::deque<AssembledVideoFrame> frameQueue;
#if defined(__ANDROID__)
        std::optional<osmium::proto::VideoChunkHeader> decoderHint; // guarded by frameQueueMutex
#endif
        osmium::VideoDecodeGate<AssembledVideoFrame> decodeGate;

        std::mutex eventMutex;
        std::deque<QueuedEvent> eventQueue;
        uint32_t lastRumbleSequence = 0;

        SessionDiagnostics diagnostics;
        std::atomic<uint32_t> receivedFrames{0};
        std::atomic<uint32_t> droppedFrames{0};
        std::atomic<uint32_t> fps{0};
        std::atomic<uint32_t> bitrateKbps{0};
        std::atomic<uint32_t> decodeTimeUs{0};
        std::atomic<uint32_t> colorFlags{0};
        std::atomic<uint64_t> bytesRecvWindow{0};
        std::atomic<uint32_t> renderedFramesWindow{0};
        std::atomic<uint32_t> micSeqCounter{1};
        std::atomic<uint32_t> actionSeqCounter{1};
        std::atomic<uint32_t> inputBackendRequest{0};

        // Keys/buttons this client has sent down; mirrored to the host in InputStateSync snapshots
        // so a lost release can never leave the host stuck.
        std::mutex inputStateMutex;
        uint8_t heldMouseButtons = 0;
        uint16_t mousePressIds[osmium::proto::kMouseButtonCount]{};
        uint8_t heldKeys[32] = {};
        uint16_t heldKeyScan[256] = {};
        uint8_t heldKeyExt[256] = {};
        uint64_t nextInputSyncMs = 0;
        uint8_t inputSyncBurst = 0;
        std::atomic<uint64_t> lastIdrRequestMs{0};
        // While the first keyframe NACK round trip is in flight, hold off competing IDR requests;
        // the host repairs the missing chunks without encoding a new keyframe.
        std::atomic<uint64_t> activeKeyNackUntilMs{0};
        std::atomic<uint32_t> idrRetryCount{0};
        std::atomic<uint64_t> lastVideoChunkMs{0};
        std::atomic<uint64_t> lastRecvAnyPktMs{0};
        osmium::recovery::SessionHealth health;
        std::atomic<bool> interrupted{false};
        std::atomic<bool> recoverDecoder{false};
        std::atomic<uint64_t> lastRenderedMs{0};
        std::atomic<bool> resetReassembler{false};
        std::atomic<bool> hasLastAbsMouse{false};
        std::atomic<float> lastAbsMouseX{0.5f};
        std::atomic<float> lastAbsMouseY{0.5f};

        std::thread recvThread;
        std::thread audioRecvThread;
        std::thread decodeThread;

        uint16_t AllocateActionSeq()
        {
            uint32_t v = actionSeqCounter.fetch_add(1, std::memory_order_relaxed);
            uint16_t s = static_cast<uint16_t>(v & 0xFFFFU);
            if (s == 0)
            {
                v = actionSeqCounter.fetch_add(1, std::memory_order_relaxed);
                s = static_cast<uint16_t>(v & 0xFFFFU);
                if (s == 0) s = 1;
            }
            return s;
        }

        void SendMustExecuteAction(osmium::proto::AppPacketType type, void* payload, size_t payloadLen)
        {
            if (!transport || !payload || payloadLen < sizeof(osmium::proto::AppPacketHeader)) return;
            auto* hdr = reinterpret_cast<osmium::proto::AppPacketHeader*>(payload);
            hdr->flags |= osmium::proto::kAppFlagHasActionSeq;
            hdr->reserved = AllocateActionSeq();
            transport->SendEncrypted(type, payload, payloadLen);
            if (!transport->IsKcpActive() &&
                transport->GetRoute() != static_cast<int32_t>(TransportRoute::CloudRelay))
            {
                transport->SendEncrypted(type, payload, payloadLen);
            }
        }

#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
        bool RejectIncompatibleVideoFormat(uint8_t frameColorFlags, bool yuv444DecodeFailed)
        {
            const bool hdr = (frameColorFlags & osmium::proto::kVideoFlagHdr) != 0;
            const bool yuv444 = (frameColorFlags & osmium::proto::kVideoFlagYuv444) != 0;
            if (!hdr && !yuv444) return false;

            std::lock_guard<std::mutex> lock(videoParamsMutex);
#if defined(OSMIUM_IOS_CLIENT)
            const bool allowHdr = config.enableHdr != 0;
#else
            const bool allowHdr = false;
#endif
            if (yuv444 && yuv444DecodeFailed && config.enableYuv444 && !yuv420Fallback)
            {
                LOGW("Decoder failed on YUV 4:4:4; requesting YUV 4:2:0 from the host");
                yuv420Fallback = true;
                lastCompatibleVideoRequestMs = 0;
            }
            const bool allowYuv444 = config.enableYuv444 && !yuv420Fallback;
            if ((!hdr || allowHdr) && (!yuv444 || allowYuv444)) return false;

            const uint64_t nowMs = MobileTransport::NowMillis();
            if (lastCompatibleVideoRequestMs != 0 && nowMs - lastCompatibleVideoRequestMs < 1500)
                return true;
            lastCompatibleVideoRequestMs = nowMs;
            osmium::proto::ControlVideoParamsPayload params{};
            params.targetWidth = -1;
            params.targetHeight = -1;
            params.enableHdr = allowHdr;
            params.enableYuv444 = allowYuv444;
            SendMustExecuteAction(osmium::proto::AppPacketType::ControlVideoParams, &params, sizeof(params));
            return true;
        }
#endif

        // Caller holds inputStateMutex.
        void ScheduleInputSyncBurstLocked()
        {
            inputSyncBurst = 2;
            nextInputSyncMs = std::min<uint64_t>(nextInputSyncMs, MobileTransport::NowMillis() + 40ULL);
        }

        void MaybeSendInputStateSync(uint64_t nowMs)
        {
            if (!transport) return;
            osmium::proto::InputStateSyncPayload sync{};
            sync.hdr.type = static_cast<uint8_t>(osmium::proto::AppPacketType::InputStateSync);
            {
                std::lock_guard<std::mutex> il(inputStateMutex);
                if (nowMs < nextInputSyncMs) return;
                bool anyHeld = heldMouseButtons != 0;
                for (uint8_t b : heldKeys) anyHeld = anyHeld || b != 0;
                uint64_t intervalMs = anyHeld ? 250ULL : 1000ULL;
                if (inputSyncBurst > 0 && --inputSyncBurst > 0) intervalMs = 110ULL;
                nextInputSyncMs = nowMs + intervalMs;
                sync.lastActionSeq = static_cast<uint16_t>(
                    (actionSeqCounter.load(std::memory_order_relaxed) - 1U) & 0xFFFFU);
                sync.mouseButtons = heldMouseButtons;
                std::memcpy(sync.heldKeys, heldKeys, sizeof(sync.heldKeys));
            }
            transport->SendEncrypted(osmium::proto::AppPacketType::InputStateSync, &sync, sizeof(sync));
        }

        void RequestIdr(uint64_t minGapMs, bool useBackoff = true,
                        const AssembledVideoFrame* rejectedFrame = nullptr)
        {
            uint64_t nowMs = MobileTransport::NowMillis();
            if (minGapMs > 0 && nowMs < activeKeyNackUntilMs.load(std::memory_order_relaxed))
            {
                return;
            }
            const uint64_t rttMs = transport ? static_cast<uint64_t>(transport->GetLastRttMs()) : 0ULL;
            uint64_t effectiveGap = minGapMs;
            if (minGapMs > 0)
            {
                const uint64_t rttFloor = std::clamp<uint64_t>(rttMs + 140ULL, minGapMs, 950ULL);
                effectiveGap = std::max(minGapMs, rttFloor);
            }
            if (useBackoff && effectiveGap > 0)
            {
                const uint32_t retries = idrRetryCount.load(std::memory_order_relaxed);
                if (retries == 1) effectiveGap = std::max<uint64_t>(effectiveGap + 200ULL, 450ULL);
                else if (retries == 2) effectiveGap = std::max<uint64_t>(effectiveGap * 2ULL, 750ULL);
                else if (retries >= 3) effectiveGap = std::max<uint64_t>(effectiveGap * 2ULL, 1100ULL);
            }
            uint64_t last = lastIdrRequestMs.load(std::memory_order_relaxed);
            if (last != 0 && nowMs - last < effectiveGap) return;
            if (!lastIdrRequestMs.compare_exchange_strong(last, nowMs, std::memory_order_relaxed)) return;
            if (useBackoff)
            {
                idrRetryCount.fetch_add(1, std::memory_order_relaxed);
            }
            if (diagnostics.enabled.load(std::memory_order_relaxed))
                diagnostics.idrRequests.fetch_add(1, std::memory_order_relaxed);
            osmium::proto::VideoDecoderFailurePayload idrReq{};
            size_t requestSize = sizeof(idrReq.hdr);
            if (rejectedFrame)
            {
                idrReq.hdr.flags = osmium::proto::kVideoIdrFlagDecoderFailure;
                idrReq.frameId = rejectedFrame->frameId;
                idrReq.width = rejectedFrame->width;
                idrReq.height = rejectedFrame->height;
                requestSize = sizeof(idrReq);
            }
            transport->SendEncrypted(osmium::proto::AppPacketType::VideoIdrRequest, &idrReq, requestSize);
            if (!transport->IsKcpActive() &&
                transport->GetRoute() != static_cast<int32_t>(TransportRoute::CloudRelay))
            {
                transport->SendEncrypted(osmium::proto::AppPacketType::VideoIdrRequest, &idrReq, requestSize);
            }
        }

        void ResetVideoPipelineForRecovery(bool hardRebuildDecoder)
        {
            if (diagnostics.enabled.load(std::memory_order_relaxed))
            {
                diagnostics.pipelineRecoveries.fetch_add(1, std::memory_order_relaxed);
                if (hardRebuildDecoder) diagnostics.hardRecoveries.fetch_add(1, std::memory_order_relaxed);
            }
            {
                std::lock_guard<std::mutex> lock(frameQueueMutex);
                frameQueue.clear();
#if defined(__ANDROID__)
                decoderHint.reset();
#endif
                decodeGate.Reset();
            }
            resetReassembler.store(true, std::memory_order_release);
            decoder.RecoverCodec(hardRebuildDecoder);
            idrRetryCount.store(0, std::memory_order_relaxed);
            lastIdrRequestMs.store(0, std::memory_order_relaxed);
            RequestIdr(0, false);
        }

        void PushEvent(int32_t type, int32_t flags, const uint8_t* data, size_t len)
        {
            std::lock_guard<std::mutex> lock(eventMutex);
            if (eventQueue.size() > 256)
            {
                eventQueue.pop_front();
            }
            QueuedEvent ev;
            ev.type = type;
            ev.flags = flags;
            if (data && len > 0) ev.payload.assign(data, data + len);
            eventQueue.push_back(std::move(ev));
        }

        void PushStringEvent(int32_t type, const std::string& s, int32_t flags = 0)
        {
            PushEvent(type, flags, reinterpret_cast<const uint8_t*>(s.data()), s.size());
        }
    };

    void RecvLoop(MobileSessionContext* ctx)
    {
        RaiseThreadPriority(-10);
        osmium::relaypath::VideoPingSampler videoPing;
        uint64_t lastMuxAudioPingMs = 0;
        uint64_t lastStatsMs = MobileTransport::NowMillis();
        uint64_t lastStalePurgeMs = lastStatsMs;
        uint64_t lastKeyNackCheckMs = lastStatsMs;
        uint64_t lastRxMs = lastStatsMs;
        ctx->lastRenderedMs.store(lastStatsMs, std::memory_order_relaxed);
        std::vector<uint8_t> plain;
        
        ctx->RequestIdr(0, false);

        while (!ctx->stopFlag.load(std::memory_order_acquire))
        {
            if (ctx->resetReassembler.exchange(false, std::memory_order_acq_rel))
            {
                ctx->reassembler.Reset();
            }

            uint64_t nowMs = MobileTransport::NowMillis();
            ctx->MaybeSendInputStateSync(nowMs);

            if (nowMs - lastKeyNackCheckMs >= 15ULL &&
                ctx->transport->GetRoute() != static_cast<int32_t>(TransportRoute::CloudRelay))
            {
                lastKeyNackCheckMs = nowMs;
                osmium::proto::VideoKeyChunkNackPayload nack{};
                bool firstAttempt = false;
                const uint32_t rttMs = ctx->transport->GetLastRttMs();
                const bool lan = ctx->transport->GetRoute() == static_cast<int32_t>(TransportRoute::LanIPv4);
                const size_t nackBytes = ctx->reassembler.CollectKeyframeNack(nowMs, rttMs, nack, firstAttempt, lan);
                if (nackBytes > 0)
                {
                    if (ctx->diagnostics.enabled.load(std::memory_order_relaxed))
                        ctx->diagnostics.keyframeNacks.fetch_add(1, std::memory_order_relaxed);
                    ctx->transport->SendEncrypted(osmium::proto::AppPacketType::VideoKeyChunkNack, &nack, nackBytes);
                    if (firstAttempt)
                    {
                        ctx->activeKeyNackUntilMs.store(
                            nowMs + std::clamp<uint64_t>(static_cast<uint64_t>(rttMs) + 220ULL, 260ULL, 650ULL),
                            std::memory_order_relaxed);
                    }
                }
            }

            if (videoPing.Due(nowMs))
                videoPing.Send(*ctx->transport, nowMs, MobileTransport::NowMicros(),
                               ctx->receivedFrames.load(std::memory_order_relaxed));

            if (!ctx->audioTransport.load(std::memory_order_acquire) &&
                nowMs - lastMuxAudioPingMs >= 300ULL)
            {
                lastMuxAudioPingMs = nowMs;
                uint16_t lossPermille = 0, jitterMs = 0, bufferMs = 0;
                ctx->audio.GetAudioTelemetry(lossPermille, jitterMs, bufferMs);
                osmium::proto::AudioPingPongPayload report{};
                report.hdr.flags = osmium::proto::kAudioPingFlagHasTelemetry;
                report.hdr.reserved = jitterMs;
                report.clientTimeUs = MobileTransport::NowMicros();
                report.audioLossPermille = lossPermille;
                report.playoutBufferMs = bufferMs;
                ctx->transport->SendEncrypted(osmium::proto::AppPacketType::AudioPing, &report, sizeof(report));
            }

            // Update 1-second stats window
            if (nowMs - lastStatsMs >= 1000ULL)
            {
                uint64_t dtMs = std::max<uint64_t>(1, nowMs - lastStatsMs);
                uint64_t bytes = ctx->bytesRecvWindow.exchange(0, std::memory_order_relaxed);
                uint32_t rendered = ctx->renderedFramesWindow.exchange(0, std::memory_order_relaxed);
                ctx->bitrateKbps.store(static_cast<uint32_t>((bytes * 8ULL) / dtMs), std::memory_order_relaxed);
                ctx->fps.store(static_cast<uint32_t>((rendered * 1000ULL + dtMs / 2) / dtMs), std::memory_order_relaxed);
                lastStatsMs = nowMs;
            }

            const auto route = static_cast<TransportRoute>(ctx->transport->GetRoute());
            bool routeMayRecover = route == TransportRoute::CloudRelay;
#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
            routeMayRecover = routeMayRecover || ((route == TransportRoute::PublicIPv6 || route == TransportRoute::P2pIPv4) &&
                ctx->transport->IsAutomaticRelayFallbackEnabled() &&
                (ctx->transport->GetPeerCaps() & osmium::proto::kPeerCapDirectRecovery) != 0);
#endif
            const auto timeoutMs = routeMayRecover ? 35000ULL : 20000ULL;
            if (nowMs - lastRxMs > timeoutMs)
            {
                ctx->sessionActive.store(false, std::memory_order_release);
                ctx->PushStringEvent(4, "Connection timed out", 1);
                break;
            }

            int r = ctx->transport->ReceiveEncrypted(plain, 8);
            if (r < 0)
            {
                ctx->sessionActive.store(false, std::memory_order_release);
                ctx->PushStringEvent(4, "Transport closed", 1);
                break;
            }

            nowMs = MobileTransport::NowMillis();
            if (nowMs - lastStalePurgeMs >= 40ULL)
            {
                lastStalePurgeMs = nowMs;
                if (ctx->reassembler.PurgeStale(nowMs, ctx->transport->GetLastRttMs()))
                {
                    ctx->droppedFrames.fetch_add(1, std::memory_order_relaxed);
                }
            }

            if (r == 0 || plain.size() < sizeof(osmium::proto::AppPacketHeader)) continue;

            // Drain up to 32 immediately available packets per burst with zero poll()/clock syscalls.
            bool ended = false;
            for (int burst = 0; burst < 32 && !ctx->stopFlag.load(std::memory_order_acquire); ++burst)
            {
                if (burst > 0)
                {
                    if (ctx->resetReassembler.exchange(false, std::memory_order_acq_rel))
                    {
                        ctx->reassembler.Reset();
                    }
                    r = ctx->transport->ReceiveEncrypted(plain, 0);
                    if (r < 0)
                    {
                        ctx->sessionActive.store(false, std::memory_order_release);
                        ctx->PushStringEvent(4, "Transport closed", 1);
                        ended = true;
                        break;
                    }
                    if (r == 0 || plain.size() < sizeof(osmium::proto::AppPacketHeader)) break;
                }

                lastRxMs = nowMs;
                ctx->lastRecvAnyPktMs.store(nowMs, std::memory_order_relaxed);
                ctx->bytesRecvWindow.fetch_add(plain.size(), std::memory_order_relaxed);

                auto type = static_cast<osmium::proto::AppPacketType>(plain[0]);

                const bool isVideoData = type == osmium::proto::AppPacketType::VideoChunk &&
                    plain.size() > sizeof(osmium::proto::VideoChunkHeader);
                const bool isVideoParity = type == osmium::proto::AppPacketType::VideoFecChunk &&
                    plain.size() > sizeof(osmium::proto::VideoFecHeader);
                if (isVideoData || isVideoParity)
                {
                    if (isVideoData && ctx->firstVideoChunkMs.load(std::memory_order_relaxed) == UINT32_MAX)
                    {
                        ctx->firstVideoChunkMs.store(ctx->SessionElapsedMs(MobileTransport::NowMillis()),
                                                     std::memory_order_relaxed);
#if defined(__ANDROID__)
                        // Copy only the first video header. Vendor codec calls
                        // must not block the receiver or the reassembly queue.
                        const auto* header = reinterpret_cast<const osmium::proto::VideoChunkHeader*>(plain.data());
                        if (header->isKeyFrame && header->totalChunks > 1)
                        {
                            {
                                std::lock_guard<std::mutex> lock(ctx->frameQueueMutex);
                                ctx->decoderHint = *header;
                            }
                            ctx->frameQueueCv.notify_one();
                        }
#endif
                    }
                    const bool logVideo = ctx->diagnostics.enabled.load(std::memory_order_relaxed);
                    if (logVideo)
                    {
                        auto& count = isVideoData ? ctx->diagnostics.videoPackets : ctx->diagnostics.parityPackets;
                        count.fetch_add(1, std::memory_order_relaxed);
                    }
                    ctx->lastVideoChunkMs.store(nowMs, std::memory_order_relaxed);
                    AssembledVideoFrame frame;
                    const bool assembled = isVideoData
                        ? ctx->reassembler.PushChunk(
                              reinterpret_cast<const osmium::proto::VideoChunkHeader*>(plain.data()),
                              plain.data() + sizeof(osmium::proto::VideoChunkHeader),
                              plain.size() - sizeof(osmium::proto::VideoChunkHeader),
                              nowMs,
                              frame)
                        : ctx->reassembler.PushParity(
                              reinterpret_cast<const osmium::proto::VideoFecHeader*>(plain.data()),
                              plain.data() + sizeof(osmium::proto::VideoFecHeader),
                              plain.size() - sizeof(osmium::proto::VideoFecHeader),
                              nowMs,
                              frame);
                    if (assembled)
                    {
                        if (frame.isKeyFrame && ctx->firstKeyframeMs.load(std::memory_order_relaxed) == UINT32_MAX)
                            ctx->firstKeyframeMs.store(ctx->SessionElapsedMs(MobileTransport::NowMillis()),
                                                       std::memory_order_relaxed);
                        if (logVideo && frame.isKeyFrame)
                            ctx->diagnostics.completedKeyframes.fetch_add(1, std::memory_order_relaxed);
                        ctx->receivedFrames.fetch_add(1, std::memory_order_relaxed);
                        ctx->colorFlags.store(frame.colorFlags, std::memory_order_relaxed);
                        uint32_t queueDropped;
                        {
                            std::lock_guard<std::mutex> ql(ctx->frameQueueMutex);
                            queueDropped = ctx->decodeGate.Enqueue(ctx->frameQueue, std::move(frame));
                        }
                        if (queueDropped)
                        {
                            ctx->droppedFrames.fetch_add(queueDropped, std::memory_order_relaxed);
                        }
                        ctx->frameQueueCv.notify_one();
                    }
                }
                else if (type == osmium::proto::AppPacketType::HostStatusJson &&
                         plain.size() > sizeof(osmium::proto::AppPacketHeader))
                {
                    ctx->PushEvent(
                        2,
                        0,
                        plain.data() + sizeof(osmium::proto::AppPacketHeader),
                        plain.size() - sizeof(osmium::proto::AppPacketHeader));
                }
                else if (type == osmium::proto::AppPacketType::HostDisplaySettings &&
                         plain.size() > sizeof(osmium::proto::AppPacketHeader) &&
                         plain.size() <= osmium::proto::kMaxVideoChunkPayload &&
                         (ctx->transport->GetPeerCaps() & osmium::proto::kPeerCapSystemDisplaySettings) != 0)
                {
                    ctx->PushEvent(
                        kHostDisplaySettingsEvent,
                        0,
                        plain.data() + sizeof(osmium::proto::AppPacketHeader),
                        plain.size() - sizeof(osmium::proto::AppPacketHeader));
                }
                else if (type == osmium::proto::AppPacketType::HostTextFocus &&
                         plain.size() >= sizeof(osmium::proto::HostTextFocusPayload))
                {
                    ctx->PushEvent(
                        6,
                        0,
                        plain.data() + sizeof(osmium::proto::AppPacketHeader),
                        sizeof(osmium::proto::HostTextFocusPayload) - sizeof(osmium::proto::AppPacketHeader));
                }
                else if (type == osmium::proto::AppPacketType::HostGamepadRumble &&
                         plain.size() >= sizeof(osmium::proto::HostGamepadRumblePayload))
                {
                    const auto* rumble = reinterpret_cast<const osmium::proto::HostGamepadRumblePayload*>(plain.data());
                    if (rumble->controllerIndex == 0 &&
                        static_cast<int32_t>(rumble->sequence - ctx->lastRumbleSequence) > 0)
                    {
                        ctx->lastRumbleSequence = rumble->sequence;
                        const uint8_t motors[] = {rumble->leftMotor, rumble->rightMotor};
                        ctx->PushEvent(9, 0, motors, sizeof(motors));
                    }
                }
                else if (type == osmium::proto::AppPacketType::HostCursorShape &&
                         plain.size() >= sizeof(osmium::proto::HostCursorShapePayload))
                {
                    const auto* cs = reinterpret_cast<const osmium::proto::HostCursorShapePayload*>(plain.data());
                    ctx->PushEvent(8, static_cast<int32_t>(cs->shapeId), nullptr, 0);
                }
                else if (type == osmium::proto::AppPacketType::Pong &&
                         plain.size() >= sizeof(osmium::proto::PingPongPayload))
                {
                    const auto* pong = reinterpret_cast<const osmium::proto::PingPongPayload*>(plain.data());
                    const uint64_t nowUs = MobileTransport::NowMicros();
                    if (ctx->transport->RecordPongRtt(pong->timestampUs, nowUs, pong->hdr.flags, pong->hdr.reserved))
                    {
                        ctx->health.Pong(MobileTransport::NowMillis(), pong->hdr.flags, pong->hdr.reserved);
                        const uint64_t rttUs = nowUs - pong->timestampUs;
                        if (pong->hostTimeUs > 0)
                        {
                            const int64_t midClientUs = static_cast<int64_t>(pong->timestampUs + (rttUs / 2ULL));
                            ctx->audio.RecordClockOffset(
                                midClientUs - static_cast<int64_t>(pong->hostTimeUs),
                                static_cast<uint32_t>(std::min<uint64_t>(rttUs, UINT32_MAX)));
                        }
                    }
                }
                else if (type == osmium::proto::AppPacketType::AudioPong &&
                         plain.size() >= sizeof(osmium::proto::AudioPingPongPayload))
                {
                    const auto* pong = reinterpret_cast<const osmium::proto::AudioPingPongPayload*>(plain.data());
                    const uint64_t nowUs = MobileTransport::NowMicros();
                    if (nowUs >= pong->clientTimeUs && pong->hostTimeUs > 0)
                    {
                        const uint64_t rttUs = nowUs - pong->clientTimeUs;
                        const auto offset = static_cast<int64_t>(pong->clientTimeUs + rttUs / 2) -
                            static_cast<int64_t>(pong->hostTimeUs);
                        ctx->audio.RecordClockOffset(offset, static_cast<uint32_t>(std::min<uint64_t>(rttUs, UINT32_MAX)));
                    }
                }
                else if (type == osmium::proto::AppPacketType::AudioFrame &&
                         plain.size() >= sizeof(osmium::proto::AudioFrameHeader))
                {
                    ctx->health.Audio(MobileTransport::NowMillis());
                    if (ctx->config.enableAudio != 0)
                    {
                        const auto* hdr = reinterpret_cast<const osmium::proto::AudioFrameHeader*>(plain.data());
                        const size_t primaryEnd = sizeof(osmium::proto::AudioFrameHeader) + hdr->payloadBytes;
                        if (plain.size() >= primaryEnd)
                        {
                            const uint8_t* redPtr = nullptr;
                            uint16_t redLen = 0;
                            if ((hdr->hdr.flags & osmium::proto::kAudioFlagHasPrevRedundant) != 0 &&
                                hdr->redundantBytes > 0 &&
                                plain.size() >= primaryEnd + hdr->redundantBytes)
                            {
                                redPtr = plain.data() + primaryEnd;
                                redLen = hdr->redundantBytes;
                            }
                            const auto earlierBytes = redLen > 0
                                ? osmium::proto::EarlierAudioRepairBytes(*hdr, plain.size()) : uint16_t{0};
                            ctx->audio.PushOpusFrame(
                                plain.data() + sizeof(osmium::proto::AudioFrameHeader),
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
                }
                else if (type == osmium::proto::AppPacketType::AuxData &&
                         plain.size() > sizeof(osmium::proto::AppPacketHeader))
                {
                    ctx->PushEvent(
                        3,
                        0,
                        plain.data() + sizeof(osmium::proto::AppPacketHeader),
                        plain.size() - sizeof(osmium::proto::AppPacketHeader));
                }
                else if (type == osmium::proto::AppPacketType::Disconnect)
                {
                    ctx->sessionActive.store(false, std::memory_order_release);
                    std::string reason = "Host disconnected";
                    if (plain.size() > sizeof(osmium::proto::AppPacketHeader))
                    {
                        const size_t n = std::min<size_t>(plain.size() - sizeof(osmium::proto::AppPacketHeader), 256);
                        std::string payload(reinterpret_cast<const char*>(plain.data() + sizeof(osmium::proto::AppPacketHeader)), n);
                        while (!payload.empty() && payload.back() == '\0') payload.pop_back();
                        if (!payload.empty()) reason = std::move(payload);
                    }
                    ctx->PushStringEvent(4, reason);
                    ended = true;
                    break;
                }
            }
            if (ended) break;
        }
    }

    void AudioRecvLoop(MobileSessionContext* ctx, MobileTransport* audioTransport)
    {
        if (!ctx || !audioTransport) return;
        // Strictly below video RecvLoop (-10) and DecodeLoop (-6) so audio can NEVER starve video.
        RaiseThreadPriority(-4);
        std::vector<uint8_t> plain;
        uint64_t lastAudioPingMs = 0;

        while (!ctx->stopFlag.load(std::memory_order_acquire))
        {
            if (ctx->audioTransport.load(std::memory_order_acquire) != audioTransport) break;

            const uint64_t nowMs = MobileTransport::NowMillis();
            if (nowMs - lastAudioPingMs >= 300ULL)
            {
                lastAudioPingMs = nowMs;
                uint16_t lossPermille = 0, jitterMs = 0, bufferMs = 0;
                ctx->audio.GetAudioTelemetry(lossPermille, jitterMs, bufferMs);

                osmium::proto::AudioPingPongPayload ping{};
                ping.hdr.flags = osmium::proto::kAudioPingFlagHasTelemetry;
                ping.hdr.reserved = jitterMs;
                ping.clientTimeUs = MobileTransport::NowMicros();
                ping.hostTimeUs = 0;
                ping.audioLossPermille = lossPermille;
                ping.playoutBufferMs = bufferMs;
                audioTransport->SendEncrypted(osmium::proto::AppPacketType::AudioPing, &ping, sizeof(ping));
            }

            int r = audioTransport->ReceiveEncrypted(plain, 15);
            if (r < 0)
            {
                // Independent audio channel error/close NEVER terminates the video session!
                LOGW("Mobile independent audio channel ended; video session remains active");
                break;
            }
            if (r == 0 || plain.size() < sizeof(osmium::proto::AppPacketHeader)) continue;

            for (int burst = 0; burst < 32 && !ctx->stopFlag.load(std::memory_order_acquire); ++burst)
            {
                if (burst > 0)
                {
                    r = audioTransport->ReceiveEncrypted(plain, 0);
                    if (r <= 0 || plain.size() < sizeof(osmium::proto::AppPacketHeader)) break;
                }

                auto type = static_cast<osmium::proto::AppPacketType>(plain[0]);
                if (type == osmium::proto::AppPacketType::AudioFrame &&
                    plain.size() >= sizeof(osmium::proto::AudioFrameHeader))
                {
                    ctx->health.Audio(MobileTransport::NowMillis());
                    if (ctx->config.enableAudio != 0)
                    {
                        const auto* hdr = reinterpret_cast<const osmium::proto::AudioFrameHeader*>(plain.data());
                        const size_t primaryEnd = sizeof(osmium::proto::AudioFrameHeader) + hdr->payloadBytes;
                        if (plain.size() >= primaryEnd)
                        {
                            const uint8_t* redPtr = nullptr;
                            uint16_t redLen = 0;
                            if ((hdr->hdr.flags & osmium::proto::kAudioFlagHasPrevRedundant) != 0 &&
                                hdr->redundantBytes > 0 &&
                                plain.size() >= primaryEnd + hdr->redundantBytes)
                            {
                                redPtr = plain.data() + primaryEnd;
                                redLen = hdr->redundantBytes;
                            }
                            const auto earlierBytes = redLen > 0
                                ? osmium::proto::EarlierAudioRepairBytes(*hdr, plain.size()) : uint16_t{0};
                            ctx->audio.PushOpusFrame(
                                plain.data() + sizeof(osmium::proto::AudioFrameHeader),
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
                }
                else if (type == osmium::proto::AppPacketType::AudioPong &&
                         plain.size() >= sizeof(osmium::proto::AudioPingPongPayload))
                {
                    const auto* pong = reinterpret_cast<const osmium::proto::AudioPingPongPayload*>(plain.data());
                    const uint64_t nowUs = MobileTransport::NowMicros();
                    if (nowUs >= pong->clientTimeUs)
                    {
                        const uint64_t rttUs = nowUs - pong->clientTimeUs;
                        audioTransport->RecordRttMs(static_cast<uint32_t>(rttUs / 1000ULL));
                        if (pong->hostTimeUs > 0)
                        {
                            const int64_t midClientUs = static_cast<int64_t>(pong->clientTimeUs + (rttUs / 2ULL));
                            ctx->audio.RecordClockOffset(
                                midClientUs - static_cast<int64_t>(pong->hostTimeUs),
                                static_cast<uint32_t>(std::min<uint64_t>(rttUs, UINT32_MAX)));
                        }
                    }
                }
                else if (type == osmium::proto::AppPacketType::Disconnect)
                {
                    return;
                }
            }
        }
    }

    void DecodeLoop(MobileSessionContext* ctx)
    {
        RaiseThreadPriority(-6);
#if defined(__ANDROID__)
        if (!ctx->stopFlag.load(std::memory_order_acquire) &&
            ctx->firstVideoChunkMs.load(std::memory_order_relaxed) == UINT32_MAX)
            ctx->decoder.PrecreateCodec(ctx->config.codecPreference);
#endif
        uint32_t firstDecodeMs = UINT32_MAX;
        uint64_t lastWatchdogRecoverMs = 0;
        uint32_t watchdogRecoverCount = 0;
        uint64_t lastSurfaceRebindReqMs = 0;
        uint64_t lastBacklogIdrMs = 0;
#if defined(__ANDROID__) || defined(OSMIUM_OHOS_CLIENT)
        uint64_t lastDecodeFailureReportMs = 0;
#endif
#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
        uint64_t lastDecodableFrameMs = 0;
        struct FrameStamp
        {
            uint64_t captureUs;
            uint32_t id;
        };
        std::array<FrameStamp, 32> submitted{};
        size_t nextStamp = 0;
        const auto discardIncompatibleFrame = [&](uint8_t frameColorFlags, bool yuv444DecodeFailed)
        {
            if (!ctx->RejectIncompatibleVideoFormat(frameColorFlags, yuv444DecodeFailed)) return false;
            ctx->decoder.ResyncAtNextKeyFrame();
            {
                std::lock_guard<std::mutex> lock(ctx->frameQueueMutex);
                ctx->decodeGate.RequireKeyframe();
            }
            ctx->RequestIdr(220);
            return true;
        };
#endif
        bool needsVideoAfterLinkGap = false;
        int pendingPollMs = 1;

        auto onRendered = [&](uint32_t rendered, uint32_t decUs, uint64_t renderedCaptureUs, bool resetIdrBackoff)
        {
            if (rendered == 0) return;
#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
            for (size_t i = 0; i < submitted.size(); ++i)
            {
                const auto& stamp = submitted[(nextStamp - 1 - i) % submitted.size()];
                if (!stamp.id) break;
                if (stamp.captureUs != renderedCaptureUs) continue;
                ctx->presentedFrameId.store(stamp.id, std::memory_order_release);
                break;
            }
#endif
            const uint64_t nowUs = MobileTransport::NowMicros();
            if (renderedCaptureUs > 0)
            {
                ctx->audio.NotifyVideoFrameRendered(renderedCaptureUs, nowUs);
            }
            const uint64_t nowMs = nowUs / 1000ULL;
            ctx->lastRenderedMs.store(nowMs, std::memory_order_relaxed);
            needsVideoAfterLinkGap = false;
            if (resetIdrBackoff)
            {
                ctx->idrRetryCount.store(0, std::memory_order_relaxed);
            }
            watchdogRecoverCount = 0;
            ctx->decodeTimeUs.store(decUs, std::memory_order_relaxed);
            ctx->renderedFramesWindow.fetch_add(rendered, std::memory_order_relaxed);
            if (ctx->diagnostics.enabled.load(std::memory_order_relaxed))
                ctx->diagnostics.renderedFrames.fetch_add(rendered, std::memory_order_relaxed);
            if (!ctx->firstFrameRendered.exchange(true, std::memory_order_acq_rel))
            {
                // Keep the original four offsets first. Android appends the
                // codec startup milestones for the instance that rendered.
#if defined(__ANDROID__)
                const auto codec = ctx->decoder.GetStartupTiming();
#endif
                const uint32_t timing[] = {
                    ctx->firstVideoChunkMs.load(std::memory_order_relaxed),
                    ctx->firstKeyframeMs.load(std::memory_order_relaxed),
                    firstDecodeMs,
                    ctx->SessionElapsedMs(nowMs),
#if defined(__ANDROID__)
                    ctx->SessionElapsedMs(codec.createMs),
                    ctx->SessionElapsedMs(codec.createdMs),
                    ctx->SessionElapsedMs(codec.readyMs),
                    ctx->SessionElapsedMs(codec.firstInputMs),
#endif
                };
                ctx->PushEvent(1, 0, reinterpret_cast<const uint8_t*>(timing), sizeof(timing));
            }
        };

        while (!ctx->stopFlag.load(std::memory_order_acquire))
        {
            AssembledVideoFrame frame;
            bool hasFrame = false;
            bool gateWaiting = false;
            size_t queuedAfterPop = 0;
            uint32_t queuedHead = 0;
            uint64_t queueSpanMs = 0;
            uint32_t gateDropped = 0;
            const uint64_t rttMs = static_cast<uint64_t>(ctx->transport->GetLastRttMs());
            const uint64_t reorderGraceMs =
                std::clamp<uint64_t>(rttMs / 2ULL + 25ULL, 25ULL, 140ULL);
            const int waitMs = ctx->decoder.HasInFlightFrames() ? pendingPollMs : 30;
            {
                std::unique_lock<std::mutex> lock(ctx->frameQueueMutex);
                ctx->frameQueueCv.wait_for(
                    lock,
                    std::chrono::milliseconds(waitMs),
                    [ctx] {
#if defined(__ANDROID__)
                        if (ctx->decoderHint) return true;
#endif
                        return !ctx->frameQueue.empty() || ctx->stopFlag.load(std::memory_order_acquire);
                    });
                if (ctx->stopFlag.load(std::memory_order_acquire)) break;
#if defined(__ANDROID__)
                if (ctx->decoderHint)
                {
                    const auto hint = *ctx->decoderHint;
                    ctx->decoderHint.reset();
                    // A complete queued frame takes priority over preparation.
                    if (ctx->frameQueue.empty() && !ctx->recoverDecoder.load())
                    {
                        lock.unlock();
                        ctx->decoder.PrepareKeyframe(hint);
                        continue;
                    }
                }
#endif
                hasFrame = ctx->decodeGate.SelectNext(
                    ctx->frameQueue, MobileTransport::NowMillis(), gateDropped, frame, reorderGraceMs);
                gateWaiting = ctx->decodeGate.waitingForKeyframe;
                queuedAfterPop = ctx->frameQueue.size();
                if (queuedAfterPop) queuedHead = ctx->frameQueue.front().frameId;
                if (ctx->frameQueue.size() >= 2 &&
                    ctx->frameQueue.back().captureTimeUs > ctx->frameQueue.front().captureTimeUs)
                {
                    queueSpanMs =
                        (ctx->frameQueue.back().captureTimeUs - ctx->frameQueue.front().captureTimeUs) / 1000ULL;
                }
            }
            if (gateDropped != 0)
            {
                ctx->droppedFrames.fetch_add(gateDropped, std::memory_order_relaxed);
            }

            if (ctx->decoder.ConsumeSurfaceStale() || !ctx->decoder.HasSurface())
            {
                const uint64_t nowMs = MobileTransport::NowMillis();
                if (nowMs - lastSurfaceRebindReqMs >= 1000ULL)
                {
                    lastSurfaceRebindReqMs = nowMs;
                    LOGW("Video surface missing/stale; requesting SurfaceProducer rebind");
                    ctx->PushEvent(7, 0, nullptr, 0);
                }
            }

            // Trigger backlog-catchup IDR only on genuine time-span latency buildup (>= 250ms) or
            // near-full queue, with a long cooldown so high-FPS hosts (e.g. 120/240fps) never
            // self-trigger continuous IDR storms when the phone display runs at 60-120Hz.
            const bool severeBacklog =
                !gateWaiting &&
                ((queueSpanMs >= 250ULL && queuedAfterPop >= 12) ||
                    queuedAfterPop >= (osmium::kVideoMaxQueuedFrames * 3) / 4);
            if (severeBacklog)
            {
                const uint64_t nowMs = MobileTransport::NowMillis();
                const uint64_t backlogCooldownMs = std::max<uint64_t>(1500ULL, rttMs * 4ULL);
                if (lastBacklogIdrMs == 0 || (nowMs - lastBacklogIdrMs) >= backlogCooldownMs)
                {
                    lastBacklogIdrMs = nowMs;
                    ctx->RequestIdr(350);
                }
            }

            if (ctx->recoverDecoder.exchange(false))
            {
                ctx->ResetVideoPipelineForRecovery(true);
                continue;
            }
            if (hasFrame)
            {
                pendingPollMs = 1;
                ctx->transport->SetVideoReassemblyStalled(false);
            }
            if (!hasFrame)
            {
                // Drain hardware-pipelined decoded frames immediately so we never sit idle
                // for 30ms while a decoded frame is already waiting inside AMediaCodec.
                uint32_t drainDecUs = 0;
                uint64_t drainCaptureUs = 0;
                uint32_t drained = ctx->decoder.DrainPendingOutput(drainDecUs, &drainCaptureUs);
                pendingPollMs = drained ? 1 : std::min(4, pendingPollMs * 2);
                if (drained > 0)
                {
                    onRendered(drained, drainDecUs, drainCaptureUs, !gateWaiting && queuedAfterPop <= osmium::kVideoMaxOrderedBacklog);
                }

#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
                if (ctx->decoder.ConsumeYuv444DecodeFailure() &&
                    discardIncompatibleFrame(osmium::proto::kVideoFlagYuv444, true)) continue;
#endif
                const uint64_t nowMs = MobileTransport::NowMillis();
                const uint64_t lastChunk = ctx->lastVideoChunkMs.load(std::memory_order_relaxed);
                const uint64_t lastRender = ctx->lastRenderedMs.load(std::memory_order_relaxed);
                const bool keyNackActive = nowMs < ctx->activeKeyNackUntilMs.load(std::memory_order_relaxed);
                const bool renderStalled =
                    lastChunk != 0 && nowMs - lastChunk < 1500ULL && nowMs - lastRender >= 2400ULL;
#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
                ctx->transport->SetVideoReassemblyStalled(renderStalled && nowMs - lastDecodableFrameMs >= 2400ULL);
                const bool shouldRecoverCodec = renderStalled && lastDecodableFrameMs > lastWatchdogRecoverMs &&
                    (lastDecodableFrameMs > lastRender || ctx->decoder.HasInFlightFrames());
#else
                ctx->transport->SetVideoReassemblyStalled(renderStalled);
                const bool shouldRecoverCodec = renderStalled;
#endif
                if (!keyNackActive && shouldRecoverCodec && nowMs - lastWatchdogRecoverMs >= 2400ULL)
                {
                    lastWatchdogRecoverMs = nowMs;
                    watchdogRecoverCount++;
                    const bool hardRebuild = (watchdogRecoverCount >= 2);
                    LOGW("0-FPS watchdog triggered (video arriving, no render for %llu ms, attempt=%u, hard=%d)",
                         static_cast<unsigned long long>(nowMs - lastRender), watchdogRecoverCount,
                         hardRebuild ? 1 : 0);
                    ctx->ResetVideoPipelineForRecovery(hardRebuild);
                    if (watchdogRecoverCount >= 2 && (nowMs - lastSurfaceRebindReqMs) >= 1500ULL)
                    {
                        lastSurfaceRebindReqMs = nowMs;
                        ctx->PushEvent(7, 0, nullptr, 0);
                    }
                    continue;
                }

                const uint64_t lastRx = ctx->lastRecvAnyPktMs.load(std::memory_order_relaxed);
                if (ctx->firstFrameRendered.load(std::memory_order_relaxed) &&
                    lastRx != 0 && nowMs > lastRx && nowMs - lastRx >= 2000ULL)
                {
                    needsVideoAfterLinkGap = true;
                }
                const bool linkIsBack = lastRx != 0 && lastRx <= nowMs && nowMs - lastRx < 1000ULL;
                if (!ctx->firstFrameRendered.load(std::memory_order_relaxed))
                {
                    ctx->RequestIdr(140, false);
                }
                else if (gateWaiting || (needsVideoAfterLinkGap && linkIsBack))
                {
                    ctx->RequestIdr(220);
                }
                if (queuedAfterPop > 0)
                {
                    std::unique_lock<std::mutex> lock(ctx->frameQueueMutex);
                    if (ctx->frameQueue.size() == queuedAfterPop && ctx->frameQueue.front().frameId == queuedHead)
                        ctx->frameQueueCv.wait_for(lock, std::chrono::milliseconds(std::min(2, pendingPollMs)));
                }
                continue;
            }

            uint32_t decUs = 0;
            uint64_t renderedCaptureUs = 0;
            bool h264DecodeFailure = false;
#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
            if (discardIncompatibleFrame(frame.colorFlags, false)) continue;
            lastDecodableFrameMs = MobileTransport::NowMillis();
            submitted[nextStamp++ % submitted.size()] = {frame.captureTimeUs, frame.frameId};
#endif
            if (ctx->diagnostics.enabled.load(std::memory_order_relaxed))
                ctx->diagnostics.framesPassedToDecoder.fetch_add(1, std::memory_order_relaxed);
            if (firstDecodeMs == UINT32_MAX)
                firstDecodeMs = ctx->SessionElapsedMs(MobileTransport::NowMillis());
#if defined(__ANDROID__) || defined(OSMIUM_OHOS_CLIENT)
            const uint32_t rendered = ctx->decoder.DecodeAndRender(
                frame, decUs, queuedAfterPop > 0, &renderedCaptureUs, &h264DecodeFailure);
#else
            const uint32_t rendered = ctx->decoder.DecodeAndRender(
                frame, decUs, queuedAfterPop > 0, &renderedCaptureUs);
#endif
            if (rendered != 0)
            {
                const bool resetBackoff = frame.isKeyFrame ||
                    (!gateWaiting && queuedAfterPop <= osmium::kVideoMaxOrderedBacklog);
                onRendered(rendered, decUs, renderedCaptureUs > 0 ? renderedCaptureUs : frame.captureTimeUs, resetBackoff);
            }
#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
            if (ctx->decoder.ConsumeYuv444DecodeFailure() && discardIncompatibleFrame(frame.colorFlags, true)) continue;
#endif
            if (h264DecodeFailure || ctx->decoder.IsWaitingForKeyFrame())
            {
                {
                    std::lock_guard<std::mutex> lock(ctx->frameQueueMutex);
                    if (h264DecodeFailure) ctx->decodeGate.RequireKeyframe();
                    else ctx->decodeGate.waitingForKeyframe = true;
                }
#if defined(__ANDROID__) || defined(OSMIUM_OHOS_CLIENT)
                const uint64_t nowMs = MobileTransport::NowMillis();
                if (h264DecodeFailure &&
                    (lastDecodeFailureReportMs == 0 || nowMs - lastDecodeFailureReportMs >= 250))
                {
                    lastDecodeFailureReportMs = nowMs;
                    ctx->RequestIdr(0, false, &frame);
                    continue;
                }
#endif
                ctx->RequestIdr(220);
            }
        }
    }
}

#if defined(__ANDROID__)
// ---------------------------------------------------------------------------
// JNI Surface Bridge (called from Kotlin VideoSurfaceBridge.kt)
// ---------------------------------------------------------------------------
extern "C" JNIEXPORT jlong JNICALL
Java_com_osmium_osmium_1mobile_VideoSurfaceBridge_nativeRegisterSurface(
    JNIEnv* env,
    jobject /*thiz*/,
    jobject surface)
{
    if (!surface) return 0;
    ANativeWindow* window = ANativeWindow_fromSurface(env, surface);
    if (!window) return 0;
    std::lock_guard<std::mutex> lock(g_SurfaceMutex);
    int64_t id = g_NextSurfaceId++;
    g_Surfaces[id] = window;
    LOGI("Registered ANativeWindow id=%lld (%dx%d)",
         static_cast<long long>(id),
         ANativeWindow_getWidth(window),
         ANativeWindow_getHeight(window));
    return id;
}

extern "C" JNIEXPORT void JNICALL
Java_com_osmium_osmium_1mobile_VideoSurfaceBridge_nativeUnregisterSurface(
    JNIEnv* /*env*/,
    jobject /*thiz*/,
    jlong handleId)
{
    ANativeWindow* window = nullptr;
    {
        std::lock_guard<std::mutex> lock(g_SurfaceMutex);
        auto it = g_Surfaces.find(handleId);
        if (it != g_Surfaces.end())
        {
            window = it->second;
            g_Surfaces.erase(it);
        }
    }
    if (window)
    {
        ANativeWindow_release(window);
        LOGI("Unregistered ANativeWindow id=%lld", static_cast<long long>(handleId));
    }
}
#endif

// ---------------------------------------------------------------------------
// Pure C ABI for Dart FFI
// ---------------------------------------------------------------------------
extern "C"
{
#if defined(OSMIUM_IOS_CLIENT)
    OSMIUM_MOBILE_API const char* OsmiumMobile_GetBuildCommit()
    {
        return OSMIUM_GIT_COMMIT_HASH;
    }
#endif

    int32_t OsmiumMobile_GenerateKeyPair(
        uint8_t* outPubSpkiDer,
        int32_t* ioPubLen,
        void** outKeyHandle)
    {
        if (!outPubSpkiDer || !ioPubLen || !outKeyHandle) return 0;
        auto* pair = new EcdhKeyPair();
        if (!GenerateEcdhP256KeyPair(*pair))
        {
            delete pair;
            return 0;
        }
        int32_t needed = static_cast<int32_t>(pair->pubSpkiDer.size());
        if (*ioPubLen < needed)
        {
            *ioPubLen = needed;
            delete pair;
            return 0;
        }
        std::memcpy(outPubSpkiDer, pair->pubSpkiDer.data(), pair->pubSpkiDer.size());
        *ioPubLen = needed;
        *outKeyHandle = pair;
        return 1;
    }

    int32_t OsmiumMobile_DeriveSessionMaterial(
        void* keyHandle,
        const uint8_t* peerPubSpkiDer,
        int32_t peerPubLen,
        const uint8_t* sessionToken16,
        const uint8_t* challengeNonce,
        int32_t nonceLen,
        const char* accessCodeUtf8,
        uint8_t* outAesKey32,
        uint8_t* outAuthTag32)
    {
        if (!keyHandle || peerPubLen <= 0 || nonceLen < 0) return 0;
        auto* pair = static_cast<EcdhKeyPair*>(keyHandle);
        return DeriveSessionMaterial(
                   *pair,
                   peerPubSpkiDer,
                   static_cast<size_t>(peerPubLen),
                   sessionToken16,
                   challengeNonce,
                   static_cast<size_t>(nonceLen),
                   accessCodeUtf8,
                   outAesKey32,
                   outAuthTag32)
                   ? 1
                   : 0;
    }

    void OsmiumMobile_DestroyKeyPair(void* keyHandle)
    {
        delete static_cast<EcdhKeyPair*>(keyHandle);
    }

    int32_t OsmiumMobile_DeriveAudioKey(const uint8_t* aesKey32, uint8_t* outAudioKey32)
    {
        if (!aesKey32 || !outAudioKey32) return 0;
        return DeriveDirectionalSubkey(aesKey32, "OSM2-AUDIO-KEY", outAudioKey32) ? 1 : 0;
    }

    int32_t OsmiumMobile_CreateSessionTransport(
        const char* stunHost, uint16_t stunPort, int32_t interfaceOnly, int32_t enableIPv6Direct,
        void** outTransport, char* outCandidatesJson, int32_t jsonCap)
    {
        if (!outTransport) return 0;
        *outTransport = nullptr;
        auto transport = std::make_unique<MobileTransport>(enableIPv6Direct == 1);
        std::string json = "[]";
        if ((interfaceOnly || stunHost || stunPort) &&
            !transport->InitializeAndProbeStun(stunHost, stunPort, json, !interfaceOnly)) return 0;
        if (outCandidatesJson && jsonCap > 0)
        {
            std::strncpy(outCandidatesJson, json.c_str(), static_cast<size_t>(jsonCap - 1));
            outCandidatesJson[jsonCap - 1] = '\0';
        }
        *outTransport = transport.release();
        return 1;
    }

    int32_t OsmiumMobile_CreateTransport(
        const char* stunHost, uint16_t stunPort, void** outTransport, char* outCandidatesJson, int32_t jsonCap)
    {
        return OsmiumMobile_CreateSessionTransport(stunHost, stunPort, 0, 0, outTransport, outCandidatesJson, jsonCap);
    }

    int32_t OsmiumMobile_CreateLocalTransport(
        void** outTransport, char* outCandidatesJson, int32_t jsonCap)
    {
        return OsmiumMobile_CreateSessionTransport(nullptr, 0, 1, 0, outTransport, outCandidatesJson, jsonCap);
    }

    void OsmiumMobile_SetNatPunchConservative(int32_t enabled)
    {
        osmium::natpunch::SetConservativePunchMode(enabled != 0);
    }

    void OsmiumMobile_ConfigureTransportP2pUpgrade(
        void* transport,
        int32_t enabled,
        const char* stunHost,
        uint16_t stunPort,
        int32_t initialDelayMs,
        int32_t intervalMs)
    {
        if (!transport) return;
        const int32_t initMs = initialDelayMs > 0 ? initialDelayMs : 38000;
        const int32_t ivMs = intervalMs > 0 ? intervalMs : 45000;
        static_cast<MobileTransport*>(transport)->ConfigureP2pUpgrade(
            enabled != 0, stunHost, stunPort, initMs, ivMs);
    }

    int32_t OsmiumMobile_SetTransportRelayPreference(void* transport, int32_t preference)
    {
        constexpr int32_t automaticFallbackPreference = 2;
        constexpr int32_t resumeDirectPreference = 3;
        if (!transport) return 0;
        auto* t = static_cast<MobileTransport*>(transport);
        if (preference == resumeDirectPreference) return t->SetRelayPreference(false, false, true);
        return t->SetRelayPreference(preference != 0, preference == automaticFallbackPreference);
    }

    int32_t OsmiumMobile_GetTransportRoute(void* transport)
    {
        if (!transport) return 0;
        return static_cast<MobileTransport*>(transport)->GetRoute();
    }

    int32_t OsmiumMobile_GetTransportLossSample(void* transport)
    {
        return transport ? static_cast<MobileTransport*>(transport)->GetCongestionFeedbackLossX100() : -1;
    }

    int32_t OsmiumMobile_ConnectPeerP2P(
        void* transport,
        const uint8_t* sessionToken16,
        const char* peerCandidatesJson,
        int32_t timeoutMs,
        int32_t* outRoute,
        char* outEndpoint,
        int32_t epCap)
    {
        if (!transport || !sessionToken16) return 0;
        auto* t = static_cast<MobileTransport*>(transport);
        int32_t route = 0;
        std::string ep;
        if (!t->ConnectPeerP2P(sessionToken16, peerCandidatesJson, timeoutMs, route, ep))
        {
            return 0;
        }
        if (outRoute) *outRoute = route;
        if (outEndpoint && epCap > 0)
        {
            std::strncpy(outEndpoint, ep.c_str(), static_cast<size_t>(epCap - 1));
            outEndpoint[epCap - 1] = '\0';
        }
        return 1;
    }

    int32_t OsmiumMobile_ReadPunchTiming(void* transport, char* output, int32_t capacity)
    {
        if (!transport || !output || capacity <= 0) return 0;
        const auto& timing = static_cast<MobileTransport*>(transport)->LastPunchTiming();
        if (timing.empty() || timing.size() >= static_cast<size_t>(capacity)) return 0;
        std::memcpy(output, timing.c_str(), timing.size() + 1);
        return static_cast<int32_t>(timing.size());
    }

    void OsmiumMobile_ConfigureMainlandP2p(void* transport, int32_t hint)
    {
        if (transport) static_cast<MobileTransport*>(transport)->ConfigureMainlandP2p(hint);
    }

    int32_t OsmiumMobile_GetMainlandP2pFailure(void* transport)
    {
        return transport ? static_cast<int32_t>(static_cast<MobileTransport*>(transport)->MainlandP2pFailure()) : 0;
    }

    void OsmiumMobile_SetTransportPunchHint(
        void* transport,
        int32_t punchDelayMs,
        int32_t samePublicNetwork)
    {
        if (!transport) return;
        static_cast<MobileTransport*>(transport)->SetPunchHint(punchDelayMs, samePublicNetwork != 0);
    }

    int32_t OsmiumMobile_EnableRelay(
        void* transport,
        const uint8_t* sessionToken16,
        const char* label)
    {
        if (!transport || !sessionToken16) return 0;
        return static_cast<MobileTransport*>(transport)->EnableRelay(sessionToken16, label) ? 1 : 0;
    }

    int32_t OsmiumMobile_PushRelayBatch(
        void* transport,
        const uint8_t* batch,
        int32_t len)
    {
        if (!transport || !batch || len <= 0) return 0;
        static_cast<MobileTransport*>(transport)->PushRelayBatch(batch, static_cast<size_t>(len));
        return 1;
    }

    int32_t OsmiumMobile_PollRelayOutgoing(
        void* transport,
        uint8_t* outBuf,
        int32_t bufCap,
        int32_t* outIsDroppable)
    {
        if (!transport || !outBuf || bufCap <= 0) return 0;
        return static_cast<MobileTransport*>(transport)->PollRelayOutgoing(outBuf, bufCap, outIsDroppable);
    }

    int32_t OsmiumMobile_SetTransportKey(void* transport, const uint8_t* aesKey32)
    {
        if (!transport || !aesKey32) return 0;
        return static_cast<MobileTransport*>(transport)->SetSessionKey(aesKey32) ? 1 : 0;
    }

    int32_t OsmiumMobile_SetTransportEncryption(void* transport, int32_t enabled)
    {
        if (!transport) return 0;
        static_cast<MobileTransport*>(transport)->SetEncryptionEnabled(enabled != 0);
        return 1;
    }

    int32_t OsmiumMobile_SetTransportKcpEnabled(void* transport, int32_t enabled)
    {
        if (!transport) return 0;
        static_cast<MobileTransport*>(transport)->SetKcpEnabled(enabled != 0);
        return 1;
    }

    void OsmiumMobile_SetTransportHostRole(void* transport)
    {
        if (!transport) return;
        static_cast<MobileTransport*>(transport)->SetHostRole();
    }

    void OsmiumMobile_CloseTransport(void* transport)
    {
        if (!transport) return;
        static_cast<MobileTransport*>(transport)->Close();
    }

    int32_t OsmiumMobile_TransportGetKcpWaitSnd(void* transport)
    {
        if (!transport) return 0;
        return static_cast<MobileTransport*>(transport)->GetAuxKcpWaitSnd();
    }

    int32_t OsmiumMobile_TransportSendPacket(
        void* transport,
        uint8_t packetType,
        const uint8_t* payload,
        int32_t payloadLen)
    {
        if (!transport || payloadLen < 0 || payloadLen > 128 * 1024) return 0;
        if (payloadLen > 0 && !payload) return 0;
        auto* t = static_cast<MobileTransport*>(transport);
        std::vector<uint8_t> buf(sizeof(osmium::proto::AppPacketHeader) + static_cast<size_t>(payloadLen), 0);
        auto* hdr = reinterpret_cast<osmium::proto::AppPacketHeader*>(buf.data());
        hdr->type = packetType;
        if (payloadLen > 0)
        {
            std::memcpy(buf.data() + sizeof(osmium::proto::AppPacketHeader), payload, static_cast<size_t>(payloadLen));
        }
        return t->SendEncrypted(static_cast<osmium::proto::AppPacketType>(packetType), buf.data(), buf.size()) ? 1 : 0;
    }

    int32_t OsmiumMobile_TransportReceivePacket(
        void* transport,
        uint8_t* outPacketType,
        uint8_t* outPayload,
        int32_t maxPayloadLen,
        int32_t timeoutMs,
        int32_t* outPayloadLen)
    {
        if (outPacketType) *outPacketType = 0;
        if (outPayloadLen) *outPayloadLen = 0;
        if (!transport || maxPayloadLen < 0) return -1;
        auto* t = static_cast<MobileTransport*>(transport);
        std::vector<uint8_t> plain;
        int n = t->ReceiveEncrypted(plain, timeoutMs);
        if (n <= 0) return n;
        if (plain.size() < sizeof(osmium::proto::AppPacketHeader)) return 0;
        const size_t bodyLen = plain.size() - sizeof(osmium::proto::AppPacketHeader);
        if (outPacketType) *outPacketType = plain[0];
        if (outPayloadLen) *outPayloadLen = static_cast<int32_t>(bodyLen);
        if (bodyLen > static_cast<size_t>(maxPayloadLen) || (bodyLen > 0 && !outPayload))
        {
            return -2;
        }
        if (bodyLen > 0)
        {
            std::memcpy(outPayload, plain.data() + sizeof(osmium::proto::AppPacketHeader), bodyLen);
        }
        return 1;
    }

    int32_t OsmiumMobile_WaitFileHostAuth(void* handle, const uint8_t* expectedTag32, int32_t timeoutMs)
    {
        if (!handle || !expectedTag32 || timeoutMs <= 0) return 0;
        auto& transport = *static_cast<MobileTransport*>(handle);
        const auto deadline = MobileTransport::NowMillis() + std::clamp(timeoutMs, 500, 12000);
        std::vector<uint8_t> packet;
        while (!transport.IsHostCancelled() && MobileTransport::NowMillis() < deadline)
        {
            const auto received = transport.ReceiveEncrypted(packet, 25);
            if (received < 0) return 0;
            if (received == 0 || packet.size() != sizeof(osmium::proto::AuthRequestPayload) ||
                packet[0] != static_cast<uint8_t>(osmium::proto::AppPacketType::AuthRequest)) continue;

            auto* request = reinterpret_cast<osmium::proto::AuthRequestPayload*>(packet.data());
            uint8_t mismatch = 0;
            for (size_t i = 0; i < sizeof(request->authTag); ++i)
                mismatch |= request->authTag[i] ^ expectedTag32[i];
            mbedtls_platform_zeroize(request->authTag, sizeof(request->authTag));
            if (transport.IsHostCancelled()) return 0;

            osmium::proto::AuthResponsePayload reply{};
            const bool accepted = mismatch == 0;
            reply.accepted = accepted;
            reply.errorCode = accepted ? 0 : 403;
            if (accepted)
            {
                transport.SetPeerCaps(request->hdr.flags);
                reply.hdr.flags = osmium::proto::kPeerCapP2pUpgrade |
                    osmium::proto::kPeerCapAdaptiveRoute | osmium::proto::kPeerCapPersistentRoutes |
                    osmium::proto::kPeerCapDirectRecovery;
            }
            std::strcpy(reply.message, accepted ? "Authenticated" : "Invalid file access proof");
            const auto type = osmium::proto::AppPacketType::AuthResponse;
            bool sent = transport.SendEncrypted(type, &reply, sizeof(reply));
            if (accepted && transport.GetRoute() != static_cast<int>(TransportRoute::CloudRelay))
                sent = transport.SendEncrypted(type, &reply, sizeof(reply)) || sent;
            return accepted ? (sent ? 1 : 0) : -1;
        }
        return 0;
    }

    int32_t OsmiumMobile_AuthenticateClient(
        void* transport,
        const uint8_t* authTag32,
        const OsmiumMobileClientConfig* profile,
        int32_t timeoutMs,
        char* outErrorMsg,
        int32_t errorCap)
    {
        if (!transport || !profile) return 0;
        std::string err;
#if defined(__ANDROID__) || defined(OSMIUM_OHOS_CLIENT)
        const int32_t hdr = 0;
#else
        const int32_t hdr = profile->enableHdr;
#endif
        int32_t status = static_cast<MobileTransport*>(transport)->AuthenticateClient(
            authTag32,
            profile->desiredWidth,
            profile->desiredHeight,
            profile->desiredFps,
            profile->desiredBitrateKbps,
            profile->codecPreference,
            hdr,
            timeoutMs,
            err);
        if (status <= 0 && outErrorMsg && errorCap > 0)
        {
            std::strncpy(outErrorMsg, err.c_str(), static_cast<size_t>(errorCap - 1));
            outErrorMsg[errorCap - 1] = '\0';
        }
        return status;
    }

    void OsmiumMobile_DestroyTransport(void* transport)
    {
        if (!transport) return;
        auto* t = static_cast<MobileTransport*>(transport);
        t->Close();
        delete t;
    }

    int32_t OsmiumMobile_StartSession(
        void* transport,
        int64_t surfaceHandleId,
        const OsmiumMobileClientConfig* cfg,
        void** outSession)
    {
        if (!transport || !cfg || !outSession) return 0;
        auto* ctx = new MobileSessionContext();
        ctx->transport = static_cast<MobileTransport*>(transport);
        ctx->config = *cfg;

#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
        ctx->transport->SetReceivingVideo(true);
#endif
#if defined(__ANDROID__) || defined(OSMIUM_OHOS_CLIENT)
        ctx->decoder.SetRequestedFps(cfg->desiredFps);
#endif
#if defined(__ANDROID__)
        ANativeWindow* win = AcquireSurfaceById(surfaceHandleId);
        if (win)
        {
            ctx->decoder.SetSurface(win);
            ANativeWindow_release(win);
        }
#else
        ctx->decoder.SetSurface(AcquireDesktopFrameSink(surfaceHandleId));
#endif

        ctx->audioMuted.store(cfg->enableAudio == 0, std::memory_order_release);
        ctx->audio.SetMuted(cfg->enableAudio == 0);
        ctx->recvThread = std::thread(RecvLoop, ctx);
        ctx->decodeThread = std::thread(DecodeLoop, ctx);
        *outSession = ctx;
        LOGI("Mobile session started (surface=%lld)", static_cast<long long>(surfaceHandleId));
        return 1;
    }

    int32_t OsmiumMobile_AttachAudioTransport(void* session, void* audioTransport)
    {
        if (!session || !audioTransport) return 0;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        auto* at = static_cast<MobileTransport*>(audioTransport);
        std::lock_guard<std::mutex> lock(ctx->audioAttachMutex);
        if (ctx->stopFlag.load(std::memory_order_acquire)) return 0;

        MobileTransport* prev = ctx->audioTransport.exchange(nullptr, std::memory_order_acq_rel);
        if (prev && prev != at)
        {
            prev->Close();
        }
        if (ctx->audioRecvThread.joinable())
        {
            ctx->audioRecvThread.join();
        }

        at->SetKcpEnabled(false);
        ctx->audioTransport.store(at, std::memory_order_release);

        osmium::proto::AudioControlPayload ctrl{};
        ctrl.muted = ctx->audioMuted.load(std::memory_order_acquire) ? 1 : 0;
        at->SendEncrypted(osmium::proto::AppPacketType::AudioControl, &ctrl, sizeof(ctrl));

        ctx->audioRecvThread = std::thread(AudioRecvLoop, ctx, at);
        LOGI("Mobile independent audio transport attached (route=%d)", at->GetRoute());
        return 1;
    }

    void OsmiumMobile_StopSession(void* session)
    {
        if (!session) return;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        ctx->stopFlag.store(true, std::memory_order_release);
        ctx->sessionActive.store(false, std::memory_order_release);
        ctx->frameQueueCv.notify_all();

        ctx->audio.StopMicCapture();

        {
            std::lock_guard<std::mutex> lock(ctx->audioAttachMutex);
            MobileTransport* at = ctx->audioTransport.exchange(nullptr, std::memory_order_acq_rel);
            if (at)
            {
                osmium::proto::AppPacketHeader disc{};
                at->SendEncrypted(osmium::proto::AppPacketType::Disconnect, &disc, sizeof(disc));
                at->Close();
            }
        }

        if (ctx->transport)
        {
            osmium::proto::AppPacketHeader disc{};
            if (ctx->interrupted.load()) disc.flags = osmium::recovery::interruptedFlag;
            ctx->transport->SendEncrypted(osmium::proto::AppPacketType::Disconnect, &disc, sizeof(disc));
        }

        if (ctx->recvThread.joinable()) ctx->recvThread.join();
        if (ctx->audioRecvThread.joinable()) ctx->audioRecvThread.join();
        if (ctx->decodeThread.joinable()) ctx->decodeThread.join();
#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
        if (ctx->transport) ctx->transport->SetReceivingVideo(false);
#endif

        ctx->audio.StopAll();
        ctx->decoder.Release();
        delete ctx;
        LOGI("Mobile session stopped");
    }

    void OsmiumMobile_UpdateSurface(void* session, int64_t surfaceHandleId)
    {
        if (!session) return;
        auto* ctx = static_cast<MobileSessionContext*>(session);
#if defined(__ANDROID__)
        ANativeWindow* win = AcquireSurfaceById(surfaceHandleId);
        ctx->decoder.SetSurface(win);
        if (win)
        {
            ANativeWindow_release(win);
#else
        auto sink = AcquireDesktopFrameSink(surfaceHandleId);
        const bool hasSink = sink != nullptr;
        ctx->decoder.SetSurface(std::move(sink));
        if (hasSink)
        {
#endif
            {
                std::lock_guard<std::mutex> lock(ctx->frameQueueMutex);
                ctx->frameQueue.clear();
#if defined(__ANDROID__)
                ctx->decoderHint.reset();
#endif
                ctx->decodeGate.Reset();
            }
            ctx->resetReassembler.store(true, std::memory_order_release);
            ctx->idrRetryCount.store(0, std::memory_order_relaxed);
            ctx->lastIdrRequestMs.store(0, std::memory_order_relaxed);
            ctx->RequestIdr(0, false);
        }
    }

    void OsmiumMobile_MarkInterrupted(void* session)
    {
        auto* ctx = static_cast<MobileSessionContext*>(session);
        if (ctx) ctx->interrupted.store(true);
    }

    int32_t OsmiumMobile_PollRecovery(void* session, int32_t visible)
    {
        auto* ctx = static_cast<MobileSessionContext*>(session);
        if (!ctx || !ctx->transport || !ctx->sessionActive.load() || ctx->stopFlag.load()) return 0;
        const auto actions = ctx->health.Poll(MobileTransport::NowMillis(), ctx->transport->GetRoute(),
            ctx->lastRecvAnyPktMs.load(), ctx->lastVideoChunkMs.load(), ctx->lastRenderedMs.load(),
            visible != 0, ctx->audioMuted.load() || !ctx->config.enableAudio);
        if (actions & osmium::recovery::resetCodec) ctx->recoverDecoder.store(true);
        else if (actions & osmium::recovery::requestFrame) ctx->RequestIdr(0, false);
        if (actions & osmium::recovery::restoreAudio)
        {
            osmium::proto::AudioControlPayload request{};
            request.hdr.flags = osmium::recovery::audioOnPrimary;
            request.muted = ctx->audioMuted.load() ? 1 : 0;
            ctx->transport->SendEncrypted(osmium::proto::AppPacketType::AudioControl, &request, sizeof(request));
        }
        return actions;
    }

    int32_t OsmiumMobile_GetLanSilenceMs(void* session)
    {
        const auto* ctx = static_cast<const MobileSessionContext*>(session);
        if (!ctx || !ctx->transport) return 0;
        const auto last = ctx->lastRecvAnyPktMs.load(std::memory_order_relaxed);
        const auto now = MobileTransport::NowMillis();
        if (last == 0 || now <= last) return 0;
        return static_cast<int32_t>(std::min<uint64_t>(now - last, INT32_MAX));
    }

    int32_t OsmiumMobile_GetStats(void* session, OsmiumMobileStats* outStats)
    {
        if (!session || !outStats) return 0;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        std::memset(outStats, 0, sizeof(*outStats));
        outStats->fps = ctx->fps.load(std::memory_order_relaxed);
        outStats->rttMs = ctx->transport ? ctx->transport->GetLastRttMs() : 0;
        outStats->bitrateKbps = ctx->bitrateKbps.load(std::memory_order_relaxed);
        outStats->packetLossPercentX100 = ctx->transport ? ctx->transport->GetPacketLossPercentX100() : 0;
        outStats->decodeTimeUs = ctx->decodeTimeUs.load(std::memory_order_relaxed);
        outStats->videoWidth = ctx->decoder.GetWidth();
        outStats->videoHeight = ctx->decoder.GetHeight();
        outStats->codecId = ctx->decoder.GetCodecId();
        outStats->colorFlags = ctx->colorFlags.load(std::memory_order_relaxed);
#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
        {
            std::lock_guard<std::mutex> lock(ctx->videoParamsMutex);
            if (ctx->yuv420Fallback) outStats->colorFlags |= kYuv420FallbackActive;
        }
#endif
        outStats->transportRoute = ctx->transport ? ctx->transport->GetRoute() : 0;
        outStats->receivedFrames = ctx->receivedFrames.load(std::memory_order_relaxed);
        outStats->droppedFrames = ctx->droppedFrames.load(std::memory_order_relaxed);
        outStats->firstFrameRendered = ctx->firstFrameRendered.load(std::memory_order_relaxed) ? 1 : 0;
        outStats->sessionActive = ctx->sessionActive.load(std::memory_order_relaxed) ? 1 : 0;
        return 1;
    }

#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
    void OsmiumMobile_EnableIpv4Standby(void* transport)
    {
        if (transport) static_cast<MobileTransport*>(transport)->EnableIpv4Standby();
    }

    void OsmiumMobile_SetAutomaticRelayFallback(void* transport, int32_t enabled)
    {
        if (transport) static_cast<MobileTransport*>(transport)->SetAutomaticRelayFallback(enabled != 0);
    }

    void OsmiumMobile_RequestIpv4StandbySwitch(void* transport, int32_t enabled)
    {
        if (transport) static_cast<MobileTransport*>(transport)->RequestIpv4StandbySwitch(enabled != 0);
    }

    int32_t OsmiumMobile_GetDirectStandbyStatus(void* transport)
    {
        return transport ? static_cast<MobileTransport*>(transport)->GetDirectStandbyStatus() : 0;
    }

    int32_t OsmiumMobile_GetStalledVideoRoute(void* session)
    {
        if (!session) return 0;
        const auto* ctx = static_cast<MobileSessionContext*>(session);
        const auto* transport = ctx->transport;
        if (!transport || !ctx->sessionActive.load(std::memory_order_acquire) || !ctx->decoder.HasSurface() ||
            !transport->IsConnected() || !transport->IsEncryptionEnabled() ||
            (transport->GetPeerCaps() & osmium::proto::kPeerCapDirectRecovery) == 0 ||
            !transport->IsVideoReassemblyStalled()) return 0;

        const auto route = transport->GetRoute();
        return route == static_cast<int32_t>(TransportRoute::CloudRelay) ? 0 : route;
    }

    void OsmiumMobile_RequestRecoveryKeyframe(void* session)
    {
        if (!session) return;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        ctx->idrRetryCount.store(0, std::memory_order_relaxed);
        ctx->RequestIdr(0, false);
    }
#endif

    int32_t OsmiumMobile_GetSessionDiagnostics(void* session, OsmiumMobileSessionDiagnostics* outDiagnostics)
    {
        if (!session || !outDiagnostics) return 0;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        auto& diagnostics = ctx->diagnostics;
        diagnostics.enabled.store(true, std::memory_order_relaxed);

        const auto load = [](const auto& value) { return value.load(std::memory_order_relaxed); };
        outDiagnostics->videoPackets = load(diagnostics.videoPackets);
        outDiagnostics->parityPackets = load(diagnostics.parityPackets);
        outDiagnostics->completedKeyframes = load(diagnostics.completedKeyframes);
        outDiagnostics->framesPassedToDecoder = load(diagnostics.framesPassedToDecoder);
        outDiagnostics->renderedFrames = load(diagnostics.renderedFrames);
        outDiagnostics->idrRequests = load(diagnostics.idrRequests);
        outDiagnostics->keyframeNacks = load(diagnostics.keyframeNacks);
        outDiagnostics->pipelineRecoveries = load(diagnostics.pipelineRecoveries);
        outDiagnostics->hardRecoveries = load(diagnostics.hardRecoveries);
        {
            std::lock_guard<std::mutex> lock(ctx->frameQueueMutex);
            outDiagnostics->queuedFrames = static_cast<uint32_t>(ctx->frameQueue.size());
            outDiagnostics->waitingForKeyframe = ctx->decodeGate.waitingForKeyframe;
        }
        outDiagnostics->decoderWaitingForKeyframe = ctx->decoder.IsWaitingForKeyFrame();
        outDiagnostics->surfaceReady = ctx->decoder.HasSurface();

        const uint64_t now = MobileTransport::NowMillis();
        const auto ageMs = [now](uint64_t time) -> int32_t
        {
            if (time == 0) return -1;
            return static_cast<int32_t>(std::min<uint64_t>(now >= time ? now - time : 0, INT32_MAX));
        };
        outDiagnostics->lastTrafficAgeMs = ageMs(load(ctx->lastRecvAnyPktMs));
        outDiagnostics->lastVideoPacketAgeMs = ageMs(load(ctx->lastVideoChunkMs));
        outDiagnostics->lastRenderAgeMs = load(ctx->firstFrameRendered) ? ageMs(load(ctx->lastRenderedMs)) : -1;
        return 1;
    }

    int32_t OsmiumMobile_PollEvent(
        void* session,
        OsmiumMobileEvent* outEvent,
        uint8_t* outPayloadBuf,
        int32_t payloadCap)
    {
        if (!session || !outEvent) return 0;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        std::lock_guard<std::mutex> lock(ctx->eventMutex);
        if (ctx->eventQueue.empty()) return 0;

        const auto& front = ctx->eventQueue.front();
        int32_t len = static_cast<int32_t>(front.payload.size());
        outEvent->type = front.type;
        outEvent->flags = front.flags;
        outEvent->payloadLen = len;
        if (len > payloadCap)
        {
            return -1;
        }
        if (len > 0 && outPayloadBuf)
        {
            std::memcpy(outPayloadBuf, front.payload.data(), static_cast<size_t>(len));
        }
        ctx->eventQueue.pop_front();
        return 1;
    }

    void OsmiumMobile_SendMouseMove(void* session, int32_t isAbsolute, float xOrDx, float yOrDy)
    {
        if (!session) return;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        if (isAbsolute)
        {
            ctx->lastAbsMouseX.store(xOrDx, std::memory_order_relaxed);
            ctx->lastAbsMouseY.store(yOrDy, std::memory_order_relaxed);
            ctx->hasLastAbsMouse.store(true, std::memory_order_relaxed);
        }
        else
        {
            ctx->hasLastAbsMouse.store(false, std::memory_order_relaxed);
            if (xOrDx == 0 && yOrDy == 0) return;
        }
        osmium::proto::InputMouseMovePayload pkt{};
        pkt.isAbsolute = isAbsolute ? 1 : 0;
        pkt.xOrDeltaX = xOrDx;
        pkt.yOrDeltaY = yOrDy;
        ctx->transport->SendEncrypted(osmium::proto::AppPacketType::InputMouseMove, &pkt, sizeof(pkt));
    }

    void OsmiumMobile_SendMouseButton(void* session, uint8_t button, int32_t isDown)
    {
        if (!session || button == 0 || button > osmium::proto::kMouseButtonCount) return;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        std::lock_guard<std::mutex> il(ctx->inputStateMutex);
        const auto bit = static_cast<uint8_t>(1U << (button - 1));
        const bool down = isDown != 0;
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
            ctx->ScheduleInputSyncBurstLocked();
        }
        if (ctx->hasLastAbsMouse.load(std::memory_order_relaxed) &&
            ctx->transport->GetRoute() != static_cast<int32_t>(TransportRoute::CloudRelay))
        {
            osmium::proto::InputMouseMovePayload mv{};
            mv.isAbsolute = 1;
            mv.xOrDeltaX = ctx->lastAbsMouseX.load(std::memory_order_relaxed);
            mv.yOrDeltaY = ctx->lastAbsMouseY.load(std::memory_order_relaxed);
            ctx->transport->SendEncrypted(osmium::proto::AppPacketType::InputMouseMove, &mv, sizeof(mv));
        }
        osmium::proto::InputMouseButtonPayload pkt{};
        pkt.button = button;
        pkt.isDown = down ? 1 : 0;
        pkt.pressId = pressId;
        ctx->SendMustExecuteAction(osmium::proto::AppPacketType::InputMouseButton, &pkt, sizeof(pkt));
    }

    void OsmiumMobile_SendMouseClick(void* session, uint8_t button, int32_t hasPosition, float x, float y)
    {
        if (!session || button == 0 || button > 5) return;

        auto* ctx = static_cast<MobileSessionContext*>(session);
        osmium::proto::InputMouseClickPayload pkt{};
        pkt.button = button;
        pkt.hasPosition = hasPosition != 0;
        pkt.x = x;
        pkt.y = y;
        ctx->SendMustExecuteAction(osmium::proto::AppPacketType::InputMouseClick, &pkt, sizeof(pkt));
    }

    void OsmiumMobile_SendMouseWheel(void* session, int16_t dx, int16_t dy)
    {
        if (!session) return;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        osmium::proto::InputMouseWheelPayload pkt{};
        pkt.deltaX = dx;
        pkt.deltaY = dy;
        ctx->SendMustExecuteAction(osmium::proto::AppPacketType::InputMouseWheel, &pkt, sizeof(pkt));
    }

    void OsmiumMobile_SendKey(void* session, uint16_t vk, uint16_t scan, int32_t isDown, int32_t isExtended)
    {
        if (!session) return;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        osmium::proto::InputKeyPayload pkt{};
        pkt.vkCode = vk;
        pkt.scanCode = scan;
        pkt.isDown = isDown ? 1 : 0;
        pkt.isExtended = isExtended ? 1 : 0;
        std::lock_guard<std::mutex> il(ctx->inputStateMutex);
        if (vk < 256)
        {
            uint8_t& byte = ctx->heldKeys[vk >> 3];
            const uint8_t bit = static_cast<uint8_t>(1U << (vk & 7));
            if (isDown)
            {
                byte |= bit;
                ctx->heldKeyScan[vk] = scan;
                ctx->heldKeyExt[vk] = pkt.isExtended;
            }
            else
            {
                if ((byte & bit) == 0) return;
                byte &= static_cast<uint8_t>(~bit);
                ctx->ScheduleInputSyncBurstLocked();
            }
        }
        ctx->SendMustExecuteAction(osmium::proto::AppPacketType::InputKey, &pkt, sizeof(pkt));
    }

    void OsmiumMobile_ReleaseHeldInput(void* session, int32_t includeKeys)
    {
        if (!session) return;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        std::lock_guard<std::mutex> il(ctx->inputStateMutex);
        bool released = false;
        for (uint8_t button = 1; button <= osmium::proto::kMouseButtonCount; ++button)
        {
            const uint8_t bit = static_cast<uint8_t>(1U << (button - 1));
            if ((ctx->heldMouseButtons & bit) == 0) continue;
            ctx->heldMouseButtons &= static_cast<uint8_t>(~bit);
            osmium::proto::InputMouseButtonPayload pkt{};
            pkt.button = button;
            pkt.isDown = 0;
            pkt.pressId = ctx->mousePressIds[button - 1];
            ctx->SendMustExecuteAction(osmium::proto::AppPacketType::InputMouseButton, &pkt, sizeof(pkt));
            released = true;
        }
        for (uint16_t vk = 0; includeKeys && vk < 256; ++vk)
        {
            uint8_t& byte = ctx->heldKeys[vk >> 3];
            const uint8_t bit = static_cast<uint8_t>(1U << (vk & 7));
            if ((byte & bit) == 0) continue;
            byte &= static_cast<uint8_t>(~bit);
            osmium::proto::InputKeyPayload pkt{};
            pkt.vkCode = vk;
            pkt.scanCode = ctx->heldKeyScan[vk];
            pkt.isExtended = ctx->heldKeyExt[vk];
            pkt.isDown = 0;
            ctx->SendMustExecuteAction(osmium::proto::AppPacketType::InputKey, &pkt, sizeof(pkt));
            released = true;
        }
        if (released) ctx->ScheduleInputSyncBurstLocked();
    }

    void OsmiumMobile_SendUnicodeText(void* session, const char* utf8Text, int32_t len)
    {
        if (!session || !utf8Text || len <= 0) return;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        constexpr size_t maxChunk = 1024;
        constexpr size_t headerSize = sizeof(osmium::proto::AppPacketHeader);
        const size_t length = static_cast<size_t>(len);
        std::vector<uint8_t> buf(headerSize + std::min(maxChunk, length), 0);
        for (size_t offset = 0; offset < length;)
        {
            size_t end = std::min(offset + maxChunk, length);
            while (end < length && end > offset &&
                   (static_cast<uint8_t>(utf8Text[end]) & 0xC0) == 0x80) --end;
            if (end == offset) return;
            const size_t count = end - offset;
            std::memcpy(buf.data() + headerSize, utf8Text + offset, count);
            ctx->SendMustExecuteAction(osmium::proto::AppPacketType::InputUnicodeText, buf.data(), headerSize + count);
            offset = end;
        }
    }

    void OsmiumMobile_SendGamepad(void* session, const OsmiumMobileGamepadState* state)
    {
        if (!session || !state) return;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        osmium::proto::InputGamepadPayload pkt{};
        pkt.controllerIndex = state->controllerIndex;
        pkt.connected = state->connected;
        pkt.buttonsMask = state->buttonsMask;
        pkt.leftTrigger = state->leftTrigger;
        pkt.rightTrigger = state->rightTrigger;
        pkt.leftThumbX = state->leftThumbX;
        pkt.leftThumbY = state->leftThumbY;
        pkt.rightThumbX = state->rightThumbX;
        pkt.rightThumbY = state->rightThumbY;
        ctx->transport->SendEncrypted(osmium::proto::AppPacketType::InputGamepad, &pkt, sizeof(pkt));
    }

    void OsmiumMobile_SendTouch(void* session, uint16_t seq, const uint8_t* contacts, int32_t count)
    {
        if (!session || count < 0 || (count > 0 && !contacts)) return;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        osmium::proto::InputTouchPayload pkt{};
        pkt.count = static_cast<uint8_t>(std::min<int32_t>(count, osmium::proto::kMaxTouchContacts));
        pkt.seq = seq;
        if (pkt.count > 0)
        {
            std::memcpy(pkt.contacts, contacts, pkt.count * sizeof(osmium::proto::InputTouchContact));
        }
        const size_t len = osmium::proto::kInputTouchHeaderSize + pkt.count * sizeof(osmium::proto::InputTouchContact);
        ctx->transport->SendEncrypted(osmium::proto::AppPacketType::InputTouch, &pkt, len);

        bool edge = pkt.count == 0;
        for (uint8_t i = 0; i < pkt.count && !edge; ++i)
        {
            edge = pkt.contacts[i].phase != static_cast<uint8_t>(osmium::proto::TouchPhase::Move);
        }
        if (edge && !ctx->transport->IsKcpActive() &&
            ctx->transport->GetRoute() != static_cast<int32_t>(TransportRoute::CloudRelay))
        {
            ctx->transport->SendEncrypted(osmium::proto::AppPacketType::InputTouch, &pkt, len);
        }
    }

    uint32_t OsmiumMobile_PresentedFrameId(void* session)
    {
        if (!session) return 0;
        return static_cast<MobileSessionContext*>(session)->presentedFrameId.load(std::memory_order_acquire);
    }

    void OsmiumMobile_SwitchDisplay(void* session, int32_t displayIndex)
    {
        if (!session) return;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        osmium::proto::ControlSwitchDisplayPayload pkt{};
        pkt.displayIndex = displayIndex;
        ctx->SendMustExecuteAction(osmium::proto::AppPacketType::ControlSwitchDisplay, &pkt, sizeof(pkt));
    }

    int32_t OsmiumMobile_SetHostDisplaySetting(
        void* session,
        uint32_t displayToken,
        int32_t displayIndex,
        int32_t setting,
        int32_t value)
    {
        if (!session || displayToken == 0 || displayIndex < 0) return 0;
        switch (setting)
        {
            case 1: // Scale
            case 2: // RefreshRate
                if (value <= 0) return 0;
                break;
            case 3: // Hdr
                value = value != 0 ? 1 : 0;
                break;
            case 4: // Orientation (DMDO_DEFAULT..DMDO_270)
                if (value < 0 || value > 3) return 0;
                break;
            default:
                return 0;
        }
        auto* ctx = static_cast<MobileSessionContext*>(session);
        if (!ctx->sessionActive.load() || !ctx->transport ||
            (ctx->transport->GetPeerCaps() & osmium::proto::kPeerCapSystemDisplaySettings) == 0) return 0;

        osmium::proto::ControlDisplaySettingsPayload pkt{};
        pkt.displayToken = displayToken;
        pkt.displayIndex = displayIndex;
        pkt.setting = setting;
        pkt.value = value;
        ctx->SendMustExecuteAction(osmium::proto::AppPacketType::ControlDisplaySettings, &pkt, sizeof(pkt));
        return 1;
    }

    int32_t OsmiumMobile_SetHostDisplayScale(void* session, uint32_t displayToken, int32_t displayIndex, int32_t scale)
    {
        return OsmiumMobile_SetHostDisplaySetting(session, displayToken, displayIndex, 1, scale);
    }

    static int32_t SendVirtualDisplayRequest(osmium::proto::AppPacketType type,
        void* session,
        uint32_t requestId,
        int32_t width,
        int32_t height,
        int32_t refreshRate)
    {
        if (!session || requestId == 0) return 0;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        if (!ctx->sessionActive.load() || !ctx->transport || !ctx->transport->IsEncryptionEnabled()) return 0;

        osmium::proto::ControlSessionVirtualDisplayPayload pkt{};
        pkt.requestId = requestId;
        pkt.width = width;
        pkt.height = height;
        pkt.refreshRate = refreshRate;
        ctx->SendMustExecuteAction(type, &pkt, sizeof(pkt));
        return 1;
    }

    int32_t OsmiumMobile_SetSessionVirtualDisplay(
        void* session, uint32_t requestId, int32_t width, int32_t height, int32_t refreshRate)
    {
        return SendVirtualDisplayRequest(osmium::proto::AppPacketType::ControlSessionVirtualDisplay,
                                         session, requestId, width, height, refreshRate);
    }

    int32_t OsmiumMobile_SetSuperScreen(
        void* session, uint32_t requestId, int32_t width, int32_t height, int32_t refreshRate)
    {
        return SendVirtualDisplayRequest(osmium::proto::AppPacketType::ControlSuperScreen,
                                         session, requestId, width, height, refreshRate);
    }

    void OsmiumMobile_UpdateVideoParams(
        void* session,
        int32_t w,
        int32_t h,
        int32_t fps,
        int32_t bitrateKbps,
        int32_t hdr,
        int32_t yuv444)
    {
        if (!session) return;
        auto* ctx = static_cast<MobileSessionContext*>(session);
#if defined(__ANDROID__) || defined(OSMIUM_OHOS_CLIENT)
        if (fps > 0) ctx->decoder.SetRequestedFps(fps);
#endif
        osmium::proto::ControlVideoParamsPayload pkt{};
        pkt.targetWidth = w;
        pkt.targetHeight = h;
        pkt.fps = fps;
        pkt.bitrateKbps = bitrateKbps;
        pkt.enableHdr = hdr;
        pkt.enableYuv444 = yuv444;
#if defined(__ANDROID__) || defined(OSMIUM_OHOS_CLIENT)
        pkt.enableHdr = 0;
#endif
#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
        std::lock_guard<std::mutex> lock(ctx->videoParamsMutex);
        if (ctx->config.enableHdr != pkt.enableHdr)
        {
            ctx->config.enableHdr = pkt.enableHdr;
            ctx->lastCompatibleVideoRequestMs = 0;
        }
        if (ctx->config.enableYuv444 != yuv444)
        {
            ctx->config.enableYuv444 = yuv444;
            ctx->yuv420Fallback = false;
            ctx->lastCompatibleVideoRequestMs = 0;
        }
        if (ctx->yuv420Fallback) pkt.enableYuv444 = 0;
#endif
        ctx->SendMustExecuteAction(osmium::proto::AppPacketType::ControlVideoParams, &pkt, sizeof(pkt));
    }

    void OsmiumMobile_SetInputBackend(void* session, int32_t useDriver)
    {
        OsmiumMobile_SelectInputBackend(session, static_cast<int32_t>(
            useDriver ? osmium::proto::InputBackend::VirtualHid : osmium::proto::InputBackend::UserMode));
    }

    void OsmiumMobile_SelectInputBackend(void* session, int32_t backend)
    {
        if (!session || !osmium::proto::IsSelectableInputBackend(backend)) return;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        OsmiumMobile_ReleaseHeldInput(session, 1);
        osmium::proto::ControlKeyboardPayload packet{};
        packet.request = ++ctx->inputBackendRequest;
        packet.backend = static_cast<osmium::proto::InputBackend>(backend);
        ctx->SendMustExecuteAction(osmium::proto::AppPacketType::ControlKeyboard, &packet, sizeof(packet));
    }

    void OsmiumMobile_SetMouseMode(void* session, int32_t mouseMode, int32_t hideHostCursor)
    {
        if (!session) return;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        if (mouseMode == 1) ctx->hasLastAbsMouse.store(false, std::memory_order_relaxed);
        osmium::proto::ControlMouseModePayload pkt{};
        pkt.mouseMode = mouseMode;
        pkt.hideHostCursor = hideHostCursor;
        ctx->SendMustExecuteAction(osmium::proto::AppPacketType::ControlMouseMode, &pkt, sizeof(pkt));
    }

    void OsmiumMobile_SetTextFocusTracking(void* session, int32_t enabled)
    {
        if (!session) return;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        osmium::proto::ControlTextFocusPayload pkt{};
        pkt.enabled = enabled;
        ctx->SendMustExecuteAction(osmium::proto::AppPacketType::ControlTextFocus, &pkt, sizeof(pkt));
    }

    void OsmiumMobile_SetAudioMute(void* session, int32_t muted)
    {
        if (!session) return;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        const bool isMuted = (muted != 0);
        ctx->audioMuted.store(isMuted, std::memory_order_release);
        ctx->audio.SetMuted(isMuted);

        osmium::proto::AudioControlPayload ctrl{};
        ctrl.muted = isMuted ? 1 : 0;
        MobileTransport* audioTx = ctx->audioTransport.load(std::memory_order_acquire);
        if (audioTx && audioTx->IsConnected())
        {
            audioTx->SendEncrypted(osmium::proto::AppPacketType::AudioControl, &ctrl, sizeof(ctrl));
        }
        else if (ctx->transport)
        {
            ctx->transport->SendEncrypted(osmium::proto::AppPacketType::AudioControl, &ctrl, sizeof(ctrl));
        }
    }

    void OsmiumMobile_SetAudioVolume(void* session, float volume)
    {
        if (!session) return;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        ctx->audio.SetVolume(volume);
    }

    void OsmiumMobile_SetVirtualAudio(void* session, int32_t virtualSpeaker, int32_t virtualMic)
    {
        if (!session) return;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        osmium::proto::ControlVirtualAudioPayload pkt{};
        pkt.virtualSpeakerEnabled = virtualSpeaker;
        pkt.virtualMicEnabled = virtualMic;
        ctx->SendMustExecuteAction(osmium::proto::AppPacketType::ControlVirtualAudio, &pkt, sizeof(pkt));
    }

    int32_t OsmiumMobile_SetMicCaptureEnabled(void* session, int32_t enabled)
    {
        if (!session) return 0;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        if (enabled)
        {
            return ctx->audio.StartMicCapture(
                [ctx](const uint8_t* opusData, uint16_t payloadBytes,
                      uint16_t sampleRate, uint8_t channels, uint16_t sampleCount)
                {
                    if (ctx->stopFlag.load(std::memory_order_acquire)) return;
                    MobileTransport* audioTx = ctx->audioTransport.load(std::memory_order_acquire);
                    MobileTransport* tx = (audioTx && audioTx->IsConnected()) ? audioTx : ctx->transport;
                    if (!tx || !tx->IsConnected()) return;
                    std::vector<uint8_t> buf(sizeof(osmium::proto::AudioFrameHeader) + payloadBytes);
                    auto* hdr = reinterpret_cast<osmium::proto::AudioFrameHeader*>(buf.data());
                    std::memset(hdr, 0, sizeof(*hdr));
                    hdr->sequence = ctx->micSeqCounter.fetch_add(1, std::memory_order_relaxed);
                    hdr->captureTimeUs = MobileTransport::NowMicros();
                    hdr->sampleRate = sampleRate;
                    hdr->channels = channels;
                    hdr->sampleCount = sampleCount;
                    hdr->payloadBytes = payloadBytes;
                    std::memcpy(buf.data() + sizeof(osmium::proto::AudioFrameHeader), opusData, payloadBytes);
                    tx->SendEncrypted(
                        osmium::proto::AppPacketType::ClientMicAudioFrame, buf.data(), buf.size());
                });
        }
        ctx->audio.StopMicCapture();
        return 1;
    }

    void OsmiumMobile_SendSystemAction(void* session, int32_t action)
    {
        if (!session) return;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        osmium::proto::ControlSystemActionPayload pkt{};
        pkt.action = action;
        ctx->SendMustExecuteAction(osmium::proto::AppPacketType::ControlSystemAction, &pkt, sizeof(pkt));
    }

    int32_t OsmiumMobile_SendLockPin(void* session, uint64_t readyAtMs, const uint8_t* digits, int32_t length)
    {
        auto* ctx = static_cast<MobileSessionContext*>(session);
        if (!ctx || !ctx->transport || !ctx->sessionActive.load() || ctx->stopFlag.load() ||
            !ctx->transport->IsEncryptionEnabled() || !readyAtMs || !osmium::proto::ValidLockPin(digits, length))
            return 0;
        osmium::proto::InputLockPinPayload packet{};
        packet.readyAtMs = readyAtMs;
        packet.length = static_cast<uint8_t>(length);
        std::memcpy(packet.digits, digits, length);
        const bool sent = ctx->transport->SendEncrypted(osmium::proto::AppPacketType::InputLockPin, &packet, sizeof(packet));
        mbedtls_platform_zeroize(&packet, sizeof(packet));
        return sent ? 1 : 0;
    }

    void OsmiumMobile_RequestIdr(void* session)
    {
        if (!session) return;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        // Full recovery on manual screen refresh: rebuild AMediaCodec, clear stale queues/gate/reassembler,
        // and immediately request a fresh IDR keyframe so refresh actually rescues wedged decoders.
        ctx->ResetVideoPipelineForRecovery(true);
    }

    int32_t OsmiumMobile_SendAuxData(void* session, const uint8_t* data, int32_t len)
    {
        if (!session || !data || len <= 0 || static_cast<size_t>(len) > osmium::proto::kMaxAuxDataPayload)
            return 0;
        auto* ctx = static_cast<MobileSessionContext*>(session);
        std::vector<uint8_t> buf(sizeof(osmium::proto::AppPacketHeader) + static_cast<size_t>(len), 0);
        std::memcpy(buf.data() + sizeof(osmium::proto::AppPacketHeader), data, static_cast<size_t>(len));
        return ctx->transport->SendEncrypted(osmium::proto::AppPacketType::AuxData, buf.data(), buf.size()) ? 1 : 0;
    }
}
