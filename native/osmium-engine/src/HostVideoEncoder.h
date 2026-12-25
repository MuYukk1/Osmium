#pragma once

#include "OsmiumCommon.h"
#include "OsmiumProtocol.h"
#include "HostVideoProgress.h"

#include <atomic>
#include <memory>
#include <span>
#include <string>
#include <vector>

struct ID3D11Device;
struct ID3D11Texture2D;

extern "C" {
#include <libavcodec/avcodec.h>
#include <libavutil/mastering_display_metadata.h>
#include <libavutil/opt.h>
#include <libswscale/swscale.h>
}

namespace osmium
{
    struct EncodedPacket
    {
        struct ReleaseBuffer
        {
            void operator()(AVBufferRef* ref) const noexcept { av_buffer_unref(&ref); }
        };

        std::vector<uint8_t> data;
        bool isKeyFrame = false;
        proto::VideoCodecId codecId = proto::VideoCodecId::H264;

        void SetPayload(const AVPacket& packet, bool retain)
        {
            if (retain && packet.buf) m_Buffer.reset(av_buffer_ref(packet.buf));
            if (m_Buffer) m_View = {packet.data, static_cast<size_t>(packet.size)};
            else data.assign(packet.data, packet.data + packet.size);
        }

        std::span<const uint8_t> Bytes() const
        {
            return m_Buffer ? m_View : std::span<const uint8_t>(data);
        }

    private:
        std::unique_ptr<AVBufferRef, ReleaseBuffer> m_Buffer;
        std::span<const uint8_t> m_View;
    };

    struct AnnexBFrameInfo
    {
        bool hasIdr = false;
        bool hasCraOrBla = false;
        bool hasParamSets = false;
    };

    class HostVideoEncoder
    {
    public:
        HostVideoEncoder() = default;
        ~HostVideoEncoder();

        static int ComputeVbvBufferBits(int bitrateKbps, int fps, bool isWanRoute);
        static AnnexBFrameInfo InspectAnnexBFrame(
            proto::VideoCodecId codecId,
            const uint8_t* data,
            size_t len);

        bool Initialize(
            int srcWidth,
            int srcHeight,
            int outWidth,
            int outHeight,
            int fps,
            int bitrateKbps,
            int codecPreference,
            int encoderPreference,
            bool enableHdr = false,
            bool enableYuv444 = false,
            ID3D11Device* captureDevice = nullptr,
            const std::string& preferredGpuId = {},
            bool allowHardwareFrames = true,
            bool isWanRoute = false,
            bool allowIntraRefresh = false);

        void Shutdown();
        void ForceKeyFrame() { m_ForceIdr.store(true); }
        bool HasPendingForceKeyFrame() const { return m_ForceIdr.load(std::memory_order_relaxed); }
        void UpdateBitrate(int bitrateKbps);
        int GetActiveBitrateKbps() const { return m_ActiveBitrateKbps; }
        bool CanPipelineEncoding() const { return !m_IsHardware || m_IsNvenc || (m_HardwareFrame && !m_D3dFramesCtx); }
        bool PrepareFrame(const uint8_t* pixels, int srcStride, AVPixelFormat inputFormat,
                          uint64_t pixelRevision, ID3D11Texture2D* yuv420Texture);
        bool EncodePreparedFrame(std::vector<EncodedPacket>& outPackets, bool retainBuffers);
        void ExcludeEncoderForSession(const std::string& ffmpegName);
        void ClearExcludedEncoders() { m_ExcludedEncoders.clear(); }
        void InheritCompatibility(const HostVideoEncoder& previous)
        {
            m_ExcludedEncoders = previous.m_ExcludedEncoders;
            m_QsvCompatibility = previous.m_QsvCompatibility;
        }

        bool EncodeFrame(
            const uint8_t* pixels,
            int srcStride,
            AVPixelFormat inputFormat,
            std::vector<EncodedPacket>& outPackets,
            uint64_t pixelRevision = 0,
            ID3D11Texture2D* yuv420Texture = nullptr);

        bool EncodeBgra(
            const uint8_t* bgra,
            int srcStride,
            std::vector<EncodedPacket>& outPackets)
        {
            return EncodeFrame(bgra, srcStride, AV_PIX_FMT_BGRA, outPackets);
        }

        std::string GetEncoderName() const { return m_EncoderName; }
        std::string GetCodecName() const { return m_CodecName; }
        std::string GetLastErrorCode() const { return m_LastErrorCode; }
        std::string GetGpuName() const { return m_ActiveGpuName; }
        std::string GetGpuId() const { return m_ActiveGpuId; }
        proto::VideoCodecId GetCodecId() const { return m_CodecId; }
        int GetSrcWidth() const { return m_SrcWidth; }
        int GetSrcHeight() const { return m_SrcHeight; }
        int GetOutWidth() const { return m_OutWidth; }
        int GetOutHeight() const { return m_OutHeight; }
        bool IsHardwareEncoder() const { return m_IsHardware; }
        bool SupportsRuntimeBitrate() const { return m_RuntimeBitrate; }
        bool IsUsingQsv() const { return m_UsingQsv.load(std::memory_order_relaxed); }
        bool IsNvenc() const { return m_IsNvenc; }
        bool SkippedStalledNvenc() const { return m_SkippedStalledNvenc; }
        void ReportNvencStall(bool d3dOnly);
        HostVideoProgress::Sample Progress(uint64_t nowMs) const { return m_Progress.Read(nowMs); }
        uint64_t LastSubmitUs() const { return m_LastSubmitUs; }
        uint64_t LastReceiveUs() const { return m_LastReceiveUs; }
        bool RequiresImmediateRecovery() const;
        bool EnableQsvCompatibility();


        bool BitrateChangeForcesIdr() const { return m_IsNvenc || !m_RuntimeBitrate; }
        bool IsWanRoute() const { return m_IsWanRoute; }
        bool IsHdrActive() const { return m_HdrActive; }
        bool IsPqHdrActive() const { return m_PqHdrActive; }
        bool IsYuv444Active() const { return m_Yuv444Active; }
        AVPixelFormat GetYuv420InputFormat() const;
        void EnablePlanarNv12Input();
        ID3D11Device* GetD3dInputDevice() const;

    private:
        struct EncoderCandidate
        {
            const char* ffmpegName;
            proto::VideoCodecId codecId;
            const char* codecDisplay;
            bool isHardware;
        };

        struct EncoderGpuTarget
        {
            ID3D11Device* device = nullptr;
            uint32_t vendorId = 0;
            int32_t vendorOrdinal = 0;
            bool isCaptureDevice = false;
            bool isUserPreferred = false;
            bool sameVendorSingleGpu = true;
            std::string gpuId;
            std::string gpuName;
        };

        bool TryOpenCandidate(const EncoderCandidate& cand, int fps, int bitrateKbps, bool wantHdr, bool wantYuv444,
                              const EncoderGpuTarget* gpuTarget, bool allowHardwareFrames, bool compatMode = false);
        bool PrepareHardwareFrame(ID3D11Texture2D* yuv420Texture);
        bool EnsureSwsContext(AVPixelFormat srcFmt);
        bool FillYuvFromRgb10Pq(const uint8_t* rgb10, int srcStride);

        AVCodecContext* m_CodecCtx = nullptr;
        AVFrame* m_YuvFrame = nullptr;
        AVFrame* m_HardwareFrame = nullptr;
        AVFrame* m_D3dInputFrame = nullptr;
        AVBufferRef* m_D3dFramesCtx = nullptr;
        AVPacket* m_Pkt = nullptr;
        SwsContext* m_SwsCtx = nullptr;
        SwsContext* m_Nv12ToPlanar = nullptr;
        AVPixelFormat m_SwsSrcFmt = AV_PIX_FMT_NONE;
        ID3D11Device* m_OwnedEncoderDevice = nullptr;

        int m_SrcWidth = 0;
        int m_SrcHeight = 0;
        int m_OutWidth = 0;
        int m_OutHeight = 0;
        int m_ActiveFps = 60;
        int m_ActiveBitrateKbps = 20000;
        int m_LastCodecError = 0;
        int64_t m_Pts = 0;
        uint64_t m_ConvertedPixelRevision = 0;
        std::vector<int> m_HdrColumns;
        std::vector<int> m_HdrRows;

        std::string m_EncoderName;
        std::string m_CodecName;
        std::string m_LastErrorCode;
        std::string m_ActiveGpuName;
        std::string m_ActiveGpuId;
        proto::VideoCodecId m_CodecId = proto::VideoCodecId::H264;
        bool m_IsHardware = false;
        bool m_IsNvenc = false;
        bool m_SkippedStalledNvenc = false;
        HostVideoProgress m_Progress;
        uint64_t m_LastSubmitUs = 0;
        uint64_t m_LastReceiveUs = 0;
        std::string m_WatchedNvencGpu;
        bool m_WatchedD3dInput = false;
        bool m_ReportedStall = false;
        bool m_IsWanRoute = false;
        bool m_AllowIntraRefresh = false;
        bool m_HdrActive = false;
        bool m_PqHdrActive = false;
        bool m_Yuv444Active = false;
        uint32_t m_ForcedIdrMissCount = 0;
        uint32_t m_ConsecutiveForcedIdrMisses = 0;
        int64_t m_PendingForcedPts = -1;
        bool m_RuntimeBitrate = false;
        bool m_QsvCompatibility = false;
        bool m_CrashGuardArmed = false;
        uint32_t m_HealthyEncodedFrames = 0;
        std::atomic<bool> m_UsingQsv{false};
        std::atomic<bool> m_ForceIdr{true};
        std::vector<uint8_t> m_CachedParamSets;
        std::vector<std::string> m_ExcludedEncoders;
    };
}
