#include "AndroidVideoDecoder.h"
#include "MobileTransport.h"
#include "VideoStreamLimits.h"

#include <android/log.h>
#include <media/NdkMediaFormat.h>
#include <algorithm>
#include <cstring>
#include <utility>

#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, "OsmiumVideoDec", __VA_ARGS__)
#define LOGW(...) __android_log_print(ANDROID_LOG_WARN, "OsmiumVideoDec", __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, "OsmiumVideoDec", __VA_ARGS__)

namespace osmium::mobile
{
    namespace
    {
        // Auto mode learns only a MIME hint in this process, never a surface,
        // codec instance, resolution, or peer-specific information.
        std::atomic<uint8_t> lastRenderedCodec{0};

        bool IsSupportedCodec(int id)
        {
            return id == static_cast<int>(proto::VideoCodecId::H264) ||
                   id == static_cast<int>(proto::VideoCodecId::HEVC) ||
                   id == static_cast<int>(proto::VideoCodecId::AV1);
        }
    }

    AndroidVideoDecoder::~AndroidVideoDecoder()
    {
        Release();
    }

    const char* AndroidVideoDecoder::CodecMimeFromId(uint8_t codecId)
    {
        switch (static_cast<proto::VideoCodecId>(codecId))
        {
            case proto::VideoCodecId::H264: return "video/avc";
            case proto::VideoCodecId::HEVC: return "video/hevc";
            case proto::VideoCodecId::AV1:  return "video/av01";
            default: return "video/avc";
        }
    }

    void AndroidVideoDecoder::SetSurface(ANativeWindow* window)
    {
        std::lock_guard<std::mutex> lock(m_Mutex);
        if (m_Window == window && !m_SurfaceStale.load(std::memory_order_acquire))
        {
            return;
        }

        DestroyCodecLocked();
        if (m_Window)
        {
            ANativeWindow_release(m_Window);
            m_Window = nullptr;
        }
        if (window)
        {
            ANativeWindow_acquire(window);
            m_Window = window;
        }
        m_HasSurface.store(m_Window != nullptr, std::memory_order_release);
        m_SurfaceStale.store(false, std::memory_order_release);
        m_WaitForKeyFrame.store(true, std::memory_order_relaxed);
    }

    void AndroidVideoDecoder::Release()
    {
        std::lock_guard<std::mutex> lock(m_Mutex);
        DestroyCodecLocked();
        if (m_Window)
        {
            ANativeWindow_release(m_Window);
            m_Window = nullptr;
        }
        m_HasSurface.store(false, std::memory_order_release);
    }

    void AndroidVideoDecoder::ResetPendingLocked()
    {
        m_InFlightFrames.store(0, std::memory_order_relaxed);
        m_ConsecutiveNoOutput = 0;
        m_InputTimeouts = 0;
        m_FirstInputUs = 0;
        m_OutputStarted = false;
    }

    void AndroidVideoDecoder::DestroyCodecLocked()
    {
        if (m_Precreated)
        {
            AMediaCodec_delete(m_Precreated);
            m_Precreated = nullptr;
        }
        if (m_Codec)
        {
            AMediaCodec_stop(m_Codec);
            AMediaCodec_delete(m_Codec);
            m_Codec = nullptr;
        }
        m_CodecId.store(0, std::memory_order_relaxed);
        m_ConfiguredMaxInput = 0;
        m_FlushAttempts = 0;
        m_IsYuv444 = false;
        ResetPendingLocked();
    }

    void AndroidVideoDecoder::ReportYuv444DecodeFailureLocked()
    {
        m_Yuv444Rebuilds = 0;
        m_Yuv444DecodeFailed.store(true, std::memory_order_relaxed);
    }

    void AndroidVideoDecoder::RebuildAfterDecodeFailureLocked()
    {
        if (m_IsYuv444 && ++m_Yuv444Rebuilds >= 2)
        {
            ReportYuv444DecodeFailureLocked();
        }
        DestroyCodecLocked();
        m_WaitForKeyFrame.store(true, std::memory_order_relaxed);
    }

    void AndroidVideoDecoder::RecoverCodec(bool hardRebuild)
    {
        std::lock_guard<std::mutex> lock(m_Mutex);
        m_WaitForKeyFrame.store(true, std::memory_order_relaxed);
        if (!m_Codec) return;

        if (!hardRebuild && m_FlushAttempts < 2)
        {
            media_status_t st = AMediaCodec_flush(m_Codec);
            if (st == AMEDIA_OK)
            {
                m_FlushAttempts++;
                ResetPendingLocked();
                LOGW("AMediaCodec flushed for stall recovery (attempt=%u)", m_FlushAttempts);
                return;
            }
            LOGW("AMediaCodec_flush failed (%d); forcing full codec rebuild", static_cast<int>(st));
        }

        LOGW("Destroying AMediaCodec for clean rebuild (hard=%d, flushes=%u)",
             hardRebuild ? 1 : 0, m_FlushAttempts);
        if (!hardRebuild && m_FlushAttempts >= 2 && !m_IsYuv444)
        {
            // If low-latency mode wedged repeatedly on this SoC, fall back to standard mode.
            m_ForceStandardMode = true;
        }
        DestroyCodecLocked();
    }

    void AndroidVideoDecoder::SetRequestedFps(int fps)
    {
        m_RequestedFps.store(std::clamp(fps, 10, video::kMaxStreamFps), std::memory_order_relaxed);
    }

    AMediaCodec* AndroidVideoDecoder::CreateCodec(uint8_t codecId)
    {
        m_StartupTiming = {};
        m_StartupTiming.createMs = MobileTransport::NowMillis();
        auto* codec = AMediaCodec_createDecoderByType(CodecMimeFromId(codecId));
        if (codec) m_StartupTiming.createdMs = MobileTransport::NowMillis();
        return codec;
    }

    void AndroidVideoDecoder::PrecreateCodec(int preference)
    {
        const int hint = preference == 0 ? lastRenderedCodec.load(std::memory_order_relaxed) : preference;
        if (!IsSupportedCodec(hint) || !HasSurface()) return;
        // Allocation does not need a window. Let surface replacement proceed
        // while the vendor codec service is starting.
        auto* codec = CreateCodec(static_cast<uint8_t>(hint));
        if (!codec) return;
        std::lock_guard<std::mutex> lock(m_Mutex);
        if (!m_Window || m_Codec || m_Precreated)
        {
            AMediaCodec_delete(codec);
            return;
        }
        m_Precreated = codec;
        m_PrecreatedId = static_cast<uint8_t>(hint);
    }

    void AndroidVideoDecoder::PrepareKeyframe(const proto::VideoChunkHeader& header)
    {
        // Only a well-formed multi-chunk SDR keyframe can provide this hint.
        // Leave color negotiation and all input submission to complete frames.
        if (!header.frameId || header.isKeyFrame != 1 || header.totalChunks < 2 ||
            header.chunkIndex >= header.totalChunks || header.colorFlags != 0 ||
            !IsSupportedCodec(header.codecId) || !header.width || !header.height ||
            header.width > video::kMaxStreamWidth || header.height > video::kMaxStreamHeight) return;
        std::lock_guard<std::mutex> lock(m_Mutex);
        if (m_Codec || !m_Window || m_SurfaceStale.load(std::memory_order_acquire)) return;
        EnsureConfiguredLocked(header.codecId, header.width, header.height, header.colorFlags, 0, true, true);
    }

    bool AndroidVideoDecoder::EnsureConfiguredLocked(
        uint8_t codecId,
        uint16_t width,
        uint16_t height,
        uint8_t colorFlags,
        size_t minInputBytes,
        bool isKeyFrame,
        bool preparing)
    {
        if (!m_Window || width == 0 || height == 0) return false;

        const bool isYuv444 = (colorFlags & proto::kVideoFlagYuv444) != 0;
        if (m_Codec &&
            m_CodecId.load(std::memory_order_relaxed) == codecId &&
            m_Width.load(std::memory_order_relaxed) == width &&
            m_Height.load(std::memory_order_relaxed) == height &&
            m_IsYuv444 == isYuv444 &&
            (m_ConfiguredMaxInput == 0 || minInputBytes <= m_ConfiguredMaxInput))
        {
            return true;
        }

        m_WaitForKeyFrame.store(true, std::memory_order_relaxed);
        if (!isKeyFrame) return false;
        // A different negotiated codec discards the speculative allocation.
        if (!m_Precreated || m_PrecreatedId != codecId) DestroyCodecLocked();
        if (!isYuv444) m_Yuv444Rebuilds = 0;

        const char* mime = CodecMimeFromId(codecId);
        const int32_t maxInputSize = static_cast<int32_t>(std::clamp<size_t>(
            std::max<size_t>({
                static_cast<size_t>(4 * 1024 * 1024),
                static_cast<size_t>(width) * static_cast<size_t>(height) * 2,
                minInputBytes * 2
            }),
            static_cast<size_t>(2 * 1024 * 1024),
            static_cast<size_t>(16 * 1024 * 1024)));

        auto tryConfigure = [&](int profile) -> bool
        {
            m_Codec = m_Precreated ? std::exchange(m_Precreated, nullptr) : CreateCodec(codecId);
            if (!m_Codec)
            {
                LOGE("Failed to create AMediaCodec for %s", mime);
                return false;
            }

            AMediaFormat* fmt = AMediaFormat_new();
            if (!fmt)
            {
                AMediaCodec_delete(m_Codec);
                m_Codec = nullptr;
                return false;
            }
            AMediaFormat_setString(fmt, AMEDIAFORMAT_KEY_MIME, mime);
            AMediaFormat_setInt32(fmt, AMEDIAFORMAT_KEY_WIDTH, width);
            AMediaFormat_setInt32(fmt, AMEDIAFORMAT_KEY_HEIGHT, height);
            if (profile <= 1)
            {
                if (profile == 1)
                {
                    AMediaFormat_setInt32(fmt, AMEDIAFORMAT_KEY_MAX_WIDTH, std::max<int32_t>(3840, width));
                    AMediaFormat_setInt32(fmt, AMEDIAFORMAT_KEY_MAX_HEIGHT, std::max<int32_t>(2160, height));
                }
                AMediaFormat_setInt32(fmt, AMEDIAFORMAT_KEY_MAX_INPUT_SIZE, maxInputSize);
                AMediaFormat_setInt32(fmt, "color-standard", 1);
                AMediaFormat_setInt32(fmt, "color-transfer", 3);
                AMediaFormat_setInt32(fmt, "color-range", 2);
            }
            if (profile == 0)
            {
                AMediaFormat_setInt32(fmt, "low-latency", 1);
                AMediaFormat_setInt32(fmt, "priority", 0);
                const int operatingRate = std::max(240, m_RequestedFps.load(std::memory_order_relaxed));
                AMediaFormat_setFloat(fmt, "operating-rate", static_cast<float>(operatingRate));
                AMediaFormat_setInt32(fmt, "vendor.qti-ext-dec-low-latency.enable", 1);
                AMediaFormat_setInt32(fmt, "vendor.low-latency.enable", 1);
                AMediaFormat_setInt32(fmt, "vendor.rtc-ext-dec-low-latency.enable", 1);
            }

            media_status_t st = AMediaCodec_configure(m_Codec, fmt, m_Window, nullptr, 0);
            AMediaFormat_delete(fmt);
            if (st != AMEDIA_OK)
            {
                AMediaCodec_delete(m_Codec);
                m_Codec = nullptr;
                return false;
            }

            st = AMediaCodec_start(m_Codec);
            if (st != AMEDIA_OK)
            {
                LOGW("AMediaCodec_start failed for %s (profile=%d, st=%d)", mime, profile, static_cast<int>(st));
                AMediaCodec_delete(m_Codec);
                m_Codec = nullptr;
                return false;
            }
            return true;
        };

        bool configured = false;
        int usedProfile = -1;
        const int startProfile = (m_ForceStandardMode || isYuv444) ? 1 : 0;
        for (int profile = startProfile; profile <= 2; ++profile)
        {
            if (tryConfigure(profile))
            {
                configured = true;
                usedProfile = profile;
                break;
            }
            // Speculation must never flag a stale surface or a decode failure.
            // Retry normally with all profiles on the first complete keyframe.
            if (preparing) return false;
            LOGW("AMediaCodec configure/start failed for %s (profile=%d); trying fallback", mime, profile);
        }

        if (!configured)
        {
            LOGE("AMediaCodec failed all configure profiles for %s (%ux%u, yuv444=%d)",
                 mime, width, height, isYuv444 ? 1 : 0);
            if (isYuv444) ReportYuv444DecodeFailureLocked();
            else m_SurfaceStale.store(true, std::memory_order_release);
            return false;
        }

        m_StartupTiming.readyMs = MobileTransport::NowMillis();
        m_CodecId.store(codecId, std::memory_order_relaxed);
        m_Width.store(width, std::memory_order_relaxed);
        m_Height.store(height, std::memory_order_relaxed);
        m_IsYuv444 = isYuv444;
        m_ConfiguredMaxInput = (usedProfile <= 1) ? static_cast<size_t>(maxInputSize) : 0;
        m_WaitForKeyFrame.store(true, std::memory_order_relaxed);
        LOGI("AMediaCodec started: %s %ux%u yuv444=%d (profile=%d, maxIn=%d)",
             mime, width, height, isYuv444 ? 1 : 0, usedProfile, maxInputSize);
        return true;
    }

    uint32_t AndroidVideoDecoder::DrainOutputsLocked(int64_t firstTimeoutUs, bool& outFatalError, uint64_t& outLastPtsUs)
    {
        outFatalError = false;
        if (!m_Codec) return 0;

        uint32_t rendered = 0;
        AMediaCodecBufferInfo info{};
        for (int spin = 0; spin < 16; ++spin)
        {
            ssize_t outIdx = AMediaCodec_dequeueOutputBuffer(m_Codec, &info, spin == 0 ? firstTimeoutUs : 0);
            if (outIdx >= 0)
            {
                media_status_t relSt = AMediaCodec_releaseOutputBuffer(m_Codec, static_cast<size_t>(outIdx), true);
                int32_t curInFlight = m_InFlightFrames.load(std::memory_order_relaxed);
                if (curInFlight > 0) m_InFlightFrames.store(curInFlight - 1, std::memory_order_relaxed);
                if (relSt == AMEDIA_OK)
                {
                    ++rendered;
                    if (!m_OutputStarted)
                        lastRenderedCodec.store(m_CodecId.load(std::memory_order_relaxed), std::memory_order_relaxed);
                    m_OutputStarted = true;
                    m_FirstInputUs = 0;
                    m_InputTimeouts = 0;
                    m_ConsecutiveNoOutput = 0;
                    m_FlushAttempts = 0;
                    m_Yuv444Rebuilds = 0;
                    if (info.presentationTimeUs > 0)
                    {
                        outLastPtsUs = static_cast<uint64_t>(info.presentationTimeUs);
                    }
                }
                else
                {
                    LOGW("AMediaCodec_releaseOutputBuffer failed (%d); marking surface/codec for recovery",
                         static_cast<int>(relSt));
                    m_SurfaceStale.store(true, std::memory_order_release);
                    outFatalError = true;
                    break;
                }
            }
            else if (outIdx == AMEDIACODEC_INFO_TRY_AGAIN_LATER)
            {
                break;
            }
            else if (outIdx == AMEDIACODEC_INFO_OUTPUT_FORMAT_CHANGED)
            {
                // The output format reports the aligned buffer size (1920x1080
                // HEVC comes back as 1920x1088 on Qualcomm). Never overwrite
                // m_Width/m_Height or every next frame looks like a resolution change.
                AMediaFormat* outFmt = AMediaCodec_getOutputFormat(m_Codec);
                if (outFmt)
                {
                    int32_t w = 0, h = 0;
                    AMediaFormat_getInt32(outFmt, AMEDIAFORMAT_KEY_WIDTH, &w);
                    AMediaFormat_getInt32(outFmt, AMEDIAFORMAT_KEY_HEIGHT, &h);
                    LOGI("Output format: %dx%d (stream %ux%u)",
                         w, h,
                         m_Width.load(std::memory_order_relaxed),
                         m_Height.load(std::memory_order_relaxed));
                    AMediaFormat_delete(outFmt);
                }
            }
            else if (outIdx == AMEDIACODEC_INFO_OUTPUT_BUFFERS_CHANGED)
            {
                continue;
            }
            else
            {
                LOGW("AMediaCodec_dequeueOutputBuffer error (%zd); rebuilding codec", outIdx);
                outFatalError = true;
                break;
            }
        }
        return rendered;
    }

    uint32_t AndroidVideoDecoder::DrainPendingOutput(uint32_t& outDecodeTimeUs, uint64_t* outRenderedCaptureUs)
    {
        outDecodeTimeUs = 0;
        if (outRenderedCaptureUs) *outRenderedCaptureUs = 0;
        std::lock_guard<std::mutex> lock(m_Mutex);
        if (!m_Codec || m_InFlightFrames.load(std::memory_order_relaxed) <= 0) return 0;

        uint64_t t0 = MobileTransport::NowMicros();
        bool fatalError = false;
        uint64_t lastPtsUs = 0;
        uint32_t rendered = DrainOutputsLocked(0, fatalError, lastPtsUs);
        if (outRenderedCaptureUs && lastPtsUs > 0) *outRenderedCaptureUs = lastPtsUs;
        if (fatalError)
        {
            RebuildAfterDecodeFailureLocked();
            return rendered;
        }
        if (rendered > 0)
        {
            outDecodeTimeUs = static_cast<uint32_t>(MobileTransport::NowMicros() - t0);
        }
        return rendered;
    }

    uint32_t AndroidVideoDecoder::DecodeAndRender(
        const AssembledVideoFrame& frame,
        uint32_t& outDecodeTimeUs,
        bool hasBacklog,
        uint64_t* outRenderedCaptureUs,
        bool* outH264DecodeFailure)
    {
        outDecodeTimeUs = 0;
        if (outRenderedCaptureUs) *outRenderedCaptureUs = 0;
        if (outH264DecodeFailure) *outH264DecodeFailure = false;
        if (frame.payload.empty()) return 0;

        std::lock_guard<std::mutex> lock(m_Mutex);
        const bool isH264420 = frame.codecId == static_cast<uint8_t>(proto::VideoCodecId::H264) &&
            (frame.colorFlags & proto::kVideoFlagYuv444) == 0;
        if (!EnsureConfiguredLocked(frame.codecId, frame.width, frame.height, frame.colorFlags,
                                     frame.payload.size(), frame.isKeyFrame))
        {
            if (outH264DecodeFailure)
                *outH264DecodeFailure = isH264420 && m_Window && frame.isKeyFrame;
            return 0;
        }
        uint64_t t0 = MobileTransport::NowMicros();
        bool fatalError = false;
        uint64_t lastPtsUs = 0;
        const auto rebuildAfterCodecError = [&]()
        {
            if (outH264DecodeFailure) *outH264DecodeFailure = isH264420;
            RebuildAfterDecodeFailureLocked();
        };

        // Drain any ready output surfaces BEFORE dequeuing an input buffer so the
        // hardware codec never stalls on a full output ring and silently drops a P-frame.
        uint32_t rendered = DrainOutputsLocked(0, fatalError, lastPtsUs);
        if (fatalError)
        {
            if (outRenderedCaptureUs && lastPtsUs > 0) *outRenderedCaptureUs = lastPtsUs;
            rebuildAfterCodecError();
            return rendered;
        }

        if (m_WaitForKeyFrame.load(std::memory_order_relaxed) && !frame.isKeyFrame)
        {
            if (outRenderedCaptureUs && lastPtsUs > 0) *outRenderedCaptureUs = lastPtsUs;
            if (rendered) outDecodeTimeUs = static_cast<uint32_t>(MobileTransport::NowMicros() - t0);
            return rendered;
        }

        const int fps = m_RequestedFps.load(std::memory_order_relaxed);
        const int64_t frameUs = 1000000 / fps;
        const int64_t inputWaitUs = std::min<int64_t>(8000, frameUs / 2);
        constexpr uint64_t startupBudgetUs = 250000;
        const uint64_t steadyBudgetUs = hasBacklog ? std::clamp<int64_t>(frameUs * 2, 16000, 32000)
                                                   : std::clamp<int64_t>(frameUs * 4, 48000, 64000);
        const uint64_t budgetUs = m_OutputStarted ? steadyBudgetUs : startupBudgetUs;
        const uint64_t deadlineUs = MobileTransport::NowMicros() + budgetUs;
        ssize_t inIdx = AMediaCodec_dequeueInputBuffer(m_Codec, inputWaitUs);
        while (inIdx == AMEDIACODEC_INFO_TRY_AGAIN_LATER)
        {
            const uint64_t beforeDrain = MobileTransport::NowMicros();
            const auto drainWaitUs = beforeDrain < deadlineUs
                ? std::min<uint64_t>(deadlineUs - beforeDrain, std::min<int64_t>(2000, frameUs / 4)) : 0;
            rendered += DrainOutputsLocked(drainWaitUs, fatalError, lastPtsUs);
            if (fatalError)
            {
                if (outRenderedCaptureUs && lastPtsUs > 0) *outRenderedCaptureUs = lastPtsUs;
                rebuildAfterCodecError();
                return rendered;
            }
            const uint64_t nowUs = MobileTransport::NowMicros();
            const int64_t remainingUs = nowUs < deadlineUs ? static_cast<int64_t>(deadlineUs - nowUs) : 0;
            inIdx = AMediaCodec_dequeueInputBuffer(m_Codec, std::min(inputWaitUs, remainingUs));
            if (!remainingUs) break;
        }
        if (inIdx < 0)
        {
            if (outRenderedCaptureUs && lastPtsUs > 0) *outRenderedCaptureUs = lastPtsUs;
            if (rendered) outDecodeTimeUs = static_cast<uint32_t>(MobileTransport::NowMicros() - t0);
            if (inIdx != AMEDIACODEC_INFO_TRY_AGAIN_LATER)
            {
                LOGW("AMediaCodec_dequeueInputBuffer failed (%zd); rebuilding codec", inIdx);
                rebuildAfterCodecError();
            }
            else if (++m_InputTimeouts >= 3)
            {
                LOGW("AMediaCodec input timed out %u times without progress; rebuilding codec", m_InputTimeouts);
                rebuildAfterCodecError();
            }
            else
            {
                LOGW("AMediaCodec missed input deadline: fps=%d started=%d inFlight=%d",
                     fps, m_OutputStarted ? 1 : 0, m_InFlightFrames.load(std::memory_order_relaxed));
                m_WaitForKeyFrame.store(true, std::memory_order_relaxed);
            }
            return rendered;
        }

        size_t inCap = 0;
        uint8_t* inBuf = AMediaCodec_getInputBuffer(m_Codec, static_cast<size_t>(inIdx), &inCap);
        if (!inBuf || frame.payload.size() > inCap)
        {
            if (outRenderedCaptureUs && lastPtsUs > 0) *outRenderedCaptureUs = lastPtsUs;
            LOGW("AMediaCodec input buffer too small (%zu > %zu); rebuilding codec with larger max-input-size",
                 frame.payload.size(), inCap);
            AMediaCodec_queueInputBuffer(m_Codec, static_cast<size_t>(inIdx), 0, 0, 0, 0);
            rebuildAfterCodecError();
            return rendered;
        }

        std::memcpy(inBuf, frame.payload.data(), frame.payload.size());
        uint32_t flags = frame.isKeyFrame ? 1u : 0u; // BUFFER_FLAG_KEY_FRAME
        int64_t ptsUs = static_cast<int64_t>(frame.captureTimeUs > 0 ? frame.captureTimeUs : 0);
        media_status_t qSt = AMediaCodec_queueInputBuffer(
            m_Codec,
            static_cast<size_t>(inIdx),
            0,
            frame.payload.size(),
            ptsUs,
            flags);
        if (qSt != AMEDIA_OK)
        {
            if (outRenderedCaptureUs && lastPtsUs > 0) *outRenderedCaptureUs = lastPtsUs;
            LOGW("AMediaCodec_queueInputBuffer failed (%d); rebuilding codec", static_cast<int>(qSt));
            rebuildAfterCodecError();
            return rendered;
        }
        if (!m_FirstInputUs) m_FirstInputUs = MobileTransport::NowMicros();
        if (!m_StartupTiming.firstInputMs) m_StartupTiming.firstInputMs = m_FirstInputUs / 1000ULL;
        m_InputTimeouts = 0;
        if (frame.isKeyFrame) m_WaitForKeyFrame.store(false, std::memory_order_relaxed);
        m_InFlightFrames.fetch_add(1, std::memory_order_relaxed);

        const int64_t outputWaitUs = hasBacklog ? 0 : std::min<int64_t>(4000, frameUs / 3);
        rendered += DrainOutputsLocked(outputWaitUs, fatalError, lastPtsUs);
        if (outRenderedCaptureUs && lastPtsUs > 0) *outRenderedCaptureUs = lastPtsUs;
        if (fatalError)
        {
            rebuildAfterCodecError();
            return rendered;
        }

        if (rendered > 0)
        {
            outDecodeTimeUs = static_cast<uint32_t>(MobileTransport::NowMicros() - t0);
        }
        else
        {
            m_ConsecutiveNoOutput++;
            if (m_ConsecutiveNoOutput >= 8 && MobileTransport::NowMicros() - m_FirstInputUs >= budgetUs)
            {
                if (m_FlushAttempts < 1 && AMediaCodec_flush(m_Codec) == AMEDIA_OK)
                {
                    m_FlushAttempts++;
                    ResetPendingLocked();
                    m_WaitForKeyFrame.store(true, std::memory_order_relaxed);
                    LOGW("AMediaCodec stalled after input; flushed and requesting IDR");
                }
                else
                {
                    LOGW("AMediaCodec still produced no output after flush; rebuilding codec");
                    if (!m_IsYuv444) m_ForceStandardMode = true;
                    rebuildAfterCodecError();
                }
            }
        }
        return rendered;
    }
}
