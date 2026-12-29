#pragma once

#include "VideoReassembler.h"

#include <android/native_window.h>
#include <media/NdkMediaCodec.h>

#include <atomic>
#include <cstdint>
#include <mutex>

namespace osmium::mobile
{
    class AndroidVideoDecoder
    {
    public:
        AndroidVideoDecoder() = default;
        ~AndroidVideoDecoder();

        AndroidVideoDecoder(const AndroidVideoDecoder&) = delete;
        AndroidVideoDecoder& operator=(const AndroidVideoDecoder&) = delete;

        void SetSurface(ANativeWindow* window);
        void SetRequestedFps(int fps);
        void Release();

        // The decode thread can overlap codec allocation with network startup,
        // then configure for the actual stream while the keyframe assembles.
        void PrecreateCodec(int preference);
        void PrepareKeyframe(const proto::VideoChunkHeader& header);
        struct StartupTiming
        {
            uint64_t createMs = 0;
            uint64_t createdMs = 0;
            uint64_t readyMs = 0;
            uint64_t firstInputMs = 0;
        };
        // Written and read only on the session's decode thread.
        StartupTiming GetStartupTiming() const { return m_StartupTiming; }

        // Returns the number of decoded frames submitted to the output surface.
        uint32_t DecodeAndRender(const AssembledVideoFrame& frame, uint32_t& outDecodeTimeUs,
                                 bool hasBacklog = false, uint64_t* outRenderedCaptureUs = nullptr,
                                 bool* outH264DecodeFailure = nullptr);

        // Non-blocking drain of hardware-pipelined output frames when no new input is ready.
        uint32_t DrainPendingOutput(uint32_t& outDecodeTimeUs, uint64_t* outRenderedCaptureUs = nullptr);

        // Recovers a stalled/errored AMediaCodec (soft flush or full destroy+recreate).
        void RecoverCodec(bool hardRebuild);

        uint32_t GetWidth() const { return m_Width.load(std::memory_order_relaxed); }
        uint32_t GetHeight() const { return m_Height.load(std::memory_order_relaxed); }
        uint8_t GetCodecId() const { return m_CodecId.load(std::memory_order_relaxed); }
        bool IsWaitingForKeyFrame() const { return m_WaitForKeyFrame.load(std::memory_order_relaxed); }
        bool HasSurface() const { return m_HasSurface.load(std::memory_order_acquire); }
        bool HasInFlightFrames() const { return m_InFlightFrames.load(std::memory_order_relaxed) > 0; }
        bool ConsumeSurfaceStale() { return m_SurfaceStale.exchange(false, std::memory_order_acq_rel); }
        bool ConsumeYuv444DecodeFailure() { return m_Yuv444DecodeFailed.exchange(false, std::memory_order_relaxed); }
        void ResyncAtNextKeyFrame() { m_WaitForKeyFrame.store(true, std::memory_order_relaxed); }

    private:
        AMediaCodec* CreateCodec(uint8_t codecId);
        bool EnsureConfiguredLocked(uint8_t codecId, uint16_t width, uint16_t height, uint8_t colorFlags,
                                    size_t minInputBytes, bool isKeyFrame, bool preparing = false);
        void DestroyCodecLocked();
        void ResetPendingLocked();
        void ReportYuv444DecodeFailureLocked();
        void RebuildAfterDecodeFailureLocked();
        uint32_t DrainOutputsLocked(int64_t firstTimeoutUs, bool& outFatalError, uint64_t& outLastPtsUs);
        static const char* CodecMimeFromId(uint8_t codecId);

        std::mutex m_Mutex;
        ANativeWindow* m_Window = nullptr;
        AMediaCodec* m_Precreated = nullptr; // unconfigured, never stopped or flushed
        uint8_t m_PrecreatedId = 0;
        StartupTiming m_StartupTiming;
        AMediaCodec* m_Codec = nullptr;
        std::atomic<bool> m_WaitForKeyFrame{true};
        std::atomic<bool> m_HasSurface{false};
        std::atomic<bool> m_SurfaceStale{false};
        std::atomic<bool> m_Yuv444DecodeFailed{false};
        std::atomic<int32_t> m_InFlightFrames{0};
        std::atomic<int> m_RequestedFps{60};

        std::atomic<uint8_t> m_CodecId{0};
        std::atomic<uint32_t> m_Width{0};
        std::atomic<uint32_t> m_Height{0};
        size_t m_ConfiguredMaxInput = 0;
        uint32_t m_ConsecutiveNoOutput = 0;
        uint32_t m_InputTimeouts = 0;
        uint64_t m_FirstInputUs = 0;
        bool m_OutputStarted = false;
        uint32_t m_FlushAttempts = 0;
        uint32_t m_Yuv444Rebuilds = 0;
        bool m_ForceStandardMode = false;
        bool m_IsYuv444 = false;
    };
}
