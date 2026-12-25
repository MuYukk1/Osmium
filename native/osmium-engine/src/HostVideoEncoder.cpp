#include "HostVideoEncoder.h"
#include "AdvancedTuning.h"
#include "EncoderGuard.h"
#include "GpuAdapterHelper.h"
#include "WanVideoPolicy.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstring>
#include <d3d11_4.h>
#include <dxgi.h>
#include <mutex>
#include <unordered_map>

extern "C" {
#include <libavutil/hwcontext.h>
#include <libavutil/hwcontext_d3d11va.h>
}

namespace osmium
{
    namespace
    {
        struct WorkingEncoderEntry
        {
            std::string ffmpegName;
            std::string gpuId;
        };

        std::mutex g_WorkingEncoderCacheMutex;
        std::unordered_map<std::string, WorkingEncoderEntry> g_WorkingEncoderCache;

        struct NvencRecovery
        {
            uint64_t untilMs = 0;
            uint32_t outstanding = 0;

            bool Active(uint64_t nowMs) const { return outstanding || nowMs < untilMs; }
        };

        struct NvencGpuHealth
        {
            NvencRecovery d3d;
            NvencRecovery systemMemory;
        };

        std::unordered_map<std::string, NvencGpuHealth> g_NvencHealth;

        std::string MakeEncoderCacheKey(
            int codecPref,
            int encoderPref,
            bool enableHdr,
            bool enableYuv444,
            const std::string& preferredGpuId,
            bool hasCaptureLuid,
            LUID captureLuid)
        {
            char buf[160];
            snprintf(buf, sizeof(buf), "%d|%d|%d|%d|%s|%d|%08x:%08x",
                     codecPref,
                     encoderPref,
                     enableHdr ? 1 : 0,
                     enableYuv444 ? 1 : 0,
                     preferredGpuId.c_str(),
                     hasCaptureLuid ? 1 : 0,
                     static_cast<uint32_t>(captureLuid.HighPart),
                     captureLuid.LowPart);
            return std::string(buf);
        }

        AVBufferRef* WrapD3D11Device(ID3D11Device* device)
        {
            if (!device) return nullptr;
            ID3D11Multithread* multithread = nullptr;
            ID3D11DeviceContext* immediate = nullptr;
            device->GetImmediateContext(&immediate);
            if (!immediate) return nullptr;
            const HRESULT threadingSupport = immediate->QueryInterface(IID_PPV_ARGS(&multithread));
            immediate->Release();
            if (FAILED(threadingSupport) || !multithread) return nullptr;
            multithread->SetMultithreadProtected(TRUE);
            multithread->Release();

            AVBufferRef* deviceRef = av_hwdevice_ctx_alloc(AV_HWDEVICE_TYPE_D3D11VA);
            if (!deviceRef) return nullptr;
            auto* deviceCtx = reinterpret_cast<AVHWDeviceContext*>(deviceRef->data);
            auto* d3d = static_cast<AVD3D11VADeviceContext*>(deviceCtx->hwctx);
            device->AddRef();
            d3d->device = device;
            if (av_hwdevice_ctx_init(deviceRef) < 0)
            {
                av_buffer_unref(&deviceRef);
                return nullptr;
            }
            return deviceRef;
        }

        AVBufferRef* CreateD3D11Frames(ID3D11Device* device, int width, int height, AVPixelFormat format)
        {
            AVBufferRef* deviceRef = WrapD3D11Device(device);
            if (!deviceRef) return nullptr;
            AVBufferRef* frames = av_hwframe_ctx_alloc(deviceRef);
            av_buffer_unref(&deviceRef);
            if (!frames) return nullptr;

            auto* ctx = reinterpret_cast<AVHWFramesContext*>(frames->data);
            ctx->format = AV_PIX_FMT_D3D11;
            ctx->sw_format = format;
            ctx->width = width;
            ctx->height = height;
            if (av_hwframe_ctx_init(frames) < 0) av_buffer_unref(&frames);
            return frames;
        }

        bool CreateQsvDerivedD3D11Frames(
            ID3D11Device* device,
            int width,
            int height,
            AVBufferRef** outQsvFrames,
            AVBufferRef** outD3dFrames)
        {
            *outQsvFrames = nullptr;
            *outD3dFrames = nullptr;

            AVBufferRef* d3dDeviceRef = WrapD3D11Device(device);
            if (!d3dDeviceRef) return false;

            AVBufferRef* d3dFramesRef = av_hwframe_ctx_alloc(d3dDeviceRef);
            if (!d3dFramesRef)
            {
                av_buffer_unref(&d3dDeviceRef);
                return false;
            }
            auto* d3dFrames = reinterpret_cast<AVHWFramesContext*>(d3dFramesRef->data);
            d3dFrames->format = AV_PIX_FMT_D3D11;
            d3dFrames->sw_format = AV_PIX_FMT_NV12;
            // QSV requires 16-aligned surface dimensions and a fixed-size D3D11 pool on legacy MFX runtimes.
            d3dFrames->width = (width + 15) & ~15;
            d3dFrames->height = (height + 15) & ~15;
            d3dFrames->initial_pool_size = 8;
            auto* d3dHw = static_cast<AVD3D11VAFramesContext*>(d3dFrames->hwctx);
            d3dHw->BindFlags = D3D11_BIND_DECODER;
            if (av_hwframe_ctx_init(d3dFramesRef) < 0)
            {
                av_buffer_unref(&d3dFramesRef);
                av_buffer_unref(&d3dDeviceRef);
                return false;
            }

            AVBufferRef* qsvDeviceRef = nullptr;
            if (av_hwdevice_ctx_create_derived(&qsvDeviceRef, AV_HWDEVICE_TYPE_QSV, d3dDeviceRef, 0) < 0 ||
                !qsvDeviceRef)
            {
                av_buffer_unref(&d3dFramesRef);
                av_buffer_unref(&d3dDeviceRef);
                return false;
            }

            AVBufferRef* qsvFramesRef = nullptr;
            if (av_hwframe_ctx_create_derived(&qsvFramesRef, AV_PIX_FMT_QSV, qsvDeviceRef, d3dFramesRef, 0) < 0 ||
                !qsvFramesRef)
            {
                av_buffer_unref(&qsvDeviceRef);
                av_buffer_unref(&d3dFramesRef);
                av_buffer_unref(&d3dDeviceRef);
                return false;
            }

            av_buffer_unref(&qsvDeviceRef);
            av_buffer_unref(&d3dDeviceRef);
            *outQsvFrames = qsvFramesRef;
            *outD3dFrames = d3dFramesRef;
            return true;
        }

        AVBufferRef* CreateDerivedEncoderDevice(ID3D11Device* d3dDevice, AVHWDeviceType targetType)
        {
            AVBufferRef* d3dRef = WrapD3D11Device(d3dDevice);
            if (!d3dRef) return nullptr;

            AVBufferRef* derived = nullptr;
            if (av_hwdevice_ctx_create_derived(&derived, targetType, d3dRef, 0) >= 0 && derived)
            {
                av_buffer_unref(&d3dRef);
                return derived;
            }
            if (targetType == AV_HWDEVICE_TYPE_AMF)
            {
                return d3dRef;
            }
            av_buffer_unref(&d3dRef);
            return nullptr;
        }

        struct Bt2020Lut
        {
            std::array<int32_t, 1024> yr{}, yg{}, yb{};
            std::array<int32_t, 1024> ur{}, ug{}, ub{};
            std::array<int32_t, 1024> vr{}, vg{}, vb{};
        };

        const Bt2020Lut& GetBt2020Lut()
        {
            static Bt2020Lut lut;
            static std::once_flag once;
            std::call_once(once, []()
            {
                constexpr double scaleQ16 = 65536.0;
                constexpr double yScale = (876.0 / 1023.0) * scaleQ16;
                constexpr double cbScale = (896.0 / (1023.0 * 1.8814)) * scaleQ16;
                constexpr double crScale = (896.0 / (1023.0 * 1.4746)) * scaleQ16;
                for (int i = 0; i < 1024; ++i)
                {
                    double v = static_cast<double>(i);
                    lut.yr[i] = static_cast<int32_t>(std::llround(v * 0.2627 * yScale));
                    lut.yg[i] = static_cast<int32_t>(std::llround(v * 0.6780 * yScale));
                    lut.yb[i] = static_cast<int32_t>(std::llround(v * 0.0593 * yScale));

                    lut.ur[i] = static_cast<int32_t>(std::llround(v * -0.2627 * cbScale));
                    lut.ug[i] = static_cast<int32_t>(std::llround(v * -0.6780 * cbScale));
                    lut.ub[i] = static_cast<int32_t>(std::llround(v * 0.9407 * cbScale));

                    lut.vr[i] = static_cast<int32_t>(std::llround(v * 0.7373 * crScale));
                    lut.vg[i] = static_cast<int32_t>(std::llround(v * -0.6780 * crScale));
                    lut.vb[i] = static_cast<int32_t>(std::llround(v * -0.0593 * crScale));
                }
            });
            return lut;
        }


        bool ExtractAnnexBParamSets(
            proto::VideoCodecId codecId,
            const uint8_t* data,
            size_t len,
            std::vector<uint8_t>& outParamSets)
        {
            if (!data || len < 5) return false;
            if (codecId != proto::VideoCodecId::H264 && codecId != proto::VideoCodecId::HEVC) return false;

            auto findStartCode = [&](size_t from, size_t& scLen) -> size_t
            {
                for (size_t i = from; i + 3 < len; ++i)
                {
                    if (data[i] == 0 && data[i + 1] == 0)
                    {
                        if (data[i + 2] == 1)
                        {
                            scLen = 3;
                            return i;
                        }
                        if (i + 3 < len && data[i + 2] == 0 && data[i + 3] == 1)
                        {
                            scLen = 4;
                            return i;
                        }
                    }
                }
                scLen = 0;
                return len;
            };

            std::vector<uint8_t> collected;
            bool hasSps = false;
            bool hasPps = false;
            size_t scLen = 0;
            size_t pos = findStartCode(0, scLen);
            while (pos < len)
            {
                const size_t nalStart = pos + scLen;
                size_t nextScLen = 0;
                const size_t nextPos = findStartCode(nalStart, nextScLen);
                if (nalStart < nextPos)
                {
                    bool isParam = false;
                    if (codecId == proto::VideoCodecId::H264)
                    {
                        const uint8_t nalType = data[nalStart] & 0x1FU;
                        if (nalType == 7)
                        {
                            isParam = true;
                            hasSps = true;
                        }
                        else if (nalType == 8)
                        {
                            isParam = true;
                            hasPps = true;
                        }
                    }
                    else if (codecId == proto::VideoCodecId::HEVC)
                    {
                        const uint8_t nalType = (data[nalStart] >> 1) & 0x3FU;
                        if (nalType == 32) { isParam = true; }
                        else if (nalType == 33)
                        {
                            isParam = true;
                            hasSps = true;
                        }
                        else if (nalType == 34)
                        {
                            isParam = true;
                            hasPps = true;
                        }
                    }
                    if (isParam)
                    {
                        collected.insert(collected.end(), data + pos, data + nextPos);
                    }
                }
                pos = nextPos;
                scLen = nextScLen;
            }

            if (hasSps && hasPps && !collected.empty())
            {
                outParamSets = std::move(collected);
                return true;
            }
            return false;
        }
    }

    int HostVideoEncoder::ComputeVbvBufferBits(int bitrateKbps, int fps, bool isWanRoute)
    {
        const int minKbps = isWanRoute ? video::kWanMinBitrateKbps : 500;
        const int64_t bps = static_cast<int64_t>(std::clamp(bitrateKbps, minKbps, 500000)) * 1000LL;
        const int safeFps = std::max(1, fps);
        if (isWanRoute)
        {
            const int64_t minFramesVbv = (bps * 3LL) / safeFps;
            const int64_t windowVbv = (bps * 50LL) / 1000LL;
            const int64_t minVbv = bitrateKbps < 500 ? bps / 5 : 160000;
            return static_cast<int>(std::clamp<int64_t>(
                std::max<int64_t>(minFramesVbv, windowVbv), minVbv, 720000LL));
        }


        const int64_t minFramesVbv = (bps * 4LL) / safeFps;
        const int64_t windowVbv = bps / 10LL;
        return static_cast<int>(std::clamp<int64_t>(
            std::max<int64_t>(minFramesVbv, windowVbv), 320000LL, 4000000LL));
    }

    AnnexBFrameInfo HostVideoEncoder::InspectAnnexBFrame(
        proto::VideoCodecId codecId,
        const uint8_t* data,
        size_t len)
    {
        AnnexBFrameInfo info{};
        if (!data || len < 5) return info;
        if (codecId != proto::VideoCodecId::H264 && codecId != proto::VideoCodecId::HEVC) return info;

        auto findStartCode = [&](size_t from, size_t& scLen) -> size_t
        {
            for (size_t i = from; i + 3 < len; ++i)
            {
                if (data[i] == 0 && data[i + 1] == 0)
                {
                    if (data[i + 2] == 1)
                    {
                        scLen = 3;
                        return i;
                    }
                    if (i + 3 < len && data[i + 2] == 0 && data[i + 3] == 1)
                    {
                        scLen = 4;
                        return i;
                    }
                }
            }
            scLen = 0;
            return len;
        };

        bool hasSps = false;
        bool hasPps = false;
        size_t scLen = 0;
        size_t pos = findStartCode(0, scLen);
        while (pos < len)
        {
            const size_t nalStart = pos + scLen;
            size_t nextScLen = 0;
            const size_t nextPos = findStartCode(nalStart, nextScLen);
            if (nalStart < nextPos)
            {
                if (codecId == proto::VideoCodecId::H264)
                {
                    const uint8_t nalType = data[nalStart] & 0x1FU;
                    if (nalType == 5) info.hasIdr = true;
                    else if (nalType == 7) hasSps = true;
                    else if (nalType == 8) hasPps = true;
                }
                else if (codecId == proto::VideoCodecId::HEVC)
                {
                    const uint8_t nalType = (data[nalStart] >> 1) & 0x3FU;
                    if (nalType == 19 || nalType == 20) info.hasIdr = true;
                    else if ((nalType >= 16 && nalType <= 18) || nalType == 21) info.hasCraOrBla = true;
                    else if (nalType == 33) hasSps = true;
                    else if (nalType == 34) hasPps = true;
                }
            }
            pos = nextPos;
            scLen = nextScLen;
        }

        info.hasParamSets = hasSps && hasPps;
        return info;
    }

    HostVideoEncoder::~HostVideoEncoder()
    {
        Shutdown();
    }

    void HostVideoEncoder::ExcludeEncoderForSession(const std::string& ffmpegName)
    {
        if (ffmpegName.empty()) return;
        if (std::find(m_ExcludedEncoders.begin(), m_ExcludedEncoders.end(), ffmpegName) == m_ExcludedEncoders.end())
        {
            m_ExcludedEncoders.push_back(ffmpegName);
        }
    }

    bool HostVideoEncoder::RequiresImmediateRecovery() const
    {
        return m_LastCodecError == AVERROR_EOF ||
            (m_LastCodecError < 0 && m_EncoderName.ends_with("_qsv"));
    }

    bool HostVideoEncoder::EnableQsvCompatibility()
    {
        if (m_QsvCompatibility) return false;
        m_QsvCompatibility = true;
        return true;
    }

    void HostVideoEncoder::UpdateBitrate(int bitrateKbps)
    {
        if (!m_CodecCtx || !m_RuntimeBitrate) return;
        const int minKbps = m_IsWanRoute ? video::kWanMinBitrateKbps : 500;
        const int clamped = std::clamp(bitrateKbps, minKbps, 500000);
        if (clamped == m_ActiveBitrateKbps) return;
        const int64_t bps = static_cast<int64_t>(clamped) * 1000LL;
        m_CodecCtx->bit_rate = bps;
        m_CodecCtx->rc_max_rate = m_IsWanRoute ? ((bps * 23LL) / 20LL) : ((bps * 6LL) / 5LL);


        m_CodecCtx->rc_buffer_size = ComputeVbvBufferBits(clamped, m_ActiveFps, m_IsWanRoute);
        m_CodecCtx->rc_initial_buffer_occupancy = (m_CodecCtx->rc_buffer_size * 3) / 4;
        m_ActiveBitrateKbps = clamped;
    }

    void HostVideoEncoder::ReportNvencStall(bool d3dOnly)
    {
        std::string gpu;
        bool d3d;
        {
            std::lock_guard lock(g_WorkingEncoderCacheMutex);
            if (m_WatchedNvencGpu.empty() || m_ReportedStall || (d3dOnly && !m_WatchedD3dInput)) return;
            gpu = m_WatchedNvencGpu;
            d3d = m_WatchedD3dInput;
            auto& health = g_NvencHealth[gpu];
            auto& path = d3d ? health.d3d : health.systemMemory;
            ++path.outstanding;
            path.untilMs = NowMillis() + 300000;
            m_ReportedStall = true;
        }
        OSM_LOG_WARN("NVENC stall guard gpu=%s input=%s, avoiding this path until released and for at least 5 min",
                     gpu.c_str(), d3d ? "D3D11" : "system-memory");
    }

    void HostVideoEncoder::Shutdown()
    {
        HostVideoProgress::Scope step(m_Progress, "encoder-close");
        m_LastCodecError = 0;
        m_ConvertedPixelRevision = 0;
        sws_freeContext(m_Nv12ToPlanar);
        m_Nv12ToPlanar = nullptr;
        if (m_SwsCtx)
        {
            sws_freeContext(m_SwsCtx);
            m_SwsCtx = nullptr;
        }
        m_SwsSrcFmt = AV_PIX_FMT_NONE;
        if (m_Pkt)
        {
            av_packet_free(&m_Pkt);
        }
        if (m_YuvFrame)
        {
            av_frame_free(&m_YuvFrame);
        }
        av_frame_free(&m_HardwareFrame);
        av_frame_free(&m_D3dInputFrame);
        av_buffer_unref(&m_D3dFramesCtx);
        if (m_CodecCtx)
        {
            avcodec_free_context(&m_CodecCtx);
        }
        m_UsingQsv.store(false, std::memory_order_relaxed);
        if (m_OwnedEncoderDevice)
        {
            m_OwnedEncoderDevice->Release();
            m_OwnedEncoderDevice = nullptr;
        }
        m_HdrActive = false;
        m_PqHdrActive = false;
        m_Yuv444Active = false;
        m_IsNvenc = false;
        m_RuntimeBitrate = false;
        if (m_CrashGuardArmed)
        {
            video::EncoderCrashGuard::Instance().Disarm();
            m_CrashGuardArmed = false;
        }
        m_HealthyEncodedFrames = 0;
        m_PendingForcedPts = -1;
        m_ForcedIdrMissCount = 0;
        m_ConsecutiveForcedIdrMisses = 0;
        m_ActiveGpuName.clear();
        m_ActiveGpuId.clear();
        m_CachedParamSets.clear();
        {
            std::lock_guard lock(g_WorkingEncoderCacheMutex);
            if (m_ReportedStall)
            {
                auto& health = g_NvencHealth.at(m_WatchedNvencGpu);
                auto& path = m_WatchedD3dInput ? health.d3d : health.systemMemory;
                --path.outstanding;
                m_ReportedStall = false;
            }
            m_WatchedNvencGpu.clear();
        }
    }

    bool HostVideoEncoder::Initialize(
        int srcWidth,
        int srcHeight,
        int outWidth,
        int outHeight,
        int fps,
        int bitrateKbps,
        int codecPreference,
        int encoderPreference,
        bool enableHdr,
        bool enableYuv444,
        ID3D11Device* captureDevice,
        const std::string& preferredGpuId,
        bool allowHardwareFrames,
        bool isWanRoute,
        bool allowIntraRefresh)
    {
        HostVideoProgress::Scope step(m_Progress, "encoder-open");
        Shutdown();
        m_SkippedStalledNvenc = false;

        m_SrcWidth = srcWidth;
        m_SrcHeight = srcHeight;
        const int width = std::max(2, (outWidth > 0 ? outWidth : srcWidth) & ~1);
        const int height = std::max(2, (outHeight > 0 ? outHeight : srcHeight) & ~1);
        const bool portrait = srcWidth < srcHeight;
        const double scale = std::max({1.0, (portrait ? 144.0 : 256.0) / width,
            (portrait ? 256.0 : 144.0) / height});
        m_OutWidth = static_cast<int>(std::ceil(width * scale / 2)) * 2;
        m_OutHeight = static_cast<int>(std::ceil(height * scale / 2)) * 2;
        m_Pts = 0;
        m_IsWanRoute = isWanRoute;
        m_AllowIntraRefresh = allowIntraRefresh && !isWanRoute && fps >= 120;
        m_LastErrorCode.clear();
        m_HdrActive = false;
        m_Yuv444Active = false;
        m_ForcedIdrMissCount = 0;
        m_ConsecutiveForcedIdrMisses = 0;
        m_ForceIdr.store(true);

        const std::vector<EncoderCandidate> allCandidates = {
            {"av1_nvenc", proto::VideoCodecId::AV1, "AV1", true},
            {"av1_amf", proto::VideoCodecId::AV1, "AV1", true},
            {"av1_qsv", proto::VideoCodecId::AV1, "AV1", true},
            {"av1_mf", proto::VideoCodecId::AV1, "AV1", true},
            {"hevc_nvenc", proto::VideoCodecId::HEVC, "HEVC", true},
            {"hevc_amf", proto::VideoCodecId::HEVC, "HEVC", true},
            {"hevc_qsv", proto::VideoCodecId::HEVC, "HEVC", true},
            {"hevc_mf", proto::VideoCodecId::HEVC, "HEVC", true},
            {"h264_nvenc", proto::VideoCodecId::H264, "H.264", true},
            {"h264_amf", proto::VideoCodecId::H264, "H.264", true},
            {"h264_qsv", proto::VideoCodecId::H264, "H.264", true},
            {"h264_mf", proto::VideoCodecId::H264, "H.264", true},
            {"libopenh264", proto::VideoCodecId::H264, "H.264", false},
            {"libsvtav1", proto::VideoCodecId::AV1, "AV1", false},
        };

        auto matchesCodec = [codecPreference](proto::VideoCodecId cid)
        {
            if (codecPreference == 1) return cid == proto::VideoCodecId::H264;
            if (codecPreference == 2) return cid == proto::VideoCodecId::HEVC;
            if (codecPreference == 3) return cid == proto::VideoCodecId::AV1;
            return true;
        };

        std::vector<EncoderCandidate> ordered;
        for (const auto& c : allCandidates)
        {
            if (!matchesCodec(c.codecId)) continue;
            if (encoderPreference == 1 && !c.isHardware) continue;
            if (encoderPreference == 2 && c.isHardware) continue;
            if (codecPreference == 0 && enableHdr && c.codecId == proto::VideoCodecId::H264) continue;
            if (codecPreference == 0 && !enableHdr && c.codecId == proto::VideoCodecId::AV1) continue;
            ordered.push_back(c);
        }
        if (codecPreference == 0)
        {
            for (const auto& c : allCandidates)
            {
                if (encoderPreference == 1 && !c.isHardware) continue;
                if (encoderPreference == 2 && c.isHardware) continue;
                bool already = (enableHdr && c.codecId != proto::VideoCodecId::H264) || (!enableHdr && c.codecId !=
                    proto::VideoCodecId::AV1);
                if (!already) ordered.push_back(c);
            }
        }

        auto isExcluded = [this](const char* name)
        {
            return std::find(m_ExcludedEncoders.begin(), m_ExcludedEncoders.end(), name) != m_ExcludedEncoders.end();
        };

        LUID captureLuid{};
        uint32_t captureVendorId = 0;
        std::string captureGpuName;
        const bool hasCaptureAdapter = GetD3D11DeviceAdapterInfo(captureDevice, captureLuid, captureVendorId,
                                                                 &captureGpuName);

        const std::string trimmedPreferredGpuId = TrimAscii(preferredGpuId);
        const bool hasCustomGpuRequest = !IsAutoGpuId(trimmedPreferredGpuId);
        const std::string encCacheKey = MakeEncoderCacheKey(
            codecPreference, encoderPreference, enableHdr, enableYuv444,
            hasCustomGpuRequest ? trimmedPreferredGpuId : std::string("auto"),
            hasCaptureAdapter, captureLuid);

        WorkingEncoderEntry cachedEntry{};
        {
            std::lock_guard<std::mutex> cl(g_WorkingEncoderCacheMutex);
            auto it = g_WorkingEncoderCache.find(encCacheKey);
            if (it != g_WorkingEncoderCache.end()) cachedEntry = it->second;
        }

        auto finalizeOpenEncoder = [&](const EncoderCandidate& cand, const std::string& activeGpuId,
                                       const std::string& activeGpuName,
                                       ID3D11Device* ownedDevice) -> bool
        {
            if (ownedDevice)
            {
                ownedDevice->AddRef();
                m_OwnedEncoderDevice = ownedDevice;
            }
            m_ActiveGpuId = activeGpuId;
            m_ActiveGpuName = activeGpuName;

            {
                std::lock_guard<std::mutex> cl(g_WorkingEncoderCacheMutex);
                g_WorkingEncoderCache[encCacheKey] = {cand.ffmpegName, activeGpuId};
                if (m_IsNvenc)
                {
                    m_WatchedNvencGpu = activeGpuId;
                    m_WatchedD3dInput = m_CodecCtx->hw_frames_ctx != nullptr;
                }
            }
            m_YuvFrame = av_frame_alloc();
            if (m_CodecCtx->hw_frames_ctx) m_HardwareFrame = av_frame_alloc();
            if (m_D3dFramesCtx) m_D3dInputFrame = av_frame_alloc();
            if (!m_YuvFrame || (m_CodecCtx->hw_frames_ctx && !m_HardwareFrame) ||
                (m_D3dFramesCtx && !m_D3dInputFrame))
            {
                Shutdown();
                return false;
            }
            m_YuvFrame->format = m_HardwareFrame
                ? reinterpret_cast<const AVHWFramesContext*>(m_CodecCtx->hw_frames_ctx->data)->sw_format
                : m_CodecCtx->pix_fmt;
            m_YuvFrame->width = m_OutWidth;
            m_YuvFrame->height = m_OutHeight;
            m_YuvFrame->color_primaries = m_CodecCtx->color_primaries;
            m_YuvFrame->color_trc = m_CodecCtx->color_trc;
            m_YuvFrame->colorspace = m_CodecCtx->colorspace;
            m_YuvFrame->color_range = m_CodecCtx->color_range;
            if (av_frame_get_buffer(m_YuvFrame, 32) < 0)
            {
                Shutdown();
                return false;
            }

            if (m_PqHdrActive)
            {
                m_HdrColumns.resize(m_OutWidth);
                m_HdrRows.resize(m_OutHeight);
                for (int x = 0; x < m_OutWidth; ++x)
                    m_HdrColumns[x] = static_cast<int>(static_cast<int64_t>(x) * m_SrcWidth / m_OutWidth);
                for (int y = 0; y < m_OutHeight; ++y)
                    m_HdrRows[y] = static_cast<int>(static_cast<int64_t>(y) * m_SrcHeight / m_OutHeight);
                if (AVMasteringDisplayMetadata* mdm =
                    av_mastering_display_metadata_create_side_data(m_YuvFrame))
                {
                    mdm->display_primaries[0][0] = av_make_q(708, 1000);
                    mdm->display_primaries[0][1] = av_make_q(292, 1000);
                    mdm->display_primaries[1][0] = av_make_q(170, 1000);
                    mdm->display_primaries[1][1] = av_make_q(797, 1000);
                    mdm->display_primaries[2][0] = av_make_q(131, 1000);
                    mdm->display_primaries[2][1] = av_make_q(46, 1000);
                    mdm->white_point[0] = av_make_q(3127, 10000);
                    mdm->white_point[1] = av_make_q(3290, 10000);
                    mdm->min_luminance = av_make_q(50, 10000);
                    mdm->max_luminance = av_make_q(1000, 1);
                    mdm->has_primaries = 1;
                    mdm->has_luminance = 1;
                }
                if (AVContentLightMetadata* cll = av_content_light_metadata_create_side_data(m_YuvFrame))
                {
                    cll->MaxCLL = 1000;
                    cll->MaxFALL = 400;
                }
            }

            m_Pkt = av_packet_alloc();
            if (!m_Pkt || (!m_PqHdrActive && !EnsureSwsContext(AV_PIX_FMT_BGRA)))
            {
                Shutdown();
                return false;
            }

            OSM_LOG_INFO(
                "HostVideoEncoder initialized: %s (%s, gpu=%s, %dx%d @ %dfps, %d kbps, vbv=%dB, wan=%d, hdr=%d, pq=%d, yuv444=%d, D3D11 input=%d)",
                m_EncoderName.c_str(), m_CodecName.c_str(),
                m_ActiveGpuName.empty() ? "Auto" : m_ActiveGpuName.c_str(),
                m_OutWidth, m_OutHeight, fps, bitrateKbps,
                m_CodecCtx ? (m_CodecCtx->rc_buffer_size / 8) : 0, m_IsWanRoute ? 1 : 0,
                m_HdrActive ? 1 : 0, m_PqHdrActive ? 1 : 0, m_Yuv444Active ? 1 : 0, m_HardwareFrame ? 1 : 0);
            return true;
        };

        std::vector<EncoderCandidate> vendorHwCandidates;
        std::vector<EncoderCandidate> mfHwCandidates;
        std::vector<EncoderCandidate> softwareCandidates;
        for (const auto& cand : ordered)
        {
            if (isExcluded(cand.ffmpegName)) continue;
            if (!cand.isHardware)
            {
                softwareCandidates.push_back(cand);
            }
            else if (std::strstr(cand.ffmpegName, "_mf") != nullptr)
            {
                mfHwCandidates.push_back(cand);
            }
            else
            {
                vendorHwCandidates.push_back(cand);
            }
        }


        if (encoderPreference != 2)
        {
            const std::string dataDir = GetNetworkPreferences().GetDataDirectory();
            auto& crashGuard = video::EncoderCrashGuard::Instance();
            crashGuard.EnsureInitialized(dataDir);
            if (const std::string crashSummary = crashGuard.ConsumeLastDetectedCrashSummary(); !crashSummary.empty())
            {
                OSM_LOG_WARN("Encoder crash guard: previous process crashed in %s; demoting/disabling zero-copy for 24h",
                             crashSummary.c_str());
            }

            const auto compliantGpus = EnumerateCompliantGpus();
            std::unordered_map<uint32_t, int> vendorGpuCount;
            for (const auto& g : compliantGpus)
            {
                vendorGpuCount[g.vendorId]++;
            }

            std::vector<GpuAdapterRecord> orderedGpus;
            std::string matchedPreferredGpuId;
            std::string matchedPreferredGpuName;
            bool preferredGpuUnavailable = false;

            auto appendIfNew = [&](const GpuAdapterRecord& rec)
            {
                const bool exists = std::any_of(orderedGpus.begin(), orderedGpus.end(), [&](const GpuAdapterRecord& x)
                {
                    return LuidsEqual(x.luid, rec.luid);
                });
                if (!exists) orderedGpus.push_back(rec);
            };

            if (hasCustomGpuRequest)
            {
                if (!IsValidGpuIdFormat(trimmedPreferredGpuId))
                {
                    preferredGpuUnavailable = true;
                    OSM_LOG_WARN(
                        "HostVideoEncoder: preferred GPU ID '%s' does not match valid specification; automatically falling back to available GPUs",
                        trimmedPreferredGpuId.c_str());
                }
                else if (const GpuAdapterRecord* matched = FindGpuById(compliantGpus, trimmedPreferredGpuId))
                {
                    matchedPreferredGpuId = matched->id;
                    matchedPreferredGpuName = matched->name;
                    appendIfNew(*matched);
                }
                else
                {
                    preferredGpuUnavailable = true;
                    OSM_LOG_WARN(
                        "HostVideoEncoder: preferred GPU '%s' is unavailable or non-compliant; automatically falling back to available GPUs",
                        trimmedPreferredGpuId.c_str());
                }
            }

            if (hasCaptureAdapter)
            {
                if (const GpuAdapterRecord* capGpu = FindGpuByLuid(compliantGpus, captureLuid))
                {
                    appendIfNew(*capGpu);
                }
            }
            for (const auto& g : compliantGpus)
            {
                appendIfNew(g);
            }

            // Universal auto GPU scoring (M-1): prefer capture GPU for zero-copy and RTD3 dGPU sleep
            // when healthy; automatically demote any crash-penalized GPU behind healthy alternatives,
            // and check both D3D and system-memory NVENC stall guards.
            auto scoreAutoGpu = [&](const GpuAdapterRecord& rec) -> int
            {
                int score = 0;
                const int penalty = crashGuard.GetMaxPenaltyForGpu(dataDir, rec.id);
                if (penalty >= 2) score -= 1000;
                else if (penalty == 1) score -= 200;

                const bool isCap = (captureDevice != nullptr && hasCaptureAdapter && LuidsEqual(rec.luid, captureLuid));
                if (isCap) score += 120;
                if (rec.vendorId == 0x10DE)
                {
                    bool nvencUnhealthy = false;
                    {
                        std::lock_guard lock(g_WorkingEncoderCacheMutex);
                        if (const auto it = g_NvencHealth.find(rec.id); it != g_NvencHealth.end())
                        {
                            const auto now = NowMillis();
                            nvencUnhealthy = it->second.systemMemory.Active(now) || it->second.d3d.Active(now);
                        }
                    }
                    if (!nvencUnhealthy) score += 80;
                }
                if (rec.dedicatedVideoMemoryMb >= 2048U) score += 20;
                return score;
            };
            const size_t sortBeginIdx = matchedPreferredGpuId.empty() ? 0U : 1U;
            if (orderedGpus.size() > sortBeginIdx + 1U)
            {
                std::stable_sort(orderedGpus.begin() + static_cast<ptrdiff_t>(sortBeginIdx), orderedGpus.end(),
                                 [&](const GpuAdapterRecord& a, const GpuAdapterRecord& b)
                                 {
                                     return scoreAutoGpu(a) > scoreAutoGpu(b);
                                 });
            }

            for (const auto& gpu : orderedGpus)
            {
                const char* vendorTag = VendorIdToEncoderTag(gpu.vendorId);
                if (!vendorTag) continue;

                std::vector<EncoderCandidate> gpuCandidates;
                for (const auto& cand : vendorHwCandidates)
                {
                    if (std::strstr(cand.ffmpegName, vendorTag) != nullptr)
                    {
                        gpuCandidates.push_back(cand);
                    }
                }
                if (gpuCandidates.empty()) continue;

                bool useHardwareFrames = allowHardwareFrames;
                if (gpu.vendorId == 0x10DE)
                {
                    NvencGpuHealth health;
                    {
                        std::lock_guard lock(g_WorkingEncoderCacheMutex);
                        const auto it = g_NvencHealth.find(gpu.id);
                        if (it != g_NvencHealth.end()) health = it->second;
                    }
                    const auto now = NowMillis();
                    if (health.systemMemory.Active(now))
                    {
                        m_SkippedStalledNvenc = true;
                        OSM_LOG_WARN("Skipping stalled NVENC on %s, trying another encoder", gpu.name.c_str());
                        continue;
                    }
                    if (health.d3d.Active(now))
                    {
                        useHardwareFrames = false;
                        OSM_LOG_WARN("NVENC compatibility on %s, using system-memory input", gpu.name.c_str());
                    }
                }

                if (!cachedEntry.ffmpegName.empty() &&
                    (cachedEntry.gpuId.empty() || cachedEntry.gpuId == gpu.id))
                {
                    auto it = std::find_if(gpuCandidates.begin(), gpuCandidates.end(),
                                           [&](const EncoderCandidate& c)
                                           {
                                               return cachedEntry.ffmpegName == c.ffmpegName;
                                           });
                    if (it != gpuCandidates.end() && it != gpuCandidates.begin())
                    {
                        EncoderCandidate fastHit = *it;
                        gpuCandidates.erase(it);
                        gpuCandidates.insert(gpuCandidates.begin(), fastHit);
                    }
                }

                std::stable_sort(gpuCandidates.begin(), gpuCandidates.end(),
                                 [&](const EncoderCandidate& a, const EncoderCandidate& b)
                                 {
                                     return crashGuard.GetPenaltyLevel(dataDir, a.ffmpegName, gpu.id) <
                                            crashGuard.GetPenaltyLevel(dataDir, b.ffmpegName, gpu.id);
                                 });

                const bool isUserPreferred = (!matchedPreferredGpuId.empty() && gpu.id == matchedPreferredGpuId);
                const bool isCapGpu = (captureDevice != nullptr && hasCaptureAdapter &&
                    LuidsEqual(gpu.luid, captureLuid));

                Microsoft::WRL::ComPtr<ID3D11Device> createdDevice;
                Microsoft::WRL::ComPtr<ID3D11DeviceContext> createdContext;
                ID3D11Device* targetD3dDevice = nullptr;
                if (isCapGpu)
                {
                    targetD3dDevice = captureDevice;
                }
                else if (CreateD3D11DeviceForLuid(gpu.luid, false, createdDevice, createdContext))
                {
                    targetD3dDevice = createdDevice.Get();
                }

                if (!targetD3dDevice)
                {
                    if (isUserPreferred)
                    {
                        OSM_LOG_WARN(
                            "HostVideoEncoder: failed to create D3D11 device on preferred GPU '%s'; trying fallback GPUs",
                            gpu.name.c_str());
                    }
                    continue;
                }

                EncoderGpuTarget target{};
                target.device = targetD3dDevice;
                target.vendorId = gpu.vendorId;
                target.vendorOrdinal = gpu.vendorOrdinal;
                target.isCaptureDevice = isCapGpu;
                target.isUserPreferred = isUserPreferred;
                target.sameVendorSingleGpu = (vendorGpuCount[gpu.vendorId] <= 1);
                target.gpuId = gpu.id;
                target.gpuName = gpu.name;

                for (const auto& cand : gpuCandidates)
                {
                    const int candPenalty = crashGuard.GetPenaltyLevel(dataDir, cand.ffmpegName, gpu.id);
                    // Defer heavily penalized (>= 2) HW encoders behind MediaFoundation/SW fallback (H-4)
                    // unless the user explicitly requested hardware-only or pinned this GPU.
                    if (candPenalty >= 2 && !isUserPreferred && encoderPreference != 1)
                    {
                        OSM_LOG_WARN("Encoder crash guard: deferring %s on %s (penalty=%d) behind MF/SW fallback",
                                     cand.ffmpegName, gpu.name.c_str(), candPenalty);
                        continue;
                    }
                    const bool candHwFrames = useHardwareFrames && (candPenalty == 0);
                    if (candPenalty > 0)
                    {
                        OSM_LOG_WARN("Encoder crash guard active for %s on %s (penalty=%d); using system-memory input",
                                     cand.ffmpegName, gpu.name.c_str(), candPenalty);
                    }
                    if (TryOpenCandidate(cand, fps, bitrateKbps, enableHdr, enableYuv444,
                                         &target, candHwFrames))
                    {
                        if (hasCustomGpuRequest && !isUserPreferred && !preferredGpuUnavailable)
                        {
                            OSM_LOG_WARN(
                                "HostVideoEncoder: preferred GPU '%s' (%s) could not encode with requested profile; automatically fell back to GPU '%s' (%s)",
                                matchedPreferredGpuName.c_str(), matchedPreferredGpuId.c_str(),
                                gpu.name.c_str(), cand.ffmpegName);
                        }
                        else if (hasCustomGpuRequest && preferredGpuUnavailable)
                        {
                            OSM_LOG_INFO(
                                "HostVideoEncoder: fallback succeeded on available GPU '%s' (%s)",
                                gpu.name.c_str(), cand.ffmpegName);
                        }
                        return finalizeOpenEncoder(cand, gpu.id, gpu.name,
                                                   isCapGpu ? nullptr : createdDevice.Get());
                    }
                }

                if (isUserPreferred)
                {
                    OSM_LOG_WARN(
                        "HostVideoEncoder: preferred GPU '%s' (%s) failed to initialize any hardware encoder (codecPref=%d, hdr=%d, yuv444=%d); trying fallback GPUs",
                        gpu.name.c_str(), gpu.id.c_str(), codecPreference,
                        enableHdr ? 1 : 0, enableYuv444 ? 1 : 0);
                }
            }


            std::stable_sort(mfHwCandidates.begin(), mfHwCandidates.end(),
                             [&](const EncoderCandidate& a, const EncoderCandidate& b)
                             {
                                 return crashGuard.GetPenaltyLevel(dataDir, a.ffmpegName, {}) <
                                        crashGuard.GetPenaltyLevel(dataDir, b.ffmpegName, {});
                             });
            for (const auto& cand : mfHwCandidates)
            {
                const int mfPenalty = crashGuard.GetPenaltyLevel(dataDir, cand.ffmpegName, {});
                if (mfPenalty >= 2 && encoderPreference != 1)
                {
                    OSM_LOG_WARN("Encoder crash guard: skipping penalized MediaFoundation %s (penalty=%d)",
                                 cand.ffmpegName, mfPenalty);
                    continue;
                }
                if (TryOpenCandidate(cand, fps, bitrateKbps, enableHdr, enableYuv444, nullptr, false))
                {
                    if (hasCustomGpuRequest)
                    {
                        OSM_LOG_WARN(
                            "HostVideoEncoder: preferred GPU '%s' unavailable/unsupported; fell back to MediaFoundation (%s)",
                            trimmedPreferredGpuId.c_str(), cand.ffmpegName);
                    }
                    return finalizeOpenEncoder(cand, {}, "MediaFoundation", nullptr);
                }
            }
        }


        if (encoderPreference != 1)
        {
            for (const auto& cand : softwareCandidates)
            {
                if (TryOpenCandidate(cand, fps, bitrateKbps, enableHdr, enableYuv444, nullptr, false))
                {
                    if (hasCustomGpuRequest && encoderPreference != 2)
                    {
                        OSM_LOG_WARN(
                            "HostVideoEncoder: no compatible hardware GPU encoder available; fell back to software encoder %s",
                            cand.ffmpegName);
                    }
                    return finalizeOpenEncoder(cand, {}, "CPU", nullptr);
                }
            }
        }

        const char* requestedCodecLabel = (codecPreference == 1)
                                              ? "H.264"
                                              : (codecPreference == 2
                                                     ? "HEVC"
                                                     : (codecPreference == 3 ? "AV1" : "AUTO"));
        if (ordered.empty())
        {
            m_LastErrorCode = std::string("HOST_ENCODER_UNSUPPORTED:") + requestedCodecLabel;
            OSM_LOG_ERROR("No encoder candidate matches requested codec=%s encoderPreference=%d",
                          requestedCodecLabel, encoderPreference);
            return false;
        }

        if (encoderPreference == 1)
        {
            m_LastErrorCode = std::string("HOST_HW_ENCODER_UNAVAILABLE:") + requestedCodecLabel;
        }
        else
        {
            m_LastErrorCode = std::string("HOST_ENCODER_INIT_FAILED:") + requestedCodecLabel;
        }
        OSM_LOG_ERROR(
            "No suitable video encoder could be initialized (code=%s, codecPref=%d, encPref=%d, %dx%d, hdr=%d, yuv444=%d)",
            m_LastErrorCode.c_str(), codecPreference, encoderPreference,
            m_OutWidth, m_OutHeight, enableHdr ? 1 : 0, enableYuv444 ? 1 : 0);
        return false;
    }

    bool HostVideoEncoder::TryOpenCandidate(const EncoderCandidate& cand, int fps, int bitrateKbps, bool wantHdr,
                                            bool wantYuv444, const EncoderGpuTarget* gpuTarget,
                                            bool allowHardwareFrames, bool compatMode)
    {
        const AVCodec* codec = avcodec_find_encoder_by_name(cand.ffmpegName);
        if (!codec) return false;

        AVCodecContext* ctx = avcodec_alloc_context3(codec);
        if (!ctx) return false;

        ctx->width = m_OutWidth;
        ctx->height = m_OutHeight;
        ctx->time_base = AVRational{1, std::max(1, fps)};
        ctx->framerate = AVRational{std::max(1, fps), 1};
        const int minKbps = m_IsWanRoute ? video::kWanMinBitrateKbps : 500;
        const int targetBitrateKbps = std::clamp(bitrateKbps, minKbps, 500000);
        ctx->bit_rate = static_cast<int64_t>(targetBitrateKbps) * 1000LL;


        ctx->rc_max_rate = m_IsWanRoute ? ((ctx->bit_rate * 23LL) / 20LL) : ((ctx->bit_rate * 6LL) / 5LL);
        ctx->rc_buffer_size = ComputeVbvBufferBits(bitrateKbps, fps, m_IsWanRoute);
        ctx->rc_initial_buffer_occupancy = (ctx->rc_buffer_size * 3) / 4;


        ctx->gop_size = std::max(1, fps * 10);
        ctx->max_b_frames = 0;
        ctx->flags |= AV_CODEC_FLAG_LOW_DELAY;

        AVPixelFormat chosenFmt = AV_PIX_FMT_NV12;
        const enum AVPixelFormat* supportedFmts = nullptr;
        int numFmts = 0;
        bool supportsP010 = false, supportsYuv444 = false, supportsYuv444p10 = false;
        bool hasNv12 = false, hasYuv420p = false, supportsD3D11 = false, supportsQsv = false;
        if (avcodec_get_supported_config(ctx, codec, AV_CODEC_CONFIG_PIX_FORMAT, 0,
                                         reinterpret_cast<const void**>(&supportedFmts), &numFmts) >= 0 &&
            supportedFmts && numFmts > 0)
        {
            for (int i = 0; i < numFmts; ++i)
            {
                if (supportedFmts[i] == AV_PIX_FMT_NV12) hasNv12 = true;
                if (supportedFmts[i] == AV_PIX_FMT_D3D11) supportsD3D11 = true;
                if (supportedFmts[i] == AV_PIX_FMT_QSV) supportsQsv = true;
                if (supportedFmts[i] == AV_PIX_FMT_YUV420P) hasYuv420p = true;
                if (supportedFmts[i] == AV_PIX_FMT_P010LE) supportsP010 = true;
                if (supportedFmts[i] == AV_PIX_FMT_YUV444P) supportsYuv444 = true;
                if (supportedFmts[i] == AV_PIX_FMT_YUV444P10LE) supportsYuv444p10 = true;
            }
            if (wantHdr && wantYuv444 && supportsYuv444p10) chosenFmt = AV_PIX_FMT_YUV444P10LE;
            else if (wantHdr && supportsP010) chosenFmt = AV_PIX_FMT_P010LE;
            else if (wantYuv444 && supportsYuv444) chosenFmt = AV_PIX_FMT_YUV444P;
            else if (hasNv12) chosenFmt = AV_PIX_FMT_NV12;
            else if (hasYuv420p) chosenFmt = AV_PIX_FMT_YUV420P;
            else chosenFmt = supportedFmts[0];
        }
        ctx->pix_fmt = chosenFmt;

        const bool hdrUsed = wantHdr && (chosenFmt == AV_PIX_FMT_P010LE || chosenFmt == AV_PIX_FMT_YUV444P10LE);
        const bool yuv444Used = (chosenFmt == AV_PIX_FMT_YUV444P || chosenFmt == AV_PIX_FMT_YUV444P10LE);
        if (wantHdr && !hdrUsed)
        {
            avcodec_free_context(&ctx);
            return false;
        }
        if (hdrUsed)
        {
            ctx->color_primaries = AVCOL_PRI_BT2020;
            ctx->color_trc = AVCOL_TRC_SMPTE2084;
            ctx->colorspace = AVCOL_SPC_BT2020_NCL;
            ctx->color_range = AVCOL_RANGE_MPEG;
        }
        else
        {
            ctx->color_primaries = AVCOL_PRI_BT709;
            ctx->color_trc = AVCOL_TRC_BT709;
            ctx->colorspace = AVCOL_SPC_BT709;
            ctx->color_range = AVCOL_RANGE_MPEG;
        }

        std::string name(cand.ffmpegName);
        const bool isNvenc = (name.find("nvenc") != std::string::npos);
        const bool isAmf = (name.find("amf") != std::string::npos);
        const bool isQsv = (name.find("qsv") != std::string::npos);
        m_UsingQsv.store(isQsv, std::memory_order_relaxed);
        const bool qsvCompatibility = isQsv && m_QsvCompatibility;
        bool intraRefreshEnabled = false;
        if (isNvenc)
        {
            av_opt_set(ctx->priv_data, "preset", "p1", 0);
            av_opt_set(ctx->priv_data, "tune", compatMode ? "ll" : "ull", 0);
            av_opt_set(ctx->priv_data, "rc", "vbr", 0);
            av_opt_set(ctx->priv_data, "zerolatency", "1", 0);
            av_opt_set(ctx->priv_data, "delay", "0", 0);
            const bool supportsForcedIdr = av_opt_set_int(ctx->priv_data, "forced-idr", 1, 0) >= 0 ||
                av_opt_set(ctx->priv_data, "forced-idr", "1", 0) >= 0;
            av_opt_set(ctx->priv_data, "b_ref_mode", "disabled", 0);
            intraRefreshEnabled = m_AllowIntraRefresh && supportsForcedIdr && !compatMode && !hdrUsed && !yuv444Used &&
                (cand.codecId == proto::VideoCodecId::HEVC || cand.codecId == proto::VideoCodecId::H264) &&
                av_opt_set_int(ctx->priv_data, "single-slice-intra-refresh", 1, 0) >= 0 &&
                av_opt_set_int(ctx->priv_data, "intra-refresh", 1, 0) >= 0;

            if (!compatMode)
            {
                av_opt_set(ctx->priv_data, "spatial-aq", "0", 0);
            }
            if (yuv444Used && name == "hevc_nvenc")
            {
                av_opt_set(ctx->priv_data, "profile", "rext", 0);
            }
            else if (hdrUsed && name == "hevc_nvenc")
            {
                av_opt_set(ctx->priv_data, "profile", "main10", 0);
            }
        }
        else if (isAmf)
        {
            av_opt_set(ctx->priv_data, "usage", "ultralowlatency", 0);
            av_opt_set(ctx->priv_data, "quality", "balanced", 0);
            av_opt_set(ctx->priv_data, "rc", "vbr_latency", 0);
            av_opt_set(ctx->priv_data, "vbaq", "1", 0);
            av_opt_set(ctx->priv_data, "header_insertion_mode", "idr", 0);
            av_opt_set_int(ctx->priv_data, "forced_idr", 1, 0);
            if (hdrUsed && name == "hevc_amf")
            {
                av_opt_set(ctx->priv_data, "profile", "main10", 0);
            }
            if (m_IsWanRoute && (name == "hevc_amf" || name == "h264_amf"))
            {
                av_opt_set_int(ctx->priv_data, "max_au_size", ctx->rc_buffer_size, 0);
            }
        }
        else if (isQsv)
        {
            av_opt_set(ctx->priv_data, "preset", "veryfast", 0);
            av_opt_set(ctx->priv_data, "async_depth", "1", 0);
            av_opt_set_int(ctx->priv_data, "forced_idr", 1, 0);
            if (hdrUsed && cand.codecId == proto::VideoCodecId::HEVC)
                av_opt_set(ctx->priv_data, "profile", "main10", 0);
            if (qsvCompatibility)
            {
                ctx->rc_max_rate = ctx->bit_rate;
                ctx->rc_buffer_size = 0;
                ctx->rc_initial_buffer_occupancy = 0;
                if (cand.codecId == proto::VideoCodecId::HEVC)
                    av_opt_set_int(ctx->priv_data, "gpb", 0, 0);
            }
        }
        else if (name.find("_mf") != std::string::npos)
        {
            av_opt_set(ctx->priv_data, "rate_control", "cbr", 0);
            av_opt_set_int(ctx->priv_data, "hw_encoding", 1, 0);
            av_opt_set_int(ctx->priv_data, "low_latency", 1, 0);
            av_opt_set(ctx->priv_data, "scenario", "live_streaming", 0);
        }
        else if (name == "libopenh264")
        {
            av_opt_set(ctx->priv_data, "slice_mode", "auto", 0);
            av_opt_set(ctx->priv_data, "rc_mode", "bitrate", 0);
            av_opt_set_int(ctx->priv_data, "allow_skip_frames", 0, 0);
        }
        else if (name == "libsvtav1")
        {
            av_opt_set_int(ctx->priv_data, "preset", 11, 0);
        }

        bool usedHwFrames = false;
        bool usedDerivedDevice = false;
        AVBufferRef* pendingD3dFrames = nullptr;
        if (gpuTarget && gpuTarget->device)
        {
            const bool vendorMatches =
                (isNvenc && gpuTarget->vendorId == 0x10DE) ||
                (isAmf && gpuTarget->vendorId == 0x1002) ||
                (isQsv && gpuTarget->vendorId == 0x8086);
            const bool allowNv12Frames = chosenFmt == AV_PIX_FMT_NV12 && !wantYuv444;
            const bool allowP010Frames = chosenFmt == AV_PIX_FMT_P010LE && gpuTarget->isCaptureDevice;
            if (vendorMatches && allowHardwareFrames && !qsvCompatibility && (allowNv12Frames || allowP010Frames))
            {
                if (supportsD3D11 && (isNvenc || isAmf))
                {
                    ctx->hw_frames_ctx = CreateD3D11Frames(gpuTarget->device, m_OutWidth, m_OutHeight, chosenFmt);
                    if (ctx->hw_frames_ctx)
                    {
                        ctx->pix_fmt = AV_PIX_FMT_D3D11;
                        usedHwFrames = true;
                    }
                }
                else if (allowNv12Frames && isQsv && supportsQsv)
                {
                    AVBufferRef* qsvFrames = nullptr;
                    if (CreateQsvDerivedD3D11Frames(gpuTarget->device, m_OutWidth, m_OutHeight,
                                                    &qsvFrames, &pendingD3dFrames))
                    {
                        ctx->hw_frames_ctx = qsvFrames;
                        ctx->pix_fmt = AV_PIX_FMT_QSV;
                        usedHwFrames = true;
                    }
                }
            }

            if (!usedHwFrames && vendorMatches)
            {
                if (isNvenc)
                {
                    av_opt_set_int(ctx->priv_data, "gpu", gpuTarget->vendorOrdinal, 0);
                }
                else if (isAmf)
                {
                    ctx->hw_device_ctx = CreateDerivedEncoderDevice(gpuTarget->device, AV_HWDEVICE_TYPE_AMF);
                    usedDerivedDevice = (ctx->hw_device_ctx != nullptr);
                }
                else if (isQsv)
                {
                    ctx->hw_device_ctx = CreateDerivedEncoderDevice(gpuTarget->device, AV_HWDEVICE_TYPE_QSV);
                    usedDerivedDevice = (ctx->hw_device_ctx != nullptr);
                }
            }
        }

        const std::string dataDir = GetNetworkPreferences().GetDataDirectory();
        if (cand.isHardware)
        {
            m_CrashGuardArmed = video::EncoderCrashGuard::Instance().Arm(
                dataDir, cand.ffmpegName, gpuTarget ? gpuTarget->gpuId : std::string(), usedHwFrames);
            m_HealthyEncodedFrames = 0;
        }
        const int openErr = avcodec_open2(ctx, codec, nullptr);
        if (openErr < 0)
        {
            if (m_CrashGuardArmed)
            {
                video::EncoderCrashGuard::Instance().Disarm();
                m_CrashGuardArmed = false;
            }
            char errBuf[AV_ERROR_MAX_STRING_SIZE] = {};
            av_make_error_string(errBuf, sizeof(errBuf), openErr);
            OSM_LOG_WARN(
                "HostVideoEncoder: %s open failed (codec=%s, gpu=%s, %dx%d, hdr=%d, yuv444=%d, d3d11=%d, compat=%d): %s (%d)",
                cand.ffmpegName, cand.codecDisplay,
                (gpuTarget && !gpuTarget->gpuName.empty()) ? gpuTarget->gpuName.c_str() : "Auto",
                m_OutWidth, m_OutHeight, wantHdr ? 1 : 0, wantYuv444 ? 1 : 0,
                usedHwFrames ? 1 : 0, compatMode ? 1 : 0, errBuf, openErr);
            av_buffer_unref(&pendingD3dFrames);
            avcodec_free_context(&ctx);
            m_UsingQsv.store(false, std::memory_order_relaxed);
            if (isNvenc && !compatMode)
            {
                if (TryOpenCandidate(cand, fps, bitrateKbps, wantHdr, wantYuv444, gpuTarget,
                                     allowHardwareFrames, true))
                {
                    return true;
                }
            }
            if (usedHwFrames && !compatMode)
            {
                if (TryOpenCandidate(cand, fps, bitrateKbps, wantHdr, wantYuv444, gpuTarget, false, false))
                {
                    return true;
                }
            }
            if (usedDerivedDevice && !compatMode && gpuTarget && gpuTarget->sameVendorSingleGpu)
            {
                EncoderGpuTarget unpinned = *gpuTarget;
                unpinned.device = nullptr;
                return TryOpenCandidate(cand, fps, bitrateKbps, wantHdr, wantYuv444, &unpinned, false, true);
            }
            return false;
        }

        if (intraRefreshEnabled)
            OSM_LOG_INFO("HostVideoEncoder(%s) LAN intra refresh enabled, period=%d", cand.ffmpegName, ctx->gop_size);
        m_CodecCtx = ctx;
        m_D3dFramesCtx = pendingD3dFrames;
        m_ActiveFps = std::max(1, fps);
        m_ActiveBitrateKbps = targetBitrateKbps;
        m_EncoderName = cand.ffmpegName;
        m_CodecName = cand.codecDisplay;
        m_CodecId = cand.codecId;
        m_IsHardware = cand.isHardware;
        m_IsNvenc = isNvenc;
        m_RuntimeBitrate = isNvenc;
        m_HdrActive = hdrUsed;
        m_PqHdrActive = hdrUsed;
        m_Yuv444Active = yuv444Used;
        m_CachedParamSets.clear();
        if (ctx->extradata && ctx->extradata_size > 0)
        {
            ExtractAnnexBParamSets(m_CodecId, ctx->extradata, static_cast<size_t>(ctx->extradata_size),
                                   m_CachedParamSets);
        }
        return true;
    }

    bool HostVideoEncoder::EnsureSwsContext(AVPixelFormat srcFmt)
    {
        if (!m_CodecCtx) return false;
        if (m_SwsCtx && m_SwsSrcFmt == srcFmt) return true;
        if (m_SwsCtx)
        {
            sws_freeContext(m_SwsCtx);
            m_SwsCtx = nullptr;
        }
        const int swsFlags = (m_SrcWidth == m_OutWidth && m_SrcHeight == m_OutHeight) ? SWS_POINT : SWS_BILINEAR;
        m_SwsCtx = sws_getContext(
            m_SrcWidth, m_SrcHeight, srcFmt,
            m_OutWidth, m_OutHeight, static_cast<AVPixelFormat>(m_YuvFrame->format),
            swsFlags, nullptr, nullptr, nullptr);
        if (!m_SwsCtx)
        {
            m_SwsSrcFmt = AV_PIX_FMT_NONE;
            return false;
        }
        const int* csCoeff = sws_getCoefficients(m_PqHdrActive ? SWS_CS_BT2020 : SWS_CS_ITU709);
        sws_setColorspaceDetails(m_SwsCtx, csCoeff, 1, csCoeff, 0, 0, 1 << 16, 1 << 16);
        m_SwsSrcFmt = srcFmt;
        return true;
    }

    bool HostVideoEncoder::FillYuvFromRgb10Pq(const uint8_t* rgb10, int srcStride)
    {
        if (!m_CodecCtx || !m_YuvFrame || !rgb10) return false;

        const auto& lut = GetBt2020Lut();

        auto sampleRgb10 = [rgb10, srcStride](int sx, int sy, int& r, int& g, int& b)
        {
            const uint32_t px = *reinterpret_cast<const uint32_t*>(rgb10 + static_cast<size_t>(sy) * srcStride +
                static_cast<size_t>(sx) * 4);
            r = static_cast<int>(px & 0x3FFU);
            g = static_cast<int>((px >> 10) & 0x3FFU);
            b = static_cast<int>((px >> 20) & 0x3FFU);
        };

        if (m_YuvFrame->format == AV_PIX_FMT_P010LE)
        {
            for (int y = 0; y < m_OutHeight; ++y)
            {
                const int sy = m_HdrRows[y];
                const uint32_t* srcRow = reinterpret_cast<const uint32_t*>(rgb10 + static_cast<size_t>(sy) * srcStride);
                auto* dstY = reinterpret_cast<uint16_t*>(m_YuvFrame->data[0] + static_cast<size_t>(y) * m_YuvFrame->
                    linesize[0]);
                for (int x = 0; x < m_OutWidth; ++x)
                {
                    uint32_t px = srcRow[m_HdrColumns[x]];
                    int r = static_cast<int>(px & 0x3FFU);
                    int g = static_cast<int>((px >> 10) & 0x3FFU);
                    int b = static_cast<int>((px >> 20) & 0x3FFU);
                    int yVal = 64 + ((lut.yr[r] + lut.yg[g] + lut.yb[b] + 32768) >> 16);
                    dstY[x] = static_cast<uint16_t>(std::clamp(yVal, 64, 940) << 6);
                }
            }

            const int uvH = m_OutHeight / 2;
            const int uvW = m_OutWidth / 2;
            for (int cy = 0; cy < uvH; ++cy)
            {
                const int sy0 = m_HdrRows[cy * 2];
                const int sy1 = m_HdrRows[cy * 2 + 1];
                auto* dstUv = reinterpret_cast<uint16_t*>(m_YuvFrame->data[1] + static_cast<size_t>(cy) * m_YuvFrame->
                    linesize[1]);
                for (int cx = 0; cx < uvW; ++cx)
                {
                    const int sx0 = m_HdrColumns[cx * 2];
                    const int sx1 = m_HdrColumns[cx * 2 + 1];
                    int r0, g0, b0, r1, g1, b1, r2, g2, b2, r3, g3, b3;
                    sampleRgb10(sx0, sy0, r0, g0, b0);
                    sampleRgb10(sx1, sy0, r1, g1, b1);
                    sampleRgb10(sx0, sy1, r2, g2, b2);
                    sampleRgb10(sx1, sy1, r3, g3, b3);
                    int r = (r0 + r1 + r2 + r3 + 2) >> 2;
                    int g = (g0 + g1 + g2 + g3 + 2) >> 2;
                    int b = (b0 + b1 + b2 + b3 + 2) >> 2;
                    int uVal = 512 + ((lut.ur[r] + lut.ug[g] + lut.ub[b] + 32768) >> 16);
                    int vVal = 512 + ((lut.vr[r] + lut.vg[g] + lut.vb[b] + 32768) >> 16);
                    dstUv[cx * 2 + 0] = static_cast<uint16_t>(std::clamp(uVal, 64, 960) << 6);
                    dstUv[cx * 2 + 1] = static_cast<uint16_t>(std::clamp(vVal, 64, 960) << 6);
                }
            }
            return true;
        }

        if (m_YuvFrame->format == AV_PIX_FMT_YUV444P10LE)
        {
            for (int y = 0; y < m_OutHeight; ++y)
            {
                const int sy = m_HdrRows[y];
                const uint32_t* srcRow = reinterpret_cast<const uint32_t*>(rgb10 + static_cast<size_t>(sy) * srcStride);
                auto* dstY = reinterpret_cast<uint16_t*>(m_YuvFrame->data[0] + static_cast<size_t>(y) * m_YuvFrame->
                    linesize[0]);
                auto* dstU = reinterpret_cast<uint16_t*>(m_YuvFrame->data[1] + static_cast<size_t>(y) * m_YuvFrame->
                    linesize[1]);
                auto* dstV = reinterpret_cast<uint16_t*>(m_YuvFrame->data[2] + static_cast<size_t>(y) * m_YuvFrame->
                    linesize[2]);
                for (int x = 0; x < m_OutWidth; ++x)
                {
                    uint32_t px = srcRow[m_HdrColumns[x]];
                    int r = static_cast<int>(px & 0x3FFU);
                    int g = static_cast<int>((px >> 10) & 0x3FFU);
                    int b = static_cast<int>((px >> 20) & 0x3FFU);
                    int yVal = 64 + ((lut.yr[r] + lut.yg[g] + lut.yb[b] + 32768) >> 16);
                    int uVal = 512 + ((lut.ur[r] + lut.ug[g] + lut.ub[b] + 32768) >> 16);
                    int vVal = 512 + ((lut.vr[r] + lut.vg[g] + lut.vb[b] + 32768) >> 16);
                    dstY[x] = static_cast<uint16_t>(std::clamp(yVal, 64, 940));
                    dstU[x] = static_cast<uint16_t>(std::clamp(uVal, 64, 960));
                    dstV[x] = static_cast<uint16_t>(std::clamp(vVal, 64, 960));
                }
            }
            return true;
        }

        if (!EnsureSwsContext(AV_PIX_FMT_X2BGR10LE)) return false;
        const uint8_t* srcSlices[4] = {rgb10, nullptr, nullptr, nullptr};
        int srcLinesizes[4] = {srcStride, 0, 0, 0};
        sws_scale(m_SwsCtx, srcSlices, srcLinesizes, 0, m_SrcHeight, m_YuvFrame->data, m_YuvFrame->linesize);
        return true;
    }

    void HostVideoEncoder::EnablePlanarNv12Input()
    {
        if (!m_YuvFrame || m_YuvFrame->format != AV_PIX_FMT_YUV420P || m_Nv12ToPlanar) return;
        m_Nv12ToPlanar = sws_getContext(m_OutWidth, m_OutHeight, AV_PIX_FMT_NV12,
            m_OutWidth, m_OutHeight, AV_PIX_FMT_YUV420P, SWS_POINT, nullptr, nullptr, nullptr);
    }

    AVPixelFormat HostVideoEncoder::GetYuv420InputFormat() const
    {
        if (m_Nv12ToPlanar) return AV_PIX_FMT_NV12;
        if (m_YuvFrame && (m_YuvFrame->format == AV_PIX_FMT_NV12 || m_YuvFrame->format == AV_PIX_FMT_P010LE))
            return static_cast<AVPixelFormat>(m_YuvFrame->format);
        return AV_PIX_FMT_NONE;
    }

    ID3D11Device* HostVideoEncoder::GetD3dInputDevice() const
    {
        if (!m_HardwareFrame || !m_CodecCtx) return nullptr;
        AVBufferRef* d3dFramesRef = m_D3dFramesCtx ? m_D3dFramesCtx : m_CodecCtx->hw_frames_ctx;
        if (!d3dFramesRef) return nullptr;
        auto* frames = reinterpret_cast<AVHWFramesContext*>(d3dFramesRef->data);
        if (!frames || !frames->device_ctx || frames->device_ctx->type != AV_HWDEVICE_TYPE_D3D11VA)
        {
            return nullptr;
        }
        return static_cast<AVD3D11VADeviceContext*>(frames->device_ctx->hwctx)->device;
    }

    bool HostVideoEncoder::PrepareHardwareFrame(ID3D11Texture2D* yuv420Texture)
    {
        HostVideoProgress::Scope step(m_Progress, yuv420Texture ? "gpu-copy" : "gpu-upload");
        auto copyTextureToD3dFrame = [&](AVBufferRef* d3dFramesRef, AVFrame* d3dFrame) -> bool
        {
            auto* frames = reinterpret_cast<AVHWFramesContext*>(d3dFramesRef->data);
            auto* d3d = static_cast<AVD3D11VADeviceContext*>(frames->device_ctx->hwctx);
            ID3D11Device* textureDevice = nullptr;
            yuv420Texture->GetDevice(&textureDevice);
            const bool sameDevice = textureDevice == d3d->device;
            if (textureDevice) textureDevice->Release();
            if (!sameDevice) return false;

            auto* target = reinterpret_cast<ID3D11Texture2D*>(d3dFrame->data[0]);
            const auto slice = static_cast<UINT>(reinterpret_cast<intptr_t>(d3dFrame->data[1]));
            D3D11_TEXTURE2D_DESC srcDesc{};
            D3D11_TEXTURE2D_DESC dstDesc{};
            yuv420Texture->GetDesc(&srcDesc);
            target->GetDesc(&dstDesc);
            if (srcDesc.Format != dstDesc.Format) return false;

            d3d->lock(d3d->lock_ctx);
            if (srcDesc.Width == dstDesc.Width && srcDesc.Height == dstDesc.Height)
            {
                d3d->device_context->CopySubresourceRegion(target, slice, 0, 0, 0, yuv420Texture, 0, nullptr);
            }
            else
            {
                const UINT copyW = std::min(srcDesc.Width, dstDesc.Width) & ~1U;
                const UINT copyH = std::min(srcDesc.Height, dstDesc.Height) & ~1U;
                D3D11_BOX srcBox{0, 0, 0, copyW, copyH, 1};
                d3d->device_context->CopySubresourceRegion(target, slice, 0, 0, 0, yuv420Texture, 0, &srcBox);
            }
            d3d->unlock(d3d->lock_ctx);
            return true;
        };

        if (m_D3dFramesCtx)
        {
            if (!m_D3dInputFrame) return false;
            av_frame_unref(m_HardwareFrame);
            av_frame_unref(m_D3dInputFrame);
            if (av_hwframe_get_buffer(m_D3dFramesCtx, m_D3dInputFrame, 0) < 0) return false;
            if (yuv420Texture)
            {
                if (!copyTextureToD3dFrame(m_D3dFramesCtx, m_D3dInputFrame)) return false;
            }
            else if (av_hwframe_transfer_data(m_D3dInputFrame, m_YuvFrame, 0) < 0)
            {
                return false;
            }

            m_HardwareFrame->format = AV_PIX_FMT_QSV;
            m_HardwareFrame->hw_frames_ctx = av_buffer_ref(m_CodecCtx->hw_frames_ctx);
            if (!m_HardwareFrame->hw_frames_ctx ||
                av_hwframe_map(m_HardwareFrame, m_D3dInputFrame, AV_HWFRAME_MAP_READ) < 0)
            {
                av_frame_unref(m_HardwareFrame);
                av_frame_unref(m_D3dInputFrame);
                return false;
            }
            m_HardwareFrame->width = m_OutWidth;
            m_HardwareFrame->height = m_OutHeight;
            return av_frame_copy_props(m_HardwareFrame, m_YuvFrame) >= 0;
        }

        av_frame_unref(m_HardwareFrame);
        if (av_hwframe_get_buffer(m_CodecCtx->hw_frames_ctx, m_HardwareFrame, 0) < 0) return false;
        if (yuv420Texture)
        {
            if (!copyTextureToD3dFrame(m_CodecCtx->hw_frames_ctx, m_HardwareFrame)) return false;
        }
        else if (av_hwframe_transfer_data(m_HardwareFrame, m_YuvFrame, 0) < 0)
        {
            return false;
        }
        return av_frame_copy_props(m_HardwareFrame, m_YuvFrame) >= 0;
    }

    bool HostVideoEncoder::EncodeFrame(
        const uint8_t* pixels,
        int srcStride,
        AVPixelFormat inputFormat,
        std::vector<EncodedPacket>& outPackets,
        uint64_t pixelRevision,
        ID3D11Texture2D* yuv420Texture)
    {
        outPackets.clear();
        return PrepareFrame(pixels, srcStride, inputFormat, pixelRevision, yuv420Texture) &&
            EncodePreparedFrame(outPackets, false);
    }

    bool HostVideoEncoder::PrepareFrame(const uint8_t* pixels, int srcStride, AVPixelFormat inputFormat,
                                        uint64_t pixelRevision, ID3D11Texture2D* yuv420Texture)
    {
        HostVideoProgress::Scope step(m_Progress, "prepare");
        m_LastSubmitUs = m_LastReceiveUs = 0;
        m_LastCodecError = 0;
        if (!m_CodecCtx || !m_YuvFrame || (yuv420Texture ? !m_HardwareFrame : !pixels)) return false;

        const bool pixelsChanged = (pixelRevision == 0 || pixelRevision != m_ConvertedPixelRevision);
        if (pixelsChanged || (m_D3dFramesCtx && yuv420Texture))
        {
            m_ConvertedPixelRevision = 0;
            if (!yuv420Texture && av_frame_make_writable(m_YuvFrame) < 0) return false;

            if (yuv420Texture)
            {
                if (!PrepareHardwareFrame(yuv420Texture)) return false;
            }
            else if (inputFormat == AV_PIX_FMT_NV12 && m_Nv12ToPlanar)
            {
                if (srcStride < m_OutWidth) return false;
                const uint8_t* planes[4] = {pixels, pixels + static_cast<size_t>(srcStride) * m_OutHeight};
                const int strides[4] = {srcStride, srcStride};
                if (sws_scale(m_Nv12ToPlanar, planes, strides, 0, m_OutHeight,
                              m_YuvFrame->data, m_YuvFrame->linesize) != m_OutHeight) return false;
            }
            else if (inputFormat == AV_PIX_FMT_NV12 || inputFormat == AV_PIX_FMT_P010LE)
            {
                if (inputFormat != GetYuv420InputFormat()) return false;
                const size_t rowBytes = static_cast<size_t>(m_OutWidth) * (inputFormat == AV_PIX_FMT_P010LE ? 2 : 1);
                if (srcStride < 0 || static_cast<size_t>(srcStride) < rowBytes) return false;
                const uint8_t* plane = pixels;
                for (int p = 0; p < 2; ++p)
                {
                    const int rows = p == 0 ? m_OutHeight : m_OutHeight / 2;
                    if (static_cast<size_t>(srcStride) == rowBytes &&
                        static_cast<size_t>(m_YuvFrame->linesize[p]) == rowBytes)
                    {
                        const size_t planeBytes = static_cast<size_t>(rows) * rowBytes;
                        std::memcpy(m_YuvFrame->data[p], plane, planeBytes);
                        plane += planeBytes;
                    }
                    else
                    {
                        for (int y = 0; y < rows; ++y)
                        {
                            std::memcpy(m_YuvFrame->data[p] + static_cast<size_t>(y) * m_YuvFrame->linesize[p],
                                        plane, rowBytes);
                            plane += srcStride;
                        }
                    }
                }
            }
            else if (inputFormat == AV_PIX_FMT_X2BGR10LE)
            {
                if (!FillYuvFromRgb10Pq(pixels, srcStride)) return false;
            }
            else
            {
                if (!EnsureSwsContext(inputFormat)) return false;
                const uint8_t* srcSlices[4] = {pixels, nullptr, nullptr, nullptr};
                int srcLinesizes[4] = {srcStride, 0, 0, 0};
                if (sws_scale(m_SwsCtx, srcSlices, srcLinesizes, 0, m_SrcHeight,
                              m_YuvFrame->data, m_YuvFrame->linesize) != m_OutHeight)
                {
                    return false;
                }
            }
            if (m_HardwareFrame && !yuv420Texture && !PrepareHardwareFrame(nullptr)) return false;
            m_ConvertedPixelRevision = pixelRevision;
        }
        else if (m_D3dFramesCtx && m_HardwareFrame)
        {
            // Keepalive re-encode on derived QSV pool: acquire a fresh unlocked surface slice.
            if (!PrepareHardwareFrame(nullptr)) return false;
        }

        return true;
    }

    bool HostVideoEncoder::EncodePreparedFrame(std::vector<EncodedPacket>& outPackets, bool retainBuffers)
    {
        HostVideoProgress::Scope step(m_Progress, "encode");
        const bool forcedIdr = m_ForceIdr.exchange(false);
        AVFrame* submitFrame = m_HardwareFrame ? m_HardwareFrame : m_YuvFrame;
        submitFrame->pts = m_Pts++;
        if (forcedIdr) m_PendingForcedPts = submitFrame->pts;
        if (forcedIdr)
        {
            submitFrame->pict_type = AV_PICTURE_TYPE_I;
            submitFrame->flags |= AV_FRAME_FLAG_KEY;
        }
        else
        {
            submitFrame->pict_type = AV_PICTURE_TYPE_NONE;
            submitFrame->flags &= ~AV_FRAME_FLAG_KEY;
        }

        auto submit = [&]
        {
            const auto beginUs = NowMicros();
            HostVideoProgress::Scope sending(m_Progress, "avcodec_send_frame");
            const int result = avcodec_send_frame(m_CodecCtx, submitFrame);
            m_LastSubmitUs += NowMicros() - beginUs;
            return result;
        };
        auto drainPackets = [&]() -> bool
        {
            while (true)
            {
                int r;
                {
                    const auto beginUs = NowMicros();
                    HostVideoProgress::Scope receiving(m_Progress, "avcodec_receive_packet");
                    r = avcodec_receive_packet(m_CodecCtx, m_Pkt);
                    m_LastReceiveUs += NowMicros() - beginUs;
                }
                if (r == AVERROR(EAGAIN))
                {
                    return true;
                }
                if (r < 0)
                {
                    m_LastCodecError = r;
                    OSM_LOG_WARN("HostVideoEncoder(%s) avcodec_receive_packet failed: %d", m_EncoderName.c_str(), r);
                    return false;
                }

                if ((m_Pkt->flags & AV_PKT_FLAG_CORRUPT) != 0)
                {
                    av_packet_unref(m_Pkt);
                    m_LastCodecError = AVERROR_INVALIDDATA;
                    ForceKeyFrame();
                    return false;
                }

                if (!m_Pkt->data || m_Pkt->size <= 0)
                {
                    av_packet_unref(m_Pkt);
                    continue;
                }
                EncodedPacket pkt;
                const bool avKey = (m_Pkt->flags & AV_PKT_FLAG_KEY) != 0;
                bool isKey = avKey;
                if (!avKey && (m_CodecId == proto::VideoCodecId::H264 || m_CodecId == proto::VideoCodecId::HEVC))
                {
                    const AnnexBFrameInfo nalInfo = InspectAnnexBFrame(
                        m_CodecId, m_Pkt->data, static_cast<size_t>(m_Pkt->size));
                    if (nalInfo.hasIdr || (nalInfo.hasCraOrBla && m_CodecCtx->max_b_frames == 0))
                    {
                        isKey = true;
                    }
                }
                pkt.isKeyFrame = isKey;
                pkt.codecId = m_CodecId;
                if (isKey)
                {
                    m_ConsecutiveForcedIdrMisses = 0;
                }


                if (m_PendingForcedPts >= 0 &&
                    (m_Pkt->pts == AV_NOPTS_VALUE || m_Pkt->pts >= m_PendingForcedPts))
                {
                    m_PendingForcedPts = -1;
                    if (!isKey)
                    {
                        ++m_ForcedIdrMissCount;
                        ++m_ConsecutiveForcedIdrMisses;
                        if (m_ForcedIdrMissCount <= 5 || (m_ForcedIdrMissCount % 25) == 0)
                        {
                            OSM_LOG_WARN(
                                "HostVideoEncoder(%s) forced IDR emitted non-keyframe packet (size=%dB, misses=%u, consec=%u)",
                                m_EncoderName.c_str(), m_Pkt->size, m_ForcedIdrMissCount,
                                m_ConsecutiveForcedIdrMisses);
                        }

                        if (m_ConsecutiveForcedIdrMisses == 1) m_ForceIdr.store(true);
                    }
                }
                if (pkt.isKeyFrame && (m_CodecId == proto::VideoCodecId::H264 || m_CodecId ==
                    proto::VideoCodecId::HEVC))
                {
                    std::vector<uint8_t> inlinePs;
                    if (ExtractAnnexBParamSets(m_CodecId, m_Pkt->data, static_cast<size_t>(m_Pkt->size), inlinePs))
                    {
                        m_CachedParamSets = std::move(inlinePs);
                    }
                    else if (!m_CachedParamSets.empty())
                    {
                        pkt.data.reserve(m_CachedParamSets.size() + static_cast<size_t>(m_Pkt->size));
                        pkt.data.insert(pkt.data.end(), m_CachedParamSets.begin(), m_CachedParamSets.end());
                        pkt.data.insert(pkt.data.end(), m_Pkt->data, m_Pkt->data + m_Pkt->size);
                    }
                }
                if (pkt.data.empty()) pkt.SetPayload(*m_Pkt, retainBuffers);
                outPackets.push_back(std::move(pkt));
                av_packet_unref(m_Pkt);
            }
        };

        int err = submit();
        if (err == AVERROR(EAGAIN))
        {
            if (!drainPackets())
            {
                if (forcedIdr) m_ForceIdr.store(true);
                return false;
            }
            err = submit();
        }
        if (err < 0)
        {
            if (forcedIdr) m_ForceIdr.store(true);
            if (err == AVERROR(EAGAIN))
            {
                return drainPackets() && !outPackets.empty();
            }
            m_LastCodecError = err;
            OSM_LOG_WARN("HostVideoEncoder(%s) avcodec_send_frame failed: %d", m_EncoderName.c_str(), err);
            return false;
        }

        if (!drainPackets())
        {
            return false;
        }

        if (m_CrashGuardArmed && !outPackets.empty())
        {
            ++m_HealthyEncodedFrames;
            if (m_HealthyEncodedFrames >= video::EncoderCrashGuard::kHealthyFramesToDisarm)
            {
                video::EncoderCrashGuard::Instance().Disarm();
                m_CrashGuardArmed = false;
            }
        }

        return true;
    }
}
