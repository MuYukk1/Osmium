#include "HostCapture.h"
#include "HostDisplaySettings.h"
#include "HostDisplayMirror.h"
#include "AdvancedTuning.h"
#include "HostSystemAgent.h"
#include "DriverSetupHelper.h"
#include "VideoStreamLimits.h"

#include <d3dcompiler.h>
#include <algorithm>
#include <cmath>
#include <cstring>
#include <string_view>

#pragma comment(lib, "d3d11.lib")
#pragma comment(lib, "dxgi.lib")
#pragma comment(lib, "d3dcompiler.lib")
#pragma comment(lib, "user32.lib")
#pragma comment(lib, "gdi32.lib")

namespace osmium
{
    using Microsoft::WRL::ComPtr;

    namespace
    {
        const char* kHdrTonemapVsSource = R"(
float4 main(uint vid : SV_VertexID) : SV_POSITION {
    float2 pos[4] = {
        float2(-1.0,  1.0),
        float2( 1.0,  1.0),
        float2(-1.0, -1.0),
        float2( 1.0, -1.0)
    };
    return float4(pos[vid], 0.0, 1.0);
}
)";

        const char* kHdrColorShaderSource = R"(
float3 PqToNits(float3 pq) {
    const float m1 = 0.1593017578125;
    const float m2 = 78.84375;
    const float c1 = 0.8359375;
    const float c2 = 18.8515625;
    const float c3 = 18.6875;
    float3 clamped = saturate(pq);
    float3 p = pow(max(clamped, 1e-12), 1.0 / m2);
    float3 num = max(p - c1, 0.0);
    float3 den = max(c2 - c3 * p, 1e-6);
    float3 nits = 10000.0 * pow(max(num / den, 1e-12), 1.0 / m1);
    return lerp(0.0, nits, step(1e-6, clamped));
}

float3 NitsToPq(float3 nits) {
    const float m1 = 0.1593017578125;
    const float m2 = 78.84375;
    const float c1 = 0.8359375;
    const float c2 = 18.8515625;
    const float c3 = 18.6875;
    float3 L = saturate(nits / 10000.0);
    float3 Lm1 = pow(max(L, 1e-12), m1);
    float3 num = c1 + c2 * Lm1;
    float3 den = 1.0 + c3 * Lm1;
    float3 pq = pow(saturate(num / den), m2);
    return lerp(0.0, pq, step(1e-9, L));
}

float3 LinearToSrgb(float3 c) {
    c = saturate(c);
    float3 lo = c * 12.92;
    float3 hi = 1.055 * pow(max(c, 1e-6), 1.0 / 2.4) - 0.055;
    return lerp(lo, hi, step(0.0031308, c));
}

float3 SrgbToLinear(float3 c) {
    return lerp(c / 12.92, pow((c + 0.055) / 1.055, 2.4), step(0.04045, c));
}

float3 Bt709ToBt2020(float3 c) {
    return float3(dot(c, float3(0.6274040, 0.3292830, 0.0433130)),
                  dot(c, float3(0.0690970, 0.9195400, 0.0113620)),
                  dot(c, float3(0.0163916, 0.0880132, 0.8955950)));
}

float3 Bt2020ToBt709(float3 c) {
    return float3(dot(c, float3( 1.660491, -0.587641, -0.072850)),
                  dot(c, float3(-0.124550,  1.132900, -0.008349)),
                  dot(c, float3(-0.018151, -0.100579,  1.118730)));
}
)";

        const char* kHdrTonemapPsSource = R"(
cbuffer CbTonemap : register(b0) {
    float sdrScale;
    uint srcMode;
    uint outPq;
    uint rotation;
};
Texture2D<float4> tex0 : register(t0);

float3 RollOffHighlights(float3 lin) {
    lin = max(lin, 0.0);
    const float knee = 0.95;
    float peak = max(lin.r, max(lin.g, lin.b));
    if (peak <= knee) {
        return lin;
    }
    float over = peak - knee;
    float newPeak = knee + (1.0 - knee) * (over / (over + 0.30));
    return saturate(lin * (newPeak / max(peak, 1e-6)));
}

float4 main(float4 pos : SV_POSITION) : SV_TARGET {
    int2 p = int2(pos.xy);
    uint w, h;
    tex0.GetDimensions(w, h);
    int2 samplePos = p;
    if (rotation == 2) samplePos = int2(p.y, int(h) - 1 - p.x);
    if (rotation == 3) samplePos = int2(int(w) - 1 - p.x, int(h) - 1 - p.y);
    if (rotation == 4) samplePos = int2(int(w) - 1 - p.y, p.x);
    float3 raw = tex0.Load(int3(samplePos, 0)).rgb;

    if (outPq != 0) {
        if (srcMode == 1) {
            return float4(saturate(raw), 1.0);
        }
        return float4(NitsToPq(max(Bt709ToBt2020(raw), 0.0) * 80.0), 1.0);
    }

    if (srcMode == 2) {
        return float4(saturate(raw), 1.0);
    }

    float scale = max(sdrScale, 1.0);
    float3 lin = float3(0.0, 0.0, 0.0);

    if (srcMode == 1) {
        lin = max(Bt2020ToBt709(PqToNits(raw) / (scale * 80.0)), 0.0);
    } else {
        lin = max(raw, 0.0) / scale;
    }

    float3 mapped = RollOffHighlights(lin);
    float3 srgb = LinearToSrgb(mapped);
    return float4(srgb, 1.0);
}
)";

        struct CbTonemapData
        {
            float sdrScale;
            uint32_t srcMode;
            uint32_t outPq;
            uint32_t rotation;
        };

        static_assert(DXGI_MODE_ROTATION_ROTATE90 == 2 && DXGI_MODE_ROTATION_ROTATE180 == 3 &&
                      DXGI_MODE_ROTATION_ROTATE270 == 4);

        constexpr bool RotationSwapsAxes(DXGI_MODE_ROTATION rotation)
        {
            return rotation == DXGI_MODE_ROTATION_ROTATE90 || rotation == DXGI_MODE_ROTATION_ROTATE270;
        }

        constexpr DXGI_MODE_ROTATION ResolveDuplicationRotation(
            DXGI_MODE_ROTATION duplication, DXGI_MODE_ROTATION output, DXGI_MODE_ROTATION desktopMode,
            UINT frameWidth, UINT frameHeight, UINT desktopWidth, UINT desktopHeight)
        {
            auto preferred = duplication == DXGI_MODE_ROTATION_UNSPECIFIED ? output : duplication;
            if (preferred <= DXGI_MODE_ROTATION_IDENTITY && desktopMode > DXGI_MODE_ROTATION_IDENTITY)
                preferred = desktopMode;

            // Keep the supported rotation that maps the actual texture to the logical desktop.
            // The dimensions can distinguish a quarter turn from identity, but not a 90 from a 270.
            for (const auto rotation : {preferred, output, desktopMode, DXGI_MODE_ROTATION_IDENTITY})
            {
                if (rotation < DXGI_MODE_ROTATION_IDENTITY || rotation > DXGI_MODE_ROTATION_ROTATE270)
                    continue;

                const bool swap = RotationSwapsAxes(rotation);
                if ((swap ? frameHeight : frameWidth) == desktopWidth &&
                    (swap ? frameWidth : frameHeight) == desktopHeight)
                {
                    return rotation;
                }
            }
            return DXGI_MODE_ROTATION_UNSPECIFIED;
        }

        static_assert(ResolveDuplicationRotation(DXGI_MODE_ROTATION_IDENTITY, DXGI_MODE_ROTATION_ROTATE90,
            DXGI_MODE_ROTATION_UNSPECIFIED, 1600, 2560, 2560, 1600) == DXGI_MODE_ROTATION_ROTATE90);
        static_assert(ResolveDuplicationRotation(DXGI_MODE_ROTATION_UNSPECIFIED, DXGI_MODE_ROTATION_UNSPECIFIED,
            DXGI_MODE_ROTATION_UNSPECIFIED, 1600, 2560, 2560, 1600) == DXGI_MODE_ROTATION_UNSPECIFIED);
        static_assert(ResolveDuplicationRotation(DXGI_MODE_ROTATION_ROTATE270, DXGI_MODE_ROTATION_ROTATE270,
            DXGI_MODE_ROTATION_UNSPECIFIED, 2560, 1600, 2560, 1600) == DXGI_MODE_ROTATION_IDENTITY);
        static_assert(ResolveDuplicationRotation(DXGI_MODE_ROTATION_ROTATE180, DXGI_MODE_ROTATION_IDENTITY,
            DXGI_MODE_ROTATION_UNSPECIFIED, 1600, 2560, 1600, 2560) == DXGI_MODE_ROTATION_ROTATE180);

        bool ReadDesktopMode(const wchar_t* name, DEVMODEW& mode)
        {
            mode = {};
            mode.dmSize = sizeof(mode);
            return name && *name && EnumDisplaySettingsExW(name, ENUM_CURRENT_SETTINGS, &mode, 0) &&
                   mode.dmPelsWidth > 0 && mode.dmPelsHeight > 0;
        }

        RECT DesktopBounds(const DEVMODEW& mode)
        {
            return {mode.dmPosition.x, mode.dmPosition.y,
                    mode.dmPosition.x + static_cast<LONG>(mode.dmPelsWidth),
                    mode.dmPosition.y + static_cast<LONG>(mode.dmPelsHeight)};
        }

        bool DesktopModeChanged(const DEVMODEW& previous, const DEVMODEW& current)
        {
            return previous.dmPelsWidth != current.dmPelsWidth || previous.dmPelsHeight != current.dmPelsHeight ||
                   previous.dmPosition.x != current.dmPosition.x || previous.dmPosition.y != current.dmPosition.y ||
                   previous.dmDisplayOrientation != current.dmDisplayOrientation;
        }

        // Composites any Win32 cursor (opaque, 32-bit alpha, monochrome mask, or XOR I-beam)
        // directly on GPU with zero GPU->CPU readback using the exact dual-background identity:
        //   out = B + dst * (W - B)
        // where B is the cursor drawn on black (0) and W is the cursor drawn on white (1).
        const char* kCursorCompositePsSource = R"(
cbuffer CbCursor : register(b0) {
    int2 cursorOrigin;
    float sdrWhiteNits;
    float pad;
};
Texture2D<float4> cleanTex : register(t0);
Texture2D<float4> curBlack : register(t1);
Texture2D<float4> curWhite : register(t2);

float4 main(float4 pos : SV_POSITION) : SV_TARGET {
    int2 p = int2(pos.xy);
    int2 c = p - cursorOrigin;
    float3 dst = cleanTex.Load(int3(p, 0)).rgb;
    float3 b = curBlack.Load(int3(c, 0)).rgb;
    float3 w = curWhite.Load(int3(c, 0)).rgb;
    if (sdrWhiteNits > 0.0) {
        if (all(b == 0.0) && all(w == 1.0)) return float4(dst, 1.0);
        float3 srgb = LinearToSrgb(Bt2020ToBt709(PqToNits(dst) / sdrWhiteNits));
        float3 blended = SrgbToLinear(saturate(b + srgb * (w - b)));
        return float4(NitsToPq(Bt709ToBt2020(blended) * sdrWhiteNits), 1.0);
    }
    return float4(saturate(b + dst * (w - b)), 1.0);
}
)";

        struct CbCursorData
        {
            int32_t originX;
            int32_t originY;
            float sdrWhiteNits;
            float pad;
        };

        const char* kP010PsSource = R"(
cbuffer CbP010 : register(b0) {
    float2 sourcePerOutput;
    uint2 sourceSize;
};
Texture2D<float4> pqRgb : register(t0);
static const float3 bt2020 = float3(0.2627, 0.6780, 0.0593);
static const float p010Scale = 64.0 / 65535.0;

float3 ReadRgb(uint2 p) {
    uint2 at = min(uint2(float2(p) * sourcePerOutput), sourceSize - uint2(1, 1));
    return pqRgb.Load(int3(int2(at), 0)).rgb;
}

float Luma(float4 pos : SV_POSITION) : SV_TARGET {
    float y = dot(ReadRgb(uint2(pos.xy)), bt2020);
    return round(64.0 + 876.0 * y) * p010Scale;
}

float2 Chroma(float4 pos : SV_POSITION) : SV_TARGET {
    uint2 p = uint2(pos.xy) * 2;
    float3 rgb = (ReadRgb(p) + ReadRgb(p + uint2(1, 0)) +
                  ReadRgb(p + uint2(0, 1)) + ReadRgb(p + uint2(1, 1))) * 0.25;
    float y = dot(rgb, bt2020);
    float2 uv = (rgb.br - y) / (2.0 * (1.0 - bt2020.br));
    return round(clamp(512.0 + 896.0 * uv, 64.0, 960.0)) * p010Scale;
}
)";

        struct CbP010Data
        {
            float sourcePerOutputX;
            float sourcePerOutputY;
            uint32_t sourceWidth;
            uint32_t sourceHeight;
        };

        // Process-wide compiled HLSL bytecode cache (plain byte vectors, zero static COM objects)
        // so reconnects skip D3DCompile overhead completely.
        std::vector<uint8_t> CompileShader(std::string_view source, const char* entry, const char* target)
        {
            ComPtr<ID3DBlob> blob;
            if (FAILED(D3DCompile(source.data(), source.size(), nullptr, nullptr, nullptr,
                                  entry, target, 0, 0, &blob, nullptr))) return {};
            const auto* bytes = static_cast<const uint8_t*>(blob->GetBufferPointer());
            return {bytes, bytes + blob->GetBufferSize()};
        }

        const std::vector<uint8_t>& GetFullscreenQuadVsBytecode()
        {
            static const auto bytecode = CompileShader(kHdrTonemapVsSource, "main", "vs_5_0");
            return bytecode;
        }

        const std::vector<uint8_t>& GetHdrTonemapPsBytecode()
        {
            static const auto bytecode = CompileShader(
                std::string(kHdrColorShaderSource) + kHdrTonemapPsSource, "main", "ps_5_0");
            return bytecode;
        }

        const std::vector<uint8_t>& GetCursorCompositePsBytecode()
        {
            static const auto bytecode = CompileShader(
                std::string(kHdrColorShaderSource) + kCursorCompositePsSource, "main", "ps_5_0");
            return bytecode;
        }

        const std::array<std::vector<uint8_t>, 2>& GetP010PsBytecode()
        {
            static const std::array bytecode{
                CompileShader(kP010PsSource, "Luma", "ps_5_0"),
                CompileShader(kP010PsSource, "Chroma", "ps_5_0")};
            return bytecode;
        }

        HRESULT CreateReadbackTexture(ID3D11Device* device, UINT width, UINT height, DXGI_FORMAT format,
                                      ID3D11Texture2D** texture)
        {
            D3D11_TEXTURE2D_DESC desc{};
            desc.Width = width;
            desc.Height = height;
            desc.MipLevels = 1;
            desc.ArraySize = 1;
            desc.Format = format;
            desc.SampleDesc.Count = 1;
            desc.Usage = D3D11_USAGE_STAGING;
            desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
            return device->CreateTexture2D(&desc, nullptr, texture);
        }

        std::wstring ResolveMonitorDeviceName(const wchar_t* gdiDeviceName)
        {
            if (!gdiDeviceName || !*gdiDeviceName) return L"";

            UINT32 pathCount = 0;
            UINT32 modeCount = 0;
            if (GetDisplayConfigBufferSizes(QDC_ONLY_ACTIVE_PATHS, &pathCount, &modeCount) == ERROR_SUCCESS &&
                pathCount > 0 && modeCount > 0)
            {
                std::vector<DISPLAYCONFIG_PATH_INFO> paths(pathCount);
                std::vector<DISPLAYCONFIG_MODE_INFO> modes(modeCount);
                if (QueryDisplayConfig(QDC_ONLY_ACTIVE_PATHS, &pathCount, paths.data(), &modeCount, modes.data(),
                                       nullptr) == ERROR_SUCCESS)
                {
                    for (UINT32 i = 0; i < pathCount; ++i)
                    {
                        DISPLAYCONFIG_SOURCE_DEVICE_NAME srcName{};
                        srcName.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME;
                        srcName.header.size = sizeof(srcName);
                        srcName.header.adapterId = paths[i].sourceInfo.adapterId;
                        srcName.header.id = paths[i].sourceInfo.id;
                        if (DisplayConfigGetDeviceInfo(&srcName.header) != ERROR_SUCCESS ||
                            _wcsicmp(srcName.viewGdiDeviceName, gdiDeviceName) != 0)
                        {
                            continue;
                        }

                        DISPLAYCONFIG_TARGET_DEVICE_NAME tgtName{};
                        tgtName.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME;
                        tgtName.header.size = sizeof(tgtName);
                        tgtName.header.adapterId = paths[i].targetInfo.adapterId;
                        tgtName.header.id = paths[i].targetInfo.id;
                        if (DisplayConfigGetDeviceInfo(&tgtName.header) == ERROR_SUCCESS)
                        {
                            std::wstring friendly(tgtName.monitorFriendlyDeviceName);
                            if (!friendly.empty())
                            {
                                return friendly;
                            }
                        }
                    }
                }
            }

            DISPLAY_DEVICEW monDev{};
            monDev.cb = sizeof(monDev);
            if (EnumDisplayDevicesW(gdiDeviceName, 0, &monDev, 0) && monDev.DeviceString[0] != L'\0')
            {
                return monDev.DeviceString;
            }

            const wchar_t* shortName = wcsrchr(gdiDeviceName, L'\\');
            return shortName ? (shortName + 1) : gdiDeviceName;
        }

        // Restrict speculative reads to the ordinary interactive desktop.
        // A failed desktop query always falls back to normal capture.
        bool OnDefaultInputDesktop()
        {
            const auto isDefault = [](HDESK desk)
            {
                wchar_t name[64]{};
                return desk && GetUserObjectInformationW(desk, UOI_NAME, name, sizeof(name), nullptr) &&
                    _wcsicmp(name, L"Default") == 0;
            };
            if (!isDefault(GetThreadDesktop(GetCurrentThreadId()))) return false;
            HDESK input = OpenInputDesktop(0, FALSE, DESKTOP_READOBJECTS);
            if (!input) return false;
            const bool normal = isDefault(input);
            CloseDesktop(input);
            return normal;
        }

        int QueryDisplayRefreshRateHz(const wchar_t* gdiDeviceName)
        {
            if (!gdiDeviceName || !*gdiDeviceName) return 0;
            DEVMODEW dm{};
            dm.dmSize = sizeof(dm);
            if (EnumDisplaySettingsExW(gdiDeviceName, ENUM_CURRENT_SETTINGS, &dm, 0) &&
                dm.dmDisplayFrequency >= 24 && dm.dmDisplayFrequency <= 500)
            {
                return static_cast<int>(dm.dmDisplayFrequency);
            }
            return 0;
        }
    }

    HostCapture::~HostCapture()
    {
        Shutdown();
        if (m_CaptureDesk) CloseDesktop(m_CaptureDesk);
    }

    std::vector<OsmiumDisplayInfo> HostCapture::EnumerateDisplays(std::vector<std::wstring>* gdiNames)
    {
        SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        if (gdiNames) gdiNames->clear();
        std::vector<OsmiumDisplayInfo> result;

        ComPtr<IDXGIFactory1> factory;
        if (FAILED(CreateDXGIFactory1(IID_PPV_ARGS(&factory))))
        {
            return result;
        }

        int globalIndex = 0;
        for (UINT a = 0;; ++a)
        {
            ComPtr<IDXGIAdapter1> adapter;
            if (factory->EnumAdapters1(a, &adapter) == DXGI_ERROR_NOT_FOUND) break;

            for (UINT o = 0;; ++o)
            {
                ComPtr<IDXGIOutput> output;
                if (adapter->EnumOutputs(o, &output) == DXGI_ERROR_NOT_FOUND) break;

                DXGI_OUTPUT_DESC desc{};
                if (FAILED(output->GetDesc(&desc)) || !desc.AttachedToDesktop) continue;

                DEVMODEW dm{};
                const bool hasDesktopMode = ReadDesktopMode(desc.DeviceName, dm);
                const RECT bounds = hasDesktopMode ? DesktopBounds(dm) : desc.DesktopCoordinates;
                int hz = 60;
                if (hasDesktopMode && dm.dmDisplayFrequency > 0)
                {
                    hz = static_cast<int>(dm.dmDisplayFrequency);
                }

                OsmiumDisplayInfo info{};
                info.index = globalIndex++;
                info.left = bounds.left;
                info.top = bounds.top;
                info.width = bounds.right - bounds.left;
                info.height = bounds.bottom - bounds.top;
                info.refreshRate = hz;
                info.isPrimary = (info.left == 0 && info.top == 0) ? 1 : 0;

                char utf8Name[128]{};
                WideCharToMultiByte(CP_UTF8, 0, desc.DeviceName, -1, utf8Name, sizeof(utf8Name), nullptr, nullptr);
                snprintf(info.name, sizeof(info.name), "Display %d (%s)", info.index + 1, utf8Name);

                std::wstring friendlyDev = ResolveMonitorDeviceName(desc.DeviceName);
                WideCharToMultiByte(CP_UTF8, 0, friendlyDev.c_str(), -1, info.deviceName, sizeof(info.deviceName),
                                    nullptr, nullptr);

                result.push_back(info);
                if (gdiNames) gdiNames->emplace_back(desc.DeviceName);
            }
        }

        return result;
    }

    bool HostCapture::Initialize(int displayIndex, bool captureCursor, const std::wstring& targetDeviceName)
    {
        Shutdown();
        m_DisplayIndex = displayIndex;
        m_TargetDeviceName = targetDeviceName;
        m_DeviceName.clear();
        SetCaptureCursor(captureCursor);

        const bool secureDesktop = targetDeviceName.empty() &&
            (HostSystemAgent::IsSessionLocked() || HostSystemAgent::IsInputDesktopSecure());
        if (!secureDesktop && InitDuplication())
        {
            OSM_LOG_INFO("HostCapture initialized DXGI Desktop Duplication on display %d (%dx%d)",
                         m_DisplayIndex, m_Width, m_Height);
            return true;
        }
        // Count the initial attempt so the first GDI frame does not immediately
        // pay for another device creation on the same display.
        if (!secureDesktop) m_LastDuplRetryMs = NowMillis();

        if (!RefreshMonitorBoundsForGdi())
        {
            if (!targetDeviceName.empty()) return false;
            m_DisplayIndex = -1;
            m_DesktopRect.left = 0;
            m_DesktopRect.top = 0;
            m_Width = GetSystemMetrics(SM_CXSCREEN);
            m_Height = GetSystemMetrics(SM_CYSCREEN);
            if (m_Width <= 0) m_Width = 1920;
            if (m_Height <= 0) m_Height = 1080;
            m_DesktopRect.right = m_Width;
            m_DesktopRect.bottom = m_Height;
        }
        OSM_LOG_WARN("DXGI Desktop Duplication unavailable; using GDI capture fallback on display %d (%dx%d)",
                     m_DisplayIndex, m_Width, m_Height);
        return true;
    }

    bool HostCapture::GetDesktopPairBounds(const std::vector<OsmiumDisplayInfo>& displays, RECT& bounds)
    {
        if (displays.size() != 2) return false;
        const auto rect = [](const OsmiumDisplayInfo& d)
        {
            return RECT{d.left, d.top, d.left + d.width, d.top + d.height};
        };
        const RECT first = rect(displays[0]), second = rect(displays[1]);
        RECT overlap{};
        if (IntersectRect(&overlap, &first, &second) || !UnionRect(&bounds, &first, &second) ||
            IsRectEmpty(&first) || IsRectEmpty(&second)) return false;
        const LONG width = bounds.right - bounds.left;
        const LONG height = bounds.bottom - bounds.top;
        return width <= video::kMaxStreamWidth && height <= video::kMaxStreamWidth &&
            static_cast<int64_t>(width) * height <=
                static_cast<int64_t>(video::kMaxStreamWidth) * video::kMaxStreamHeight;
    }

    bool HostCapture::InitializeDesktopPair(int displayIndex)
    {
        std::vector<std::wstring> names;
        const auto displays = EnumerateDisplays(&names);
        RECT bounds{};
        if (!GetDesktopPairBounds(displays, bounds)) return false;
        Shutdown();

        std::array<std::unique_ptr<HostCapture>, 2> captures;
        for (size_t i = 0; i < captures.size(); ++i)
        {
            const auto& d = displays[i];
            captures[i] = std::make_unique<HostCapture>();
            m_DesktopPairRects[i] = {d.left, d.top, d.left + d.width, d.top + d.height};
            if (!captures[i]->Initialize(d.index, false, names[i])) return false;
        }
        m_DesktopPair = std::move(captures);
        m_DesktopPairValid = true;
        m_DesktopPairDirty = true;
        m_LastCompleteDesktopPairMs = NowMillis();
        m_DisplayIndex = displayIndex;
        m_OutputIsHdr = false;
        m_DesktopRect = bounds;
        m_Width = bounds.right - bounds.left;
        m_Height = bounds.bottom - bounds.top;
        m_RefreshRateHz = std::max(displays[0].refreshRate, displays[1].refreshRate);
        return true;
    }

    bool HostCapture::CaptureDesktopPair(CapturedFrame& outFrame, int waitMs,
                                         const std::atomic<bool>* privacyScreenActive)
    {
        if (!m_DesktopPairValid) return false;
        if (privacyScreenActive && privacyScreenActive->load(std::memory_order_relaxed))
        {
            m_DesktopPairValid = false;
            return false;
        }
        const uint64_t nowMs = NowMillis();
        if (nowMs - m_LastDisplayModeCheckMs >= 1000)
        {
            m_LastDisplayModeCheckMs = nowMs;
            const auto displays = EnumerateDisplays();
            RECT bounds{};
            m_DesktopPairValid = GetDesktopPairBounds(displays, bounds);
            for (size_t i = 0; m_DesktopPairValid && i < m_DesktopPairRects.size(); ++i)
            {
                const auto& d = displays[i];
                RECT rect{d.left, d.top, d.left + d.width, d.top + d.height};
                m_DesktopPairValid = EqualRect(&rect, &m_DesktopPairRects[i]) != FALSE;
            }
            if (!m_DesktopPairValid) return false;
        }

        const uint64_t deadlineMs = nowMs + waitMs;
        const int perDisplayWaitMs = std::min((waitMs + 1) / 2, 5);
        bool complete = true;
        uint64_t captureTimeUs = 0;
        for (size_t i = 0; i < m_DesktopPair.size(); ++i)
        {
            auto& capture = *m_DesktopPair[i];
            auto& frame = m_DesktopPairFrames[i];
            const bool captured = capture.CaptureNextFrame(frame, perDisplayWaitMs, false, privacyScreenActive,
                                                           perDisplayWaitMs, deadlineMs);
            if (capture.OnSecureDesktop())
            {
                m_DesktopPairValid = false;
                return false;
            }
            complete = complete && captured;
            m_DesktopPairDirty = m_DesktopPairDirty || (captured && frame.updated);
            captureTimeUs = std::max(captureTimeUs, frame.captureTimeUs);
        }
        if (!complete)
        {
            if (nowMs - m_LastCompleteDesktopPairMs >= 3000) m_DesktopPairValid = false;
            return false;
        }
        m_LastCompleteDesktopPairMs = nowMs;

        outFrame.width = m_Width;
        outFrame.height = m_Height;
        outFrame.stride = m_Width * 4;
        outFrame.captureTimeUs = captureTimeUs;
        outFrame.isHdr10Pq = false;
        outFrame.isYuv420 = false;
        outFrame.yuv420Texture.Reset();
        outFrame.updated = m_DesktopPairDirty || outFrame.pixelRevision != m_LastFrameRevision || !m_HasLastFrame;
        if (!outFrame.updated)
            return !(privacyScreenActive && privacyScreenActive->load(std::memory_order_relaxed));

        const size_t bytes = static_cast<size_t>(outFrame.stride) * m_Height;
        if (!m_HasLastFrame || outFrame.pixels.size() != bytes) outFrame.pixels.assign(bytes, 0);
        for (size_t i = 0; i < m_DesktopPairFrames.size(); ++i)
        {
            const auto& rect = m_DesktopPairRects[i];
            const auto& frame = m_DesktopPairFrames[i];
            const int width = rect.right - rect.left, height = rect.bottom - rect.top;
            if (frame.width != width || frame.height != height || frame.isHdr10Pq || frame.isYuv420 ||
                frame.stride < width * 4 || frame.pixels.size() < static_cast<size_t>(frame.stride) * height)
            {
                m_DesktopPairValid = false;
                return false;
            }
            const int x = rect.left - m_DesktopRect.left, y = rect.top - m_DesktopRect.top;
            for (int row = 0; row < height; ++row)
            {
                auto* target = outFrame.pixels.data() + static_cast<size_t>(y + row) * outFrame.stride + x * 4;
                const auto* source = frame.pixels.data() + static_cast<size_t>(row) * frame.stride;
                memcpy(target, source, static_cast<size_t>(width) * 4);
            }
        }
        m_HasLastFrame = true;
        m_DesktopPairDirty = false;
        outFrame.pixelRevision = ++m_LastFrameRevision;
        return !(privacyScreenActive && privacyScreenActive->load(std::memory_order_relaxed));
    }

    void HostCapture::ReleaseDuplicationFrame()
    {
        if (!m_DuplicationFrameHeld) return;
        HostVideoProgress::Scope step(m_Progress, "dxgi-release");
        const HRESULT hr = m_Duplication->ReleaseFrame();
        m_ReleaseFrameResult = hr;
        m_DuplicationFrameHeld = false;
        if (FAILED(hr))
            OSM_LOG_WARN("DXGI ReleaseFrame failed (hr=0x%08X, generation=%llu)", hr, m_DuplicationGeneration);
    }

    uint32_t HostCapture::RecordDuplicationFailure()
    {
        const auto nowMs = NowMillis();
        if (nowMs - m_LastDuplFailureMs > 2000) m_ConsecutiveDuplFailures = 0;
        m_LastDuplFailureMs = nowMs;
        return ++m_ConsecutiveDuplFailures;
    }

    void HostCapture::ReleaseD3DResources()
    {
        m_MonitorCapture.Stop();
        m_SrcCopySrv.Reset();
        m_SrcCopyTex.Reset();
        m_SrcCopyFmt = DXGI_FORMAT_UNKNOWN;
        m_SrcCopyW = 0;
        m_SrcCopyH = 0;
        m_TonemapRtv.Reset();
        m_TonemapRtTex.Reset();
        m_TonemapFmt = DXGI_FORMAT_UNKNOWN;
        m_TonemapW = 0;
        m_TonemapH = 0;
        m_TonemapVs.Reset();
        m_TonemapPs.Reset();
        m_TonemapCb.Reset();
        m_OutputIsHdr = false;
        m_OutputColorSpace = DXGI_COLOR_SPACE_RGB_FULL_G22_NONE_P709;
        m_SdrWhiteScale = 1.0f;
        m_LastWhiteQueryMs = 0;
        m_LastLoggedAcqFmt = DXGI_FORMAT_UNKNOWN;

        ReleaseDuplicationFrame();
        m_ReleaseFrameResult = S_OK;
        m_Duplication.Reset();
        m_CaptureOutput.Reset();
        m_DuplicationOpenedForHdr = false;
        m_HasTonemapSource = false;
        m_DuplicationDisplayMode = {};
        m_HasLastFrame = false;
        m_StagingTex.Reset();
        m_HdrReadbackQueuedUs = 0;
        m_Yuv420 = {};
        m_DxgiPointerSeen = false;
        m_DxgiPointerVisible = false;
        m_DxgiPointerHasShape = false;
        m_DxgiPointerX = 0;
        m_DxgiPointerY = 0;
        m_DxgiPointerW = 0;
        m_DxgiPointerH = 0;
        m_DxgiPointerShapeGen = 0;
        m_DxgiPointerShapeBytes = 0;
        m_DxgiPointerHandle = nullptr;
        m_LastOverlay = {};
        m_DxgiPointerRawBuf.clear();
        m_DxgiPointerBlack.clear();
        m_DxgiPointerWhite.clear();
        m_Context.Reset();
        m_Device.Reset();
    }

    void HostCapture::Shutdown()
    {
        m_InitialGdi.reset();
        m_DesktopPair = {};
        m_DesktopPairFrames = {};
        m_DesktopPairValid = false;
        m_DesktopPairDirty = false;
        ReleaseD3DResources();
        ReleaseCursorScratch();
        ReleaseGdiBitmap();
        m_OnSecureDesktop = false;
        m_LastSecureCheckMs = 0;
        m_LastSecureFrameMs = 0;
        m_SecureFrame.clear();
        m_LastFramePixels.clear();
        m_LastFrameIsHdr10Pq = false;
        m_HasLastFrame = false;
        m_LastDxgiFrameOrGdiProbeMs = 0;
        m_InitialHdrTimeouts = 0;
        m_ConsecutiveDuplFailures = 0;
        m_TimeoutsSinceFrame = 0;
        m_GdiFallbackUntilMs = 0;
        m_LastDuplFailureMs = 0;
        m_LastReadbackFallbackMs = 0;
        m_LastDuplRetryMs = 0;
        m_DuplicationUnsupported = false;
        m_MissingFrameSinceMs = m_NextFrameRetryMs = 0;
        m_FrameRetries = 0;
        m_NextMonitorCaptureMs = 0;
        m_RefreshRateHz = 0;
    }

    bool HostCapture::EnsureCursorScratch(int minSize)
    {
        const int clampedReq = std::clamp(minSize, kMinCursorBoxSize, kMaxCursorBoxSize);
        if (m_CursorBlackDc && m_CursorBlackBits && m_CursorWhiteDc && m_CursorWhiteBits &&
            m_CursorScratchSize >= clampedReq)
        {
            return true;
        }
        int targetSize = kMinCursorBoxSize;
        while (targetSize < clampedReq && targetSize < kMaxCursorBoxSize)
        {
            targetSize *= 2;
        }
        targetSize = std::min(targetSize, kMaxCursorBoxSize);
        ReleaseCursorScratch();

        m_CursorScreenDc = GetDC(nullptr);
        if (!m_CursorScreenDc) return false;

        BITMAPINFO bmi{};
        bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
        bmi.bmiHeader.biWidth = targetSize;
        bmi.bmiHeader.biHeight = -targetSize;
        bmi.bmiHeader.biPlanes = 1;
        bmi.bmiHeader.biBitCount = 32;
        bmi.bmiHeader.biCompression = BI_RGB;

        m_CursorBlackDc = CreateCompatibleDC(m_CursorScreenDc);
        m_CursorWhiteDc = CreateCompatibleDC(m_CursorScreenDc);
        if (!m_CursorBlackDc || !m_CursorWhiteDc)
        {
            ReleaseCursorScratch();
            return false;
        }

        m_CursorBlackBmp = CreateDIBSection(m_CursorScreenDc, &bmi, DIB_RGB_COLORS,
                                            reinterpret_cast<void**>(&m_CursorBlackBits), nullptr, 0);
        m_CursorWhiteBmp = CreateDIBSection(m_CursorScreenDc, &bmi, DIB_RGB_COLORS,
                                            reinterpret_cast<void**>(&m_CursorWhiteBits), nullptr, 0);
        if (!m_CursorBlackBmp || !m_CursorBlackBits || !m_CursorWhiteBmp || !m_CursorWhiteBits)
        {
            ReleaseCursorScratch();
            return false;
        }

        m_CursorBlackOld = SelectObject(m_CursorBlackDc, m_CursorBlackBmp);
        m_CursorWhiteOld = SelectObject(m_CursorWhiteDc, m_CursorWhiteBmp);
        m_CursorScratchSize = targetSize;
        return true;
    }

    void HostCapture::ReleaseCursorScratch()
    {
        if (m_CursorBlackDc && m_CursorBlackOld) SelectObject(m_CursorBlackDc, m_CursorBlackOld);
        if (m_CursorBlackBmp) DeleteObject(m_CursorBlackBmp);
        if (m_CursorBlackDc) DeleteDC(m_CursorBlackDc);
        if (m_CursorWhiteDc && m_CursorWhiteOld) SelectObject(m_CursorWhiteDc, m_CursorWhiteOld);
        if (m_CursorWhiteBmp) DeleteObject(m_CursorWhiteBmp);
        if (m_CursorWhiteDc) DeleteDC(m_CursorWhiteDc);
        if (m_CursorScreenDc) ReleaseDC(nullptr, m_CursorScreenDc);

        m_CursorScreenDc = nullptr;
        m_CursorBlackDc = nullptr;
        m_CursorBlackBmp = nullptr;
        m_CursorBlackOld = nullptr;
        m_CursorBlackBits = nullptr;
        m_CursorWhiteDc = nullptr;
        m_CursorWhiteBmp = nullptr;
        m_CursorWhiteOld = nullptr;
        m_CursorWhiteBits = nullptr;
        m_CursorScratchSize = 0;
        m_CursorPrevBlack.clear();
        m_CursorPrevWhite.clear();
        m_GdiAniHandle = nullptr;
        m_GdiAniStep = 0;
        m_GdiAniLastStepMs = 0;
        m_GdiAniProbedStatic = false;
        m_GdiAniStep0Snapshot.clear();
    }

    bool HostCapture::QueryGdiCursorMetrics(HCURSOR hCursor, int& outHotX, int& outHotY, int& outW, int& outH) const
    {
        if (!hCursor) return false;
        ICONINFO ii{};
        if (!GetIconInfo(hCursor, &ii)) return false;
        outHotX = static_cast<int>(ii.xHotspot);
        outHotY = static_cast<int>(ii.yHotspot);

        int bmpW = 0;
        int bmpH = 0;
        if (ii.hbmColor)
        {
            BITMAP bm{};
            if (GetObjectW(ii.hbmColor, sizeof(bm), &bm) > 0)
            {
                bmpW = bm.bmWidth;
                bmpH = std::abs(bm.bmHeight);
            }
        }
        else if (ii.hbmMask)
        {
            BITMAP bm{};
            if (GetObjectW(ii.hbmMask, sizeof(bm), &bm) > 0)
            {
                bmpW = bm.bmWidth;
                bmpH = std::abs(bm.bmHeight) / 2;
            }
        }
        if (ii.hbmMask) DeleteObject(ii.hbmMask);
        if (ii.hbmColor) DeleteObject(ii.hbmColor);

        const int sysW = GetSystemMetrics(SM_CXCURSOR);
        const int sysH = GetSystemMetrics(SM_CYCURSOR);
        outW = std::clamp(std::max({bmpW, sysW, 32}), 32, kMaxCursorBoxSize);
        outH = std::clamp(std::max({bmpH, sysH, 32}), 32, kMaxCursorBoxSize);
        return true;
    }

    UINT HostCapture::ResolveGdiAniStep(HCURSOR hCursor, int curW, int curH, uint64_t nowMs)
    {
        if (!hCursor) return 0;
        if (hCursor != m_GdiAniHandle)
        {
            m_GdiAniHandle = hCursor;
            m_GdiAniStep = 0;
            m_GdiAniLastStepMs = nowMs;
            m_GdiAniProbedStatic = false;
            m_GdiAniStep0Snapshot.clear();
            return 0;
        }
        if (m_GdiAniProbedStatic || (nowMs - m_GdiAniLastStepMs) < 66ULL)
        {
            return m_GdiAniStep;
        }

        m_GdiAniLastStepMs = nowMs;
        if (!EnsureCursorScratch(std::max(curW, curH)))
        {
            return 0;
        }

        const int stride = m_CursorScratchSize;
        if (m_GdiAniStep == 0 && m_GdiAniStep0Snapshot.empty())
        {
            for (int y = 0; y < curH; ++y)
            {
                std::memset(m_CursorBlackBits + static_cast<size_t>(y) * stride, 0x00, static_cast<size_t>(curW) * 4);
            }
            DrawIconEx(m_CursorBlackDc, 0, 0, hCursor, 0, 0, 0, nullptr, DI_NORMAL);
            GdiFlush();
            m_GdiAniStep0Snapshot.resize(static_cast<size_t>(curW) * static_cast<size_t>(curH));
            for (int y = 0; y < curH; ++y)
            {
                std::memcpy(m_GdiAniStep0Snapshot.data() + static_cast<size_t>(y) * curW,
                            m_CursorBlackBits + static_cast<size_t>(y) * stride,
                            static_cast<size_t>(curW) * 4);
            }
        }

        const UINT nextStep = m_GdiAniStep + 1U;
        for (int y = 0; y < curH; ++y)
        {
            std::memset(m_CursorBlackBits + static_cast<size_t>(y) * stride, 0x00, static_cast<size_t>(curW) * 4);
        }
        if (!DrawIconEx(m_CursorBlackDc, 0, 0, hCursor, 0, 0, nextStep, nullptr, DI_NORMAL))
        {
            // Reached end of .ani frame sequence; loop back to frame 0.
            m_GdiAniStep = 0;
            return 0;
        }
        GdiFlush();

        if (nextStep == 1U)
        {
            bool identical = (m_GdiAniStep0Snapshot.size() == static_cast<size_t>(curW) * static_cast<size_t>(curH));
            for (int y = 0; identical && y < curH; ++y)
            {
                if (std::memcmp(m_GdiAniStep0Snapshot.data() + static_cast<size_t>(y) * curW,
                                m_CursorBlackBits + static_cast<size_t>(y) * stride,
                                static_cast<size_t>(curW) * 4) != 0)
                {
                    identical = false;
                }
            }
            if (identical)
            {
                // Static .cur ignores istepIfAniCur; stop probing to avoid unnecessary GDI draws.
                m_GdiAniProbedStatic = true;
                m_GdiAniStep = 0;
                m_GdiAniStep0Snapshot.clear();
                return 0;
            }
        }

        m_GdiAniStep = nextStep;
        return m_GdiAniStep;
    }

    CapturedCursorShape HostCapture::GetCursorShape(HCURSOR cursor) const
    {
        if (!cursor || cursor != m_DxgiPointerHandle || !m_DxgiPointerVisible || m_DxgiPointerShapeBytes == 0)
            return {};
        return {m_DxgiPointerShapeInfo, {m_DxgiPointerRawBuf.data(), m_DxgiPointerShapeBytes}, m_DxgiPointerShapeGen};
    }

    void HostCapture::UpdateDxgiPointer(const DXGI_OUTDUPL_FRAME_INFO& frameInfo)
    {
        if (!m_Duplication || frameInfo.LastMouseUpdateTime.QuadPart == 0)
        {
            return;
        }

        m_DxgiPointerSeen = true;
        m_DxgiPointerVisible = (frameInfo.PointerPosition.Visible != FALSE);
        m_DxgiPointerX = frameInfo.PointerPosition.Position.x;
        m_DxgiPointerY = frameInfo.PointerPosition.Position.y;

        if (frameInfo.PointerShapeBufferSize == 0)
        {
            return;
        }

        m_DxgiPointerShapeBytes = 0;
        m_DxgiPointerRawBuf.resize(frameInfo.PointerShapeBufferSize);
        UINT requiredSize = 0;
        DXGI_OUTDUPL_POINTER_SHAPE_INFO shapeInfo{};
        HRESULT hr = m_Duplication->GetFramePointerShape(
            frameInfo.PointerShapeBufferSize,
            m_DxgiPointerRawBuf.data(),
            &requiredSize,
            &shapeInfo);
        if (hr == DXGI_ERROR_MORE_DATA && requiredSize > 0)
        {
            m_DxgiPointerRawBuf.resize(requiredSize);
            hr = m_Duplication->GetFramePointerShape(
                requiredSize,
                m_DxgiPointerRawBuf.data(),
                &requiredSize,
                &shapeInfo);
        }
        if (FAILED(hr) || requiredSize == 0 || requiredSize > m_DxgiPointerRawBuf.size() ||
            shapeInfo.Width == 0 || shapeInfo.Height == 0)
        {
            return;
        }

        const bool isMono = (shapeInfo.Type == DXGI_OUTDUPL_POINTER_SHAPE_TYPE_MONOCHROME);
        const int curW = static_cast<int>(shapeInfo.Width);
        const int curH = isMono ? static_cast<int>(shapeInfo.Height / 2U) : static_cast<int>(shapeInfo.Height);
        if (curW <= 0 || curH <= 0 || curW > kMaxCursorBoxSize || curH > kMaxCursorBoxSize)
        {
            return;
        }

        const size_t pixelCount = static_cast<size_t>(curW) * static_cast<size_t>(curH);
        const size_t pitch = shapeInfo.Pitch;
        const size_t minPitch = isMono ? (static_cast<size_t>(curW) + 7U) / 8U : static_cast<size_t>(curW) * 4U;
        const size_t rows = static_cast<size_t>(curH) * (isMono ? 2U : 1U);
        if (pitch < minPitch || pitch > requiredSize / rows || (isMono && (shapeInfo.Height & 1U))) return;
        m_DxgiPointerBlack.assign(pixelCount, 0xFF000000U);
        m_DxgiPointerWhite.assign(pixelCount, 0xFFFFFFFFU);

        const uint8_t* raw = m_DxgiPointerRawBuf.data();
        if (isMono)
        {
            for (int y = 0; y < curH; ++y)
            {
                const uint8_t* andRow = raw + static_cast<size_t>(y) * pitch;
                const uint8_t* xorRow = raw + static_cast<size_t>(y + curH) * pitch;
                for (int x = 0; x < curW; ++x)
                {
                    const uint8_t mask = static_cast<uint8_t>(0x80U >> (x & 7));
                    const bool andBit = (andRow[x >> 3] & mask) != 0;
                    const bool xorBit = (xorRow[x >> 3] & mask) != 0;
                    const uint32_t bVal = xorBit ? 0xFFFFFFFFU : 0xFF000000U;
                    const uint32_t wVal = (andBit != xorBit) ? 0xFFFFFFFFU : 0xFF000000U;
                    const size_t idx = static_cast<size_t>(y) * curW + x;
                    m_DxgiPointerBlack[idx] = bVal;
                    m_DxgiPointerWhite[idx] = wVal;
                }
            }
        }
        else if (shapeInfo.Type == DXGI_OUTDUPL_POINTER_SHAPE_TYPE_COLOR)
        {
            for (int y = 0; y < curH; ++y)
            {
                const uint8_t* row = raw + static_cast<size_t>(y) * pitch;
                for (int x = 0; x < curW; ++x)
                {
                    const uint8_t sb = row[x * 4 + 0];
                    const uint8_t sg = row[x * 4 + 1];
                    const uint8_t sr = row[x * 4 + 2];
                    const uint8_t sa = row[x * 4 + 3];
                    const uint32_t invA = 255U - sa;
                    const uint32_t bb = (static_cast<uint32_t>(sb) * sa + 127U) / 255U;
                    const uint32_t bg = (static_cast<uint32_t>(sg) * sa + 127U) / 255U;
                    const uint32_t br = (static_cast<uint32_t>(sr) * sa + 127U) / 255U;
                    const uint32_t wb = std::min<uint32_t>(255U, bb + invA);
                    const uint32_t wg = std::min<uint32_t>(255U, bg + invA);
                    const uint32_t wr = std::min<uint32_t>(255U, br + invA);
                    const size_t idx = static_cast<size_t>(y) * curW + x;
                    m_DxgiPointerBlack[idx] = bb | (bg << 8) | (br << 16) | 0xFF000000U;
                    m_DxgiPointerWhite[idx] = wb | (wg << 8) | (wr << 16) | 0xFF000000U;
                }
            }
        }
        else if (shapeInfo.Type == DXGI_OUTDUPL_POINTER_SHAPE_TYPE_MASKED_COLOR)
        {
            for (int y = 0; y < curH; ++y)
            {
                const uint8_t* row = raw + static_cast<size_t>(y) * pitch;
                for (int x = 0; x < curW; ++x)
                {
                    const uint8_t sb = row[x * 4 + 0];
                    const uint8_t sg = row[x * 4 + 1];
                    const uint8_t sr = row[x * 4 + 2];
                    const uint8_t mask = row[x * 4 + 3];
                    const size_t idx = static_cast<size_t>(y) * curW + x;
                    if (mask == 0)
                    {
                        const uint32_t opaque = uint32_t(sb) | (uint32_t(sg) << 8) | (uint32_t(sr) << 16) | 0xFF000000U;
                        m_DxgiPointerBlack[idx] = opaque;
                        m_DxgiPointerWhite[idx] = opaque;
                    }
                    else
                    {
                        m_DxgiPointerBlack[idx] = uint32_t(sb) | (uint32_t(sg) << 8) | (uint32_t(sr) << 16) |
                            0xFF000000U;
                        m_DxgiPointerWhite[idx] = uint32_t(255U - sb) | (uint32_t(255U - sg) << 8) |
                            (uint32_t(255U - sr) << 16) | 0xFF000000U;
                    }
                }
            }
        }
        else
        {
            return;
        }

        m_DxgiPointerW = curW;
        m_DxgiPointerH = curH;
        m_DxgiPointerHasShape = true;
        ++m_DxgiPointerShapeGen;
        CURSORINFO cursor{sizeof(CURSORINFO)};
        if (GetCursorInfo(&cursor) && (cursor.flags & CURSOR_SHOWING) && !(cursor.flags & CURSOR_SUPPRESSED))
        {
            m_DxgiPointerShapeInfo = shapeInfo;
            m_DxgiPointerShapeBytes = requiredSize;
            m_DxgiPointerHandle = cursor.hCursor;
        }
    }

    bool HostCapture::RefreshMonitorBoundsForGdi()
    {
        SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        const auto& deviceName = m_TargetDeviceName.empty() ? m_DeviceName : m_TargetDeviceName;
        if (!deviceName.empty())
        {
            DEVMODEW dm{};
            if (ReadDesktopMode(deviceName.c_str(), dm))
            {
                m_DesktopRect = DesktopBounds(dm);
                m_Width = static_cast<int>(dm.dmPelsWidth);
                m_Height = static_cast<int>(dm.dmPelsHeight);
                m_RefreshRateHz = (dm.dmDisplayFrequency >= 24 && dm.dmDisplayFrequency <= 500)
                                      ? static_cast<int>(dm.dmDisplayFrequency)
                                      : 0;
                return true;
            }
            if (!m_TargetDeviceName.empty()) return false;
            m_DeviceName.clear();
            m_DisplayIndex = -1; // A different monitor may now occupy the old slot.
        }
        std::vector<std::wstring> names;
        const auto displays = EnumerateDisplays(&names);
        const OsmiumDisplayInfo* selected = nullptr;
        for (const auto& d : displays)
        {
            if (d.width <= 0 || d.height <= 0) continue;
            if (!selected || d.isPrimary) selected = &d;
            if (d.index == m_DisplayIndex)
            {
                selected = &d;
                break;
            }
        }
        if (selected)
        {
            const auto& d = *selected;
            m_DisplayIndex = d.index;
            m_DeviceName = names[d.index];
            m_DesktopRect = {d.left, d.top, d.left + d.width, d.top + d.height};
            m_Width = d.width;
            m_Height = d.height;
            m_RefreshRateHz = (d.refreshRate >= 24 && d.refreshRate <= 500) ? d.refreshRate : 0;
            return true;
        }
        int w = GetSystemMetrics(SM_CXSCREEN);
        int h = GetSystemMetrics(SM_CYSCREEN);
        if (w > 0 && h > 0)
        {
            m_DisplayIndex = -1;
            m_DesktopRect = {0, 0, w, h};
            m_Width = w;
            m_Height = h;
            return true;
        }
        return false;
    }

    void HostCapture::RefreshOutputHdrState()
    {
        if (IsDesktopPair()) return;
        uint64_t nowMs = NowMillis();
        if (m_LastWhiteQueryMs != 0 && (nowMs - m_LastWhiteQueryMs) < 2000)
        {
            return;
        }
        m_LastWhiteQueryMs = nowMs;
        DXGI_OUTPUT_DESC1 desc{};
        if (m_CaptureOutput && SUCCEEDED(m_CaptureOutput->GetDesc1(&desc)))
            m_OutputColorSpace = desc.ColorSpace;
        QueryOutputHdrStateAndWhite(m_DeviceName.c_str(), m_OutputColorSpace, m_OutputIsHdr, m_SdrWhiteScale);
    }

    bool HostCapture::RefreshOutputRefreshRate()
    {
        if (IsDesktopPair()) return false;
        const wchar_t* devName = !m_DeviceName.empty()
                                     ? m_DeviceName.c_str()
                                     : (!m_TargetDeviceName.empty() ? m_TargetDeviceName.c_str() : nullptr);
        const int hz = QueryDisplayRefreshRateHz(devName);
        if (hz >= 24 && hz != m_RefreshRateHz)
        {
            m_RefreshRateHz = hz;
            return true;
        }
        return false;
    }

    void HostCapture::QueryOutputHdrStateAndWhite(
        const wchar_t* gdiDeviceName,
        DXGI_COLOR_SPACE_TYPE dxgiColorSpace,
        bool& outIsHdr,
        float& outSdrScale) const
    {
        bool dxgiHdr = (dxgiColorSpace == DXGI_COLOR_SPACE_RGB_FULL_G2084_NONE_P2020 ||
            dxgiColorSpace == DXGI_COLOR_SPACE_RGB_FULL_G10_NONE_P709);
        outIsHdr = dxgiHdr;
        outSdrScale = dxgiHdr ? 2.5f : 1.0f;

        if (!gdiDeviceName || !*gdiDeviceName) return;

        UINT32 numPaths = 0, numModes = 0;
        if (GetDisplayConfigBufferSizes(QDC_ONLY_ACTIVE_PATHS, &numPaths, &numModes) != ERROR_SUCCESS || numPaths == 0)
        {
            return;
        }

        std::vector<DISPLAYCONFIG_PATH_INFO> paths(numPaths);
        std::vector<DISPLAYCONFIG_MODE_INFO> modes(numModes);
        if (QueryDisplayConfig(QDC_ONLY_ACTIVE_PATHS, &numPaths, paths.data(), &numModes, modes.data(), nullptr) !=
            ERROR_SUCCESS)
        {
            return;
        }

        for (UINT32 i = 0; i < numPaths; ++i)
        {
            DISPLAYCONFIG_SOURCE_DEVICE_NAME srcName{};
            srcName.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME;
            srcName.header.size = sizeof(srcName);
            srcName.header.adapterId = paths[i].sourceInfo.adapterId;
            srcName.header.id = paths[i].sourceInfo.id;
            if (DisplayConfigGetDeviceInfo(&srcName.header) != ERROR_SUCCESS) continue;

            if (_wcsicmp(srcName.viewGdiDeviceName, gdiDeviceName) == 0)
            {
                const auto hdr = displaysettings::ReadHdr(paths[i].targetInfo);
                if (hdr.known)
                {
                    outIsHdr = hdr.active;
                }

                DISPLAYCONFIG_SDR_WHITE_LEVEL whiteLevel{};
                whiteLevel.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_SDR_WHITE_LEVEL;
                whiteLevel.header.size = sizeof(whiteLevel);
                whiteLevel.header.adapterId = paths[i].targetInfo.adapterId;
                whiteLevel.header.id = paths[i].targetInfo.id;
                if (DisplayConfigGetDeviceInfo(&whiteLevel.header) == ERROR_SUCCESS && whiteLevel.SDRWhiteLevel >= 1000)
                {
                    outSdrScale = std::clamp(static_cast<float>(whiteLevel.SDRWhiteLevel) / 1000.0f, 1.0f, 12.5f);
                }
                else if (outIsHdr)
                {
                    outSdrScale = 2.5f;
                }
                else
                {
                    outSdrScale = 1.0f;
                }
                break;
            }
        }
    }

    bool HostCapture::EnsureHdrTonemapPipeline(UINT width, UINT height, DXGI_FORMAT srcFmt, DXGI_FORMAT dstFmt)
    {
        if (!m_Device || !m_Context || width == 0 || height == 0) return false;

        if (!m_TonemapVs || !m_TonemapPs || !m_TonemapCb)
        {
            const auto& vsBytes = GetFullscreenQuadVsBytecode();
            const auto& psBytes = GetHdrTonemapPsBytecode();
            if (vsBytes.empty() || psBytes.empty())
            {
                OSM_LOG_ERROR("HDR tonemap shader compile failed");
                return false;
            }
            if (FAILED(m_Device->CreateVertexShader(vsBytes.data(), vsBytes.size(), nullptr, &m_TonemapVs)) ||
                FAILED(m_Device->CreatePixelShader(psBytes.data(), psBytes.size(), nullptr, &m_TonemapPs)))
            {
                return false;
            }

            D3D11_BUFFER_DESC cbd{};
            cbd.ByteWidth = sizeof(CbTonemapData);
            cbd.Usage = D3D11_USAGE_DYNAMIC;
            cbd.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
            cbd.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;
            if (FAILED(m_Device->CreateBuffer(&cbd, nullptr, &m_TonemapCb)))
            {
                return false;
            }
        }

        if (!m_SrcCopyTex || !m_SrcCopySrv || m_SrcCopyFmt != srcFmt || m_SrcCopyW != width || m_SrcCopyH != height)
        {
            m_SrcCopySrv.Reset();
            m_SrcCopyTex.Reset();
            D3D11_TEXTURE2D_DESC sd{};
            sd.Width = width;
            sd.Height = height;
            sd.MipLevels = 1;
            sd.ArraySize = 1;
            sd.Format = srcFmt;
            sd.SampleDesc.Count = 1;
            sd.Usage = D3D11_USAGE_DEFAULT;
            sd.BindFlags = D3D11_BIND_SHADER_RESOURCE;
            if (FAILED(m_Device->CreateTexture2D(&sd, nullptr, &m_SrcCopyTex)) ||
                FAILED(m_Device->CreateShaderResourceView(m_SrcCopyTex.Get(), nullptr, &m_SrcCopySrv)))
            {
                return false;
            }
            m_SrcCopyFmt = srcFmt;
            m_SrcCopyW = width;
            m_SrcCopyH = height;
        }

        const bool swapAxes = RotationSwapsAxes(m_DuplicationRotation);
        const UINT outWidth = swapAxes ? height : width;
        const UINT outHeight = swapAxes ? width : height;
        if (!m_TonemapRtTex || !m_TonemapRtv || m_TonemapFmt != dstFmt ||
            m_TonemapW != outWidth || m_TonemapH != outHeight)
        {
            m_TonemapRtv.Reset();
            m_TonemapRtTex.Reset();
            D3D11_TEXTURE2D_DESC rtd{};
            rtd.Width = outWidth;
            rtd.Height = outHeight;
            rtd.MipLevels = 1;
            rtd.ArraySize = 1;
            rtd.Format = dstFmt;
            rtd.SampleDesc.Count = 1;
            rtd.Usage = D3D11_USAGE_DEFAULT;
            rtd.BindFlags = D3D11_BIND_RENDER_TARGET;
            if (FAILED(m_Device->CreateTexture2D(&rtd, nullptr, &m_TonemapRtTex)) ||
                FAILED(m_Device->CreateRenderTargetView(m_TonemapRtTex.Get(), nullptr, &m_TonemapRtv)))
            {
                return false;
            }
            m_TonemapFmt = dstFmt;
            m_TonemapW = outWidth;
            m_TonemapH = outHeight;
        }

        return true;
    }

    bool HostCapture::StageRgbTexture(ID3D11Texture2D* source)
    {
        D3D11_TEXTURE2D_DESC src{}, staging{};
        source->GetDesc(&src);
        if (m_StagingTex) m_StagingTex->GetDesc(&staging);
        if (src.Format != staging.Format || src.Width != staging.Width || src.Height != staging.Height)
        {
            if (FAILED(CreateReadbackTexture(m_Device.Get(), src.Width, src.Height, src.Format,
                                             m_StagingTex.ReleaseAndGetAddressOf()))) return false;
        }
        m_Context->CopyResource(m_StagingTex.Get(), source);
        return true;
    }

    bool HostCapture::IsHdrCaptureFormat(DXGI_FORMAT format) const
    {
        return format == DXGI_FORMAT_R16G16B16A16_FLOAT ||
            (format == DXGI_FORMAT_R10G10B10A2_UNORM && m_OutputIsHdr &&
             m_OutputColorSpace == DXGI_COLOR_SPACE_RGB_FULL_G2084_NONE_P2020);
    }

    bool HostCapture::ConvertAcquiredTexture(ID3D11Texture2D* srcTex, const D3D11_TEXTURE2D_DESC& srcDesc,
                                             bool outputPqHdr, bool copyToStaging, ID3D11RenderTargetView* target)
    {
        DXGI_FORMAT dstFmt = outputPqHdr ? DXGI_FORMAT_R10G10B10A2_UNORM : DXGI_FORMAT_B8G8R8A8_UNORM;
        if (!EnsureHdrTonemapPipeline(srcDesc.Width, srcDesc.Height, srcDesc.Format, dstFmt))
        {
            return false;
        }

        if (srcTex != m_SrcCopyTex.Get()) m_Context->CopyResource(m_SrcCopyTex.Get(), srcTex);
        const uint32_t mode = srcDesc.Format == DXGI_FORMAT_R16G16B16A16_FLOAT ? 0U :
            (IsHdrCaptureFormat(srcDesc.Format) ? 1U : 2U);

        D3D11_MAPPED_SUBRESOURCE cbMap{};
        if (FAILED(m_Context->Map(m_TonemapCb.Get(), 0, D3D11_MAP_WRITE_DISCARD, 0, &cbMap)))
        {
            return false;
        }
        auto* cb = static_cast<CbTonemapData*>(cbMap.pData);
        cb->sdrScale = m_SdrWhiteScale;
        cb->srcMode = mode;
        cb->outPq = outputPqHdr ? 1U : 0U;
        cb->rotation = static_cast<uint32_t>(m_DuplicationRotation);
        m_Context->Unmap(m_TonemapCb.Get(), 0);

        m_Context->OMSetBlendState(nullptr, nullptr, 0xFFFFFFFF);
        m_Context->OMSetDepthStencilState(nullptr, 0);
        m_Context->RSSetState(nullptr);

        ID3D11RenderTargetView* rtv = target ? target : m_TonemapRtv.Get();
        m_Context->OMSetRenderTargets(1, &rtv, nullptr);

        D3D11_VIEWPORT vp{};
        vp.Width = static_cast<float>(m_TonemapW);
        vp.Height = static_cast<float>(m_TonemapH);
        vp.MinDepth = 0.0f;
        vp.MaxDepth = 1.0f;
        m_Context->RSSetViewports(1, &vp);

        m_Context->IASetInputLayout(nullptr);
        m_Context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLESTRIP);
        m_Context->VSSetShader(m_TonemapVs.Get(), nullptr, 0);
        m_Context->PSSetShader(m_TonemapPs.Get(), nullptr, 0);
        ID3D11Buffer* cbPtr = m_TonemapCb.Get();
        m_Context->PSSetConstantBuffers(0, 1, &cbPtr);
        ID3D11ShaderResourceView* srv = m_SrcCopySrv.Get();
        m_Context->PSSetShaderResources(0, 1, &srv);
        m_Context->Draw(4, 0);

        ID3D11ShaderResourceView* nullSrv = nullptr;
        ID3D11RenderTargetView* nullRtv = nullptr;
        m_Context->PSSetShaderResources(0, 1, &nullSrv);
        m_Context->OMSetRenderTargets(1, &nullRtv, nullptr);

        return !copyToStaging || StageRgbTexture(m_TonemapRtTex.Get());
    }

    bool HostCapture::RestoreDuplication()
    {
        HostVideoProgress::Scope step(m_Progress, "dxgi-reopen");
        DXGI_OUTPUT_DESC output{};
        DEVMODEW mode{};
        if (!m_CaptureOutput || !m_Device || FAILED(m_Device->GetDeviceRemovedReason()) ||
            FAILED(m_CaptureOutput->GetDesc(&output)) || !output.AttachedToDesktop ||
            _wcsicmp(output.DeviceName, m_DeviceName.c_str()) || output.Rotation != m_OutputRotation ||
            !ReadDesktopMode(m_DeviceName.c_str(), mode) || DesktopModeChanged(m_DuplicationDisplayMode, mode) ||
            mode.dmDisplayFrequency != m_DuplicationDisplayMode.dmDisplayFrequency ||
            m_OutputIsHdr != m_DuplicationOpenedForHdr || m_OnSecureDesktop ||
            HostSystemAgent::IsInputDesktopSecure() || HostSystemAgent::IsSessionLocked()) return false;

        m_Duplication.Reset();
        m_ReleaseFrameResult = S_OK;
        if (!OpenDuplication(m_CaptureOutput.Get(), false)) return false;
        m_HasLastFrame = m_HasTonemapSource = false;
        m_DxgiPointerSeen = m_DxgiPointerVisible = m_DxgiPointerHasShape = false;
        m_DxgiPointerShapeBytes = 0;
        m_DxgiPointerHandle = nullptr;
        m_Yuv420.readbackPending = m_Yuv420.readbackHasUnflushed = false;
        m_HdrReadbackQueuedUs = 0;
        m_InitialHdrTimeouts = m_TimeoutsSinceFrame = 0;
        return true;
    }

    bool HostCapture::InitDuplication(bool legacy)
    {
        HostVideoProgress::Scope step(m_Progress, "dxgi-init");
        m_DuplicationUnsupported = false;
        SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        ReleaseD3DResources();
        if (GetAdvancedTuning().hostCaptureMode.load(std::memory_order_relaxed) == 1) return false;

        ComPtr<IDXGIFactory1> factory;
        if (FAILED(CreateDXGIFactory1(IID_PPV_ARGS(&factory)))) return false;

        int curIndex = 0;
        ComPtr<IDXGIAdapter1> targetAdapter;
        ComPtr<IDXGIOutput> targetOutput;
        DXGI_OUTPUT_DESC targetDesc{};

        // Reopening after a topology change must follow the output, not its old ordinal.
        const auto& preferred = m_TargetDeviceName.empty() ? m_DeviceName : m_TargetDeviceName;
        bool matched = false;
        int selectedIndex = -1;
        for (UINT a = 0; !matched; ++a)
        {
            ComPtr<IDXGIAdapter1> adapter;
            if (factory->EnumAdapters1(a, &adapter) == DXGI_ERROR_NOT_FOUND) break;

            for (UINT o = 0;; ++o)
            {
                ComPtr<IDXGIOutput> output;
                if (adapter->EnumOutputs(o, &output) == DXGI_ERROR_NOT_FOUND) break;

                DXGI_OUTPUT_DESC desc{};
                if (FAILED(output->GetDesc(&desc)) || !desc.AttachedToDesktop) continue;

                const int index = curIndex++;
                if (IsRectEmpty(&desc.DesktopCoordinates)) continue;
                matched = preferred.empty() ? index == m_DisplayIndex : _wcsicmp(desc.DeviceName, preferred.c_str()) == 0;
                const bool primary = desc.DesktopCoordinates.left == 0 && desc.DesktopCoordinates.top == 0;
                if (matched || (m_TargetDeviceName.empty() && (!targetOutput || primary)))
                {
                    selectedIndex = index;
                    targetAdapter = adapter;
                    targetOutput = output;
                    targetDesc = desc;
                    if (matched) break;
                }
            }
        }

        if (!targetOutput) return false;
        m_DisplayIndex = selectedIndex;
        m_DeviceName = targetDesc.DeviceName;

        D3D_FEATURE_LEVEL fl;
        UINT flags = D3D11_CREATE_DEVICE_BGRA_SUPPORT;
        HRESULT hr = D3D11CreateDevice(
            targetAdapter.Get(),
            D3D_DRIVER_TYPE_UNKNOWN,
            nullptr,
            flags,
            nullptr,
            0,
            D3D11_SDK_VERSION,
            &m_Device,
            &fl,
            &m_Context);
        if (FAILED(hr)) return false;

        m_OutputColorSpace = DXGI_COLOR_SPACE_RGB_FULL_G22_NONE_P709;
        targetOutput.As(&m_CaptureOutput);
        RefreshOutputHdrState();

        if (!OpenDuplication(targetOutput.Get(), legacy))
        {
            ReleaseD3DResources();
            return false;
        }

        m_OutputRotation = targetDesc.Rotation;
        const bool hasDesktopMode = ReadDesktopMode(m_DeviceName.c_str(), m_DuplicationDisplayMode);
        m_LastDisplayModeCheckMs = NowMillis();
        if (hasDesktopMode)
        {
            m_DesktopRect = DesktopBounds(m_DuplicationDisplayMode);
        }
        else
        {
            m_DuplicationDisplayMode = {};
            MONITORINFO monitor{};
            monitor.cbSize = sizeof(monitor);
            m_DesktopRect = targetDesc.Monitor && GetMonitorInfoW(targetDesc.Monitor, &monitor)
                ? monitor.rcMonitor : targetDesc.DesktopCoordinates;
        }
        m_Width = std::max<int>(1, m_DesktopRect.right - m_DesktopRect.left);
        m_Height = std::max<int>(1, m_DesktopRect.bottom - m_DesktopRect.top);

        m_RefreshRateHz = QueryDisplayRefreshRateHz(m_DeviceName.c_str());
        m_LastFrameIsHdr10Pq = false;
        m_HasLastFrame = false;
        m_LastDxgiFrameOrGdiProbeMs = 0;
        m_InitialHdrTimeouts = 0;
        m_TimeoutsSinceFrame = 0;
        ++m_DuplicationGeneration;
        OSM_LOG_INFO("HostCapture DXGI duplication opened (%dx%d@%dHz, cs=%d, hdr=%d, sdrWhite=%.2fx, generation=%llu)",
                     m_Width, m_Height, m_RefreshRateHz, static_cast<int>(m_OutputColorSpace),
                     m_OutputIsHdr ? 1 : 0, m_SdrWhiteScale, m_DuplicationGeneration);
        return true;
    }

    bool HostCapture::OpenDuplication(IDXGIOutput* output, bool legacy)
    {
        HRESULT hr = E_NOINTERFACE;
        const DXGI_FORMAT kHdrCaptureFormats[] = {
            DXGI_FORMAT_R16G16B16A16_FLOAT,
            DXGI_FORMAT_R10G10B10A2_UNORM,
            DXGI_FORMAT_B8G8R8A8_UNORM
        };
        const DXGI_FORMAT kSdrCaptureFormats[] = {
            DXGI_FORMAT_B8G8R8A8_UNORM
        };
        ComPtr<IDXGIOutput5> output5;
        if (!legacy && SUCCEEDED(output->QueryInterface(IID_PPV_ARGS(&output5))))
        {
            if (m_OutputIsHdr)
            {
                hr = output5->DuplicateOutput1(m_Device.Get(), 0, ARRAYSIZE(kHdrCaptureFormats), kHdrCaptureFormats,
                                               &m_Duplication);
            }
            else
            {
                hr = output5->DuplicateOutput1(m_Device.Get(), 0, ARRAYSIZE(kSdrCaptureFormats), kSdrCaptureFormats,
                                               &m_Duplication);
            }
        }
        if (FAILED(hr))
        {
            const HRESULT firstResult = hr;
            ComPtr<IDXGIOutput1> output1;
            if (FAILED(output->QueryInterface(IID_PPV_ARGS(&output1)))) return false;
            hr = output1->DuplicateOutput(m_Device.Get(), &m_Duplication);
            if (!legacy && FAILED(hr))
            {
                m_DuplicationUnsupported = hr == DXGI_ERROR_UNSUPPORTED &&
                    (firstResult == DXGI_ERROR_UNSUPPORTED || firstResult == E_NOINTERFACE);
                OSM_LOG_WARN("Desktop duplication failed (DuplicateOutput1=0x%08X, DuplicateOutput=0x%08X)",
                             firstResult, hr);
            }
            else if (!legacy)
                OSM_LOG_WARN("DuplicateOutput1 failed (hr=0x%08X), using DuplicateOutput", firstResult);
        }
        if (FAILED(hr)) return false;

        m_DuplicationOpenedForHdr = m_OutputIsHdr;
        DXGI_OUTDUPL_DESC duplicationDesc{};
        m_Duplication->GetDesc(&duplicationDesc);
        m_ReportedDuplicationRotation = duplicationDesc.Rotation;
        return true;
    }

    bool HostCapture::PrepareYuv420Conversion(int sourceWidth, int sourceHeight)
    {
        auto& yuv420 = m_Yuv420;
        if (yuv420.sourceWidth == sourceWidth && yuv420.sourceHeight == sourceHeight &&
            yuv420.outputWidth == m_Yuv420Width && yuv420.outputHeight == m_Yuv420Height &&
            yuv420.outputFormat == m_Yuv420Format)
        {
            return yuv420.ready;
        }

        if (m_LastFrameInGpu) m_HasLastFrame = false;
        yuv420 = {};
        yuv420.sourceWidth = sourceWidth;
        yuv420.sourceHeight = sourceHeight;
        yuv420.outputWidth = m_Yuv420Width;
        yuv420.outputHeight = m_Yuv420Height;
        yuv420.outputFormat = m_Yuv420Format;
        const bool p010 = yuv420.IsP010();

        ComPtr<ID3D11VideoDevice> videoDevice;
        ComPtr<ID3D11VideoProcessorEnumerator> formats;
        ComPtr<ID3D11VideoProcessorEnumerator1> conversions;
        D3D11_VIDEO_PROCESSOR_CONTENT_DESC content{};
        content.InputFrameFormat = D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE;
        content.InputFrameRate = {60, 1};
        content.OutputFrameRate = content.InputFrameRate;
        content.InputWidth = sourceWidth;
        content.InputHeight = sourceHeight;
        content.OutputWidth = yuv420.outputWidth;
        content.OutputHeight = yuv420.outputHeight;
        content.Usage = D3D11_VIDEO_USAGE_OPTIMAL_SPEED;
        constexpr auto inputColor = DXGI_COLOR_SPACE_RGB_FULL_G22_NONE_P709;
        constexpr auto outputColor = DXGI_COLOR_SPACE_YCBCR_STUDIO_G22_LEFT_P709;
        BOOL supportsConversion = FALSE;
        if (!p010 && (FAILED(m_Device.As(&videoDevice)) || FAILED(m_Context.As(&yuv420.context)) ||
            FAILED(videoDevice->CreateVideoProcessorEnumerator(&content, &formats)) ||
            FAILED(formats.As(&conversions)) ||
            FAILED(conversions->CheckVideoProcessorFormatConversion(
                DXGI_FORMAT_B8G8R8A8_UNORM, inputColor, DXGI_FORMAT_NV12, outputColor, &supportsConversion)) ||
            !supportsConversion))
        {
            return false;
        }

        D3D11_TEXTURE2D_DESC desc{};
        desc.Width = sourceWidth;
        desc.Height = sourceHeight;
        desc.MipLevels = 1;
        desc.ArraySize = 1;
        desc.Format = p010 ? DXGI_FORMAT_R10G10B10A2_UNORM : DXGI_FORMAT_B8G8R8A8_UNORM;
        desc.SampleDesc.Count = 1;
        desc.Usage = D3D11_USAGE_DEFAULT;
        desc.BindFlags = D3D11_BIND_RENDER_TARGET;

        D3D11_VIDEO_PROCESSOR_INPUT_VIEW_DESC inView{};
        inView.ViewDimension = D3D11_VPIV_DIMENSION_TEXTURE2D;
        D3D11_VIDEO_PROCESSOR_OUTPUT_VIEW_DESC outView{};
        outView.ViewDimension = D3D11_VPOV_DIMENSION_TEXTURE2D;

        bool inputSupportsRtv = false;
        if (p010)
        {
            desc.BindFlags |= D3D11_BIND_SHADER_RESOURCE;
            if (FAILED(m_Device->CreateTexture2D(&desc, nullptr, &yuv420.input))) return false;
            inputSupportsRtv = SUCCEEDED(m_Device->CreateRenderTargetView(yuv420.input.Get(), nullptr, &yuv420.inputRtv));
        }
        else if (SUCCEEDED(m_Device->CreateTexture2D(&desc, nullptr, &yuv420.input)) &&
            SUCCEEDED(m_Device->CreateRenderTargetView(yuv420.input.Get(), nullptr, &yuv420.inputRtv)) &&
            SUCCEEDED(
                videoDevice->CreateVideoProcessorInputView(yuv420.input.Get(), formats.Get(), &inView, &yuv420.inputView)))
        {
            inputSupportsRtv = true;
        }
        else
        {
            yuv420.inputView.Reset();
            yuv420.inputRtv.Reset();
            yuv420.input.Reset();
            desc.BindFlags = 0;
            if (FAILED(m_Device->CreateTexture2D(&desc, nullptr, &yuv420.input)) ||
                FAILED(
                    videoDevice->CreateVideoProcessorInputView(yuv420.input.Get(), formats.Get(), &inView, &yuv420.inputView
                    )))
            {
                return false;
            }
        }

        if (inputSupportsRtv)
        {
            D3D11_TEXTURE2D_DESC cleanDesc = desc;
            cleanDesc.BindFlags = D3D11_BIND_SHADER_RESOURCE;
            if (SUCCEEDED(m_Device->CreateTexture2D(&cleanDesc, nullptr, &yuv420.cleanInput)) &&
                SUCCEEDED(m_Device->CreateShaderResourceView(yuv420.cleanInput.Get(), nullptr, &yuv420.cleanInputSrv)) &&
                EnsureGpuCursorPipeline())
            {
                yuv420.gpuCursorSupported = true;
            }
            else
            {
                yuv420.cleanInputSrv.Reset();
                yuv420.cleanInput.Reset();
                yuv420.gpuCursorSupported = false;
            }
        }

        desc.Width = yuv420.outputWidth;
        desc.Height = yuv420.outputHeight;
        desc.Format = yuv420.outputFormat;
        desc.BindFlags = D3D11_BIND_RENDER_TARGET;
        if (FAILED(m_Device->CreateTexture2D(&desc, nullptr, &yuv420.output))) return false;
        if (p010)
        {
            if (!PrepareP010Conversion())
            {
                OSM_LOG_WARN("HostCapture GPU P010 conversion unavailable; using RGB10 readback");
                return false;
            }
        }
        else
        {
            if (FAILED(videoDevice->CreateVideoProcessorOutputView(
                    yuv420.output.Get(), formats.Get(), &outView, &yuv420.outputView)) ||
                FAILED(videoDevice->CreateVideoProcessor(formats.Get(), 0, &yuv420.processor)))
            {
                return false;
            }

            auto* processor = yuv420.processor.Get();
            const RECT srcRect{0, 0, sourceWidth, sourceHeight};
            const RECT dstRect{0, 0, yuv420.outputWidth, yuv420.outputHeight};
            yuv420.context->VideoProcessorSetStreamFrameFormat(processor, 0, D3D11_VIDEO_FRAME_FORMAT_PROGRESSIVE);
            yuv420.context->VideoProcessorSetStreamAutoProcessingMode(processor, 0, FALSE);
            yuv420.context->VideoProcessorSetStreamSourceRect(processor, 0, TRUE, &srcRect);
            yuv420.context->VideoProcessorSetStreamDestRect(processor, 0, TRUE, &dstRect);
            yuv420.context->VideoProcessorSetOutputTargetRect(processor, TRUE, &dstRect);
            yuv420.context->VideoProcessorSetStreamColorSpace1(processor, 0, inputColor);
            yuv420.context->VideoProcessorSetOutputColorSpace1(processor, outputColor);
        }

        yuv420.ready = true;
        OSM_LOG_INFO("HostCapture GPU %s conversion ready (%dx%d -> %dx%d, gpuCursor=%d)",
                     p010 ? "P010" : "NV12", sourceWidth, sourceHeight, yuv420.outputWidth, yuv420.outputHeight,
                     yuv420.gpuCursorSupported ? 1 : 0);
        return true;
    }

    bool HostCapture::PrepareP010Conversion()
    {
        auto& yuv420 = m_Yuv420;
        if (FAILED(m_Device->CreateShaderResourceView(yuv420.input.Get(), nullptr, &yuv420.pqInputSrv))) return false;
        const auto& shaders = GetP010PsBytecode();
        constexpr std::array planeFormats{DXGI_FORMAT_R16_UNORM, DXGI_FORMAT_R16G16_UNORM};
        for (size_t plane = 0; plane < planeFormats.size(); ++plane)
        {
            D3D11_RENDER_TARGET_VIEW_DESC view{};
            view.Format = planeFormats[plane];
            view.ViewDimension = D3D11_RTV_DIMENSION_TEXTURE2D;
            if (shaders[plane].empty() ||
                FAILED(m_Device->CreatePixelShader(shaders[plane].data(), shaders[plane].size(), nullptr,
                                                   &yuv420.pqShaders[plane])) ||
                FAILED(m_Device->CreateRenderTargetView(yuv420.output.Get(), &view, &yuv420.pqOutputViews[plane])))
            {
                return false;
            }
        }

        const CbP010Data geometry{
            static_cast<float>(yuv420.sourceWidth) / yuv420.outputWidth,
            static_cast<float>(yuv420.sourceHeight) / yuv420.outputHeight,
            static_cast<uint32_t>(yuv420.sourceWidth), static_cast<uint32_t>(yuv420.sourceHeight)};
        D3D11_BUFFER_DESC buffer{};
        buffer.ByteWidth = sizeof(geometry);
        buffer.Usage = D3D11_USAGE_IMMUTABLE;
        buffer.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
        const D3D11_SUBRESOURCE_DATA initialData{&geometry, 0, 0};
        return SUCCEEDED(m_Device->CreateBuffer(&buffer, &initialData, &yuv420.pqGeometry));
    }

    bool HostCapture::BlitYuv420()
    {
        HostVideoProgress::Scope step(m_Progress, "gpu-convert");
        auto& yuv420 = m_Yuv420;
        if (!yuv420.IsP010())
        {
            D3D11_VIDEO_PROCESSOR_STREAM stream{};
            stream.Enable = TRUE;
            stream.pInputSurface = yuv420.inputView.Get();
            return SUCCEEDED(yuv420.context->VideoProcessorBlt(yuv420.processor.Get(), yuv420.outputView.Get(), 0, 1, &stream));
        }

        m_Context->OMSetBlendState(nullptr, nullptr, 0xFFFFFFFF);
        m_Context->OMSetDepthStencilState(nullptr, 0);
        m_Context->RSSetState(nullptr);
        m_Context->IASetInputLayout(nullptr);
        m_Context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLESTRIP);
        m_Context->VSSetShader(m_TonemapVs.Get(), nullptr, 0);
        ID3D11ShaderResourceView* input = yuv420.pqInputSrv.Get();
        ID3D11Buffer* geometry = yuv420.pqGeometry.Get();
        m_Context->PSSetShaderResources(0, 1, &input);
        m_Context->PSSetConstantBuffers(0, 1, &geometry);

        for (size_t plane = 0; plane < yuv420.pqOutputViews.size(); ++plane)
        {
            ID3D11RenderTargetView* target = yuv420.pqOutputViews[plane].Get();
            m_Context->OMSetRenderTargets(1, &target, nullptr);
            D3D11_VIEWPORT viewport{};
            viewport.Width = static_cast<float>(yuv420.outputWidth >> plane);
            viewport.Height = static_cast<float>(yuv420.outputHeight >> plane);
            viewport.MaxDepth = 1.0f;
            m_Context->RSSetViewports(1, &viewport);
            m_Context->PSSetShader(yuv420.pqShaders[plane].Get(), nullptr, 0);
            m_Context->Draw(4, 0);
        }

        ID3D11ShaderResourceView* noInput = nullptr;
        ID3D11RenderTargetView* noTarget = nullptr;
        m_Context->PSSetShaderResources(0, 1, &noInput);
        m_Context->OMSetRenderTargets(1, &noTarget, nullptr);
        return true;
    }

    bool HostCapture::EnsureGpuCursorTextures(int minWidth, int minHeight)
    {
        auto& yuv420 = m_Yuv420;
        if (!m_Device) return false;
        const int reqW = std::clamp(minWidth, kMinCursorBoxSize, kMaxCursorBoxSize);
        const int reqH = std::clamp(minHeight, kMinCursorBoxSize, kMaxCursorBoxSize);
        if (yuv420.cursorBlackTex && yuv420.cursorBlackSrv &&
            yuv420.cursorWhiteTex && yuv420.cursorWhiteSrv &&
            yuv420.cursorTexWidth >= reqW && yuv420.cursorTexHeight >= reqH)
        {
            return true;
        }

        int texW = kMinCursorBoxSize;
        while (texW < reqW && texW < kMaxCursorBoxSize) texW *= 2;
        int texH = kMinCursorBoxSize;
        while (texH < reqH && texH < kMaxCursorBoxSize) texH *= 2;
        texW = std::min(texW, kMaxCursorBoxSize);
        texH = std::min(texH, kMaxCursorBoxSize);

        yuv420.cursorBlackSrv.Reset();
        yuv420.cursorBlackTex.Reset();
        yuv420.cursorWhiteSrv.Reset();
        yuv420.cursorWhiteTex.Reset();
        yuv420.cursorTexWidth = 0;
        yuv420.cursorTexHeight = 0;
        yuv420.uploadedDxgiShapeGen = 0;
        yuv420.uploadedCursorHandle = nullptr;

        D3D11_TEXTURE2D_DESC ctd{};
        ctd.Width = static_cast<UINT>(texW);
        ctd.Height = static_cast<UINT>(texH);
        ctd.MipLevels = 1;
        ctd.ArraySize = 1;
        ctd.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
        ctd.SampleDesc.Count = 1;
        ctd.Usage = D3D11_USAGE_DEFAULT;
        ctd.BindFlags = D3D11_BIND_SHADER_RESOURCE;
        if (FAILED(m_Device->CreateTexture2D(&ctd, nullptr, &yuv420.cursorBlackTex)) ||
            FAILED(m_Device->CreateShaderResourceView(yuv420.cursorBlackTex.Get(), nullptr, &yuv420.cursorBlackSrv)) ||
            FAILED(m_Device->CreateTexture2D(&ctd, nullptr, &yuv420.cursorWhiteTex)) ||
            FAILED(m_Device->CreateShaderResourceView(yuv420.cursorWhiteTex.Get(), nullptr, &yuv420.cursorWhiteSrv)))
        {
            return false;
        }

        yuv420.cursorTexWidth = texW;
        yuv420.cursorTexHeight = texH;
        return true;
    }

    bool HostCapture::EnsureGpuCursorPipeline()
    {
        auto& yuv420 = m_Yuv420;
        if (!m_Device || !m_Context) return false;
        if (yuv420.cursorVs && yuv420.cursorPs && yuv420.cursorCb &&
            EnsureGpuCursorTextures(kMinCursorBoxSize, kMinCursorBoxSize))
        {
            return true;
        }

        const auto& vsBytes = GetFullscreenQuadVsBytecode();
        const auto& psBytes = GetCursorCompositePsBytecode();
        if (vsBytes.empty() || psBytes.empty())
        {
            OSM_LOG_WARN("HostCapture GPU cursor shader compile failed");
            return false;
        }
        if (FAILED(m_Device->CreateVertexShader(vsBytes.data(), vsBytes.size(), nullptr, &yuv420.cursorVs)) ||
            FAILED(m_Device->CreatePixelShader(psBytes.data(), psBytes.size(), nullptr, &yuv420.cursorPs)))
        {
            return false;
        }

        D3D11_BUFFER_DESC cbd{};
        cbd.ByteWidth = sizeof(CbCursorData);
        cbd.Usage = D3D11_USAGE_DYNAMIC;
        cbd.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
        cbd.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;
        if (FAILED(m_Device->CreateBuffer(&cbd, nullptr, &yuv420.cursorCb))) return false;

        return EnsureGpuCursorTextures(kMinCursorBoxSize, kMinCursorBoxSize);
    }

    bool HostCapture::DrawGpuCursorOntoInput(bool freshFrame, bool& outChanged)
    {
        outChanged = false;
        auto& yuv420 = m_Yuv420;
        if (!yuv420.gpuCursorSupported || !yuv420.hasCleanInput || !yuv420.inputRtv || !yuv420.cleanInputSrv)
        {
            return false;
        }

        auto restoreOldBox = [&]()
        {
            if (!freshFrame && yuv420.hasDrawnCursor &&
                yuv420.lastBoxRight > yuv420.lastBoxLeft && yuv420.lastBoxBottom > yuv420.lastBoxTop)
            {
                D3D11_BOX oldBox{};
                oldBox.left = static_cast<UINT>(yuv420.lastBoxLeft);
                oldBox.top = static_cast<UINT>(yuv420.lastBoxTop);
                oldBox.front = 0;
                oldBox.right = static_cast<UINT>(yuv420.lastBoxRight);
                oldBox.bottom = static_cast<UINT>(yuv420.lastBoxBottom);
                oldBox.back = 1;
                m_Context->CopySubresourceRegion(
                    yuv420.input.Get(), 0, oldBox.left, oldBox.top, 0,
                    yuv420.cleanInput.Get(), 0, &oldBox);
                yuv420.hasDrawnCursor = false;
            }
        };

        bool shapeUpdated = false;
        int drawX = 0;
        int drawY = 0;
        int curW = 0;
        int curH = 0;
        bool cursorVisible = false;

        // Prefer native DXGI hardware pointer shape: delivers exact DWM .ani animation frames,
        // Windows Accessibility oversized pointers (up to 512x512), and avoids double-cursoring
        // when DWM already composites software cursors into the desktop surface.
        if (m_DxgiPointerSeen && (!m_DxgiPointerVisible || m_DxgiPointerHasShape))
        {
            cursorVisible = m_DxgiPointerVisible && m_DxgiPointerHasShape;
            if (cursorVisible)
            {
                drawX = m_DxgiPointerX;
                drawY = m_DxgiPointerY;
                curW = m_DxgiPointerW;
                curH = m_DxgiPointerH;
                if (!EnsureGpuCursorTextures(curW, curH)) return false;

                if (!yuv420.uploadedFromDxgi || yuv420.uploadedDxgiShapeGen != m_DxgiPointerShapeGen)
                {
                    D3D11_BOX dstBox{0, 0, 0, static_cast<UINT>(curW), static_cast<UINT>(curH), 1};
                    m_Context->UpdateSubresource(yuv420.cursorBlackTex.Get(), 0, &dstBox,
                                                 m_DxgiPointerBlack.data(), static_cast<UINT>(curW) * 4, 0);
                    m_Context->UpdateSubresource(yuv420.cursorWhiteTex.Get(), 0, &dstBox,
                                                 m_DxgiPointerWhite.data(), static_cast<UINT>(curW) * 4, 0);
                    yuv420.uploadedFromDxgi = true;
                    yuv420.uploadedDxgiShapeGen = m_DxgiPointerShapeGen;
                    yuv420.activeCursorW = curW;
                    yuv420.activeCursorH = curH;
                    shapeUpdated = true;
                }
            }
        }
        else
        {
            // Fallback before DXGI delivers its first mouse update (uses dynamic size + .ani stepping).
            CURSORINFO ci{};
            ci.cbSize = sizeof(ci);
            const bool gdiShowing = GetCursorInfo(&ci) &&
                ((ci.flags & CURSOR_SHOWING) != 0) &&
                ((ci.flags & CURSOR_SUPPRESSED) == 0) &&
                (ci.hCursor != nullptr);
            if (gdiShowing)
            {
                const int cx = ci.ptScreenPos.x - m_DesktopRect.left;
                const int cy = ci.ptScreenPos.y - m_DesktopRect.top;
                if (cx >= -kMaxCursorBoxSize && cy >= -kMaxCursorBoxSize &&
                    cx < yuv420.sourceWidth + kMaxCursorBoxSize && cy < yuv420.sourceHeight + kMaxCursorBoxSize)
                {
                    const uint64_t nowMs = NowMillis();
                    const bool handleChanged = yuv420.uploadedFromDxgi || (ci.hCursor != yuv420.uploadedCursorHandle);
                    if (handleChanged)
                    {
                        int hotX = 0, hotY = 0, gw = 0, gh = 0;
                        if (!QueryGdiCursorMetrics(ci.hCursor, hotX, hotY, gw, gh))
                        {
                            if (!freshFrame && yuv420.hasDrawnCursor)
                            {
                                restoreOldBox();
                                outChanged = true;
                            }
                            return true;
                        }
                        yuv420.uploadedHotX = hotX;
                        yuv420.uploadedHotY = hotY;
                        yuv420.uploadedGdiW = gw;
                        yuv420.uploadedGdiH = gh;
                    }

                    curW = std::clamp(yuv420.uploadedGdiW, 32, kMaxCursorBoxSize);
                    curH = std::clamp(yuv420.uploadedGdiH, 32, kMaxCursorBoxSize);
                    const UINT prevStep = m_GdiAniStep;
                    const UINT aniStep = ResolveGdiAniStep(ci.hCursor, curW, curH, nowMs);
                    const bool aniAdvanced = (!handleChanged && aniStep != prevStep);
                    const bool periodicCheck = (!handleChanged && !aniAdvanced && (nowMs - yuv420.uploadedCursorMs) >=
                        120ULL);

                    if (handleChanged || aniAdvanced || periodicCheck)
                    {
                        if (!EnsureCursorScratch(std::max(curW, curH)) || !EnsureGpuCursorTextures(curW, curH))
                        {
                            return false;
                        }
                        const int stride = m_CursorScratchSize;
                        for (int y = 0; y < curH; ++y)
                        {
                            std::memset(m_CursorBlackBits + static_cast<size_t>(y) * stride, 0x00,
                                        static_cast<size_t>(curW) * 4);
                            std::memset(m_CursorWhiteBits + static_cast<size_t>(y) * stride, 0xFF,
                                        static_cast<size_t>(curW) * 4);
                        }
                        DrawIconEx(m_CursorBlackDc, 0, 0, ci.hCursor, 0, 0, aniStep, nullptr, DI_NORMAL);
                        DrawIconEx(m_CursorWhiteDc, 0, 0, ci.hCursor, 0, 0, aniStep, nullptr, DI_NORMAL);
                        GdiFlush();

                        const size_t tightCount = static_cast<size_t>(curW) * static_cast<size_t>(curH);
                        bool pixelsChanged = handleChanged || aniAdvanced ||
                            m_CursorPrevBlack.size() != tightCount || m_CursorPrevWhite.size() != tightCount;
                        if (!pixelsChanged)
                        {
                            for (int y = 0; y < curH; ++y)
                            {
                                if (std::memcmp(m_CursorPrevBlack.data() + static_cast<size_t>(y) * curW,
                                                m_CursorBlackBits + static_cast<size_t>(y) * stride,
                                                static_cast<size_t>(curW) * 4) != 0 ||
                                    std::memcmp(m_CursorPrevWhite.data() + static_cast<size_t>(y) * curW,
                                                m_CursorWhiteBits + static_cast<size_t>(y) * stride,
                                                static_cast<size_t>(curW) * 4) != 0)
                                {
                                    pixelsChanged = true;
                                    break;
                                }
                            }
                        }

                        yuv420.uploadedFromDxgi = false;
                        yuv420.uploadedCursorHandle = ci.hCursor;
                        yuv420.uploadedCursorMs = nowMs;
                        yuv420.activeCursorW = curW;
                        yuv420.activeCursorH = curH;
                        if (pixelsChanged)
                        {
                            m_CursorPrevBlack.resize(tightCount);
                            m_CursorPrevWhite.resize(tightCount);
                            for (int y = 0; y < curH; ++y)
                            {
                                std::memcpy(m_CursorPrevBlack.data() + static_cast<size_t>(y) * curW,
                                            m_CursorBlackBits + static_cast<size_t>(y) * stride,
                                            static_cast<size_t>(curW) * 4);
                                std::memcpy(m_CursorPrevWhite.data() + static_cast<size_t>(y) * curW,
                                            m_CursorWhiteBits + static_cast<size_t>(y) * stride,
                                            static_cast<size_t>(curW) * 4);
                            }
                            D3D11_BOX dstBox{0, 0, 0, static_cast<UINT>(curW), static_cast<UINT>(curH), 1};
                            m_Context->UpdateSubresource(yuv420.cursorBlackTex.Get(), 0, &dstBox,
                                                         m_CursorPrevBlack.data(), static_cast<UINT>(curW) * 4, 0);
                            m_Context->UpdateSubresource(yuv420.cursorWhiteTex.Get(), 0, &dstBox,
                                                         m_CursorPrevWhite.data(), static_cast<UINT>(curW) * 4, 0);
                            shapeUpdated = true;
                        }
                    }

                    drawX = cx - yuv420.uploadedHotX;
                    drawY = cy - yuv420.uploadedHotY;
                    cursorVisible = true;
                }
            }
        }

        if (!cursorVisible)
        {
            if (!freshFrame && yuv420.hasDrawnCursor)
            {
                restoreOldBox();
                outChanged = true;
            }
            return true;
        }

        const int x0 = std::clamp(drawX, 0, yuv420.sourceWidth);
        const int y0 = std::clamp(drawY, 0, yuv420.sourceHeight);
        const int x1 = std::clamp(drawX + curW, 0, yuv420.sourceWidth);
        const int y1 = std::clamp(drawY + curH, 0, yuv420.sourceHeight);
        const bool inBounds = (x1 > x0 && y1 > y0);

        if (!freshFrame)
        {
            if (!inBounds)
            {
                if (yuv420.hasDrawnCursor)
                {
                    restoreOldBox();
                    outChanged = true;
                }
                return true;
            }
            if (yuv420.hasDrawnCursor && !shapeUpdated &&
                drawX == yuv420.lastCursorX && drawY == yuv420.lastCursorY)
            {
                return true;
            }
        }

        restoreOldBox();
        if (!inBounds) return true;

        const D3D11_BOX background{static_cast<UINT>(x0), static_cast<UINT>(y0), 0,
                                   static_cast<UINT>(x1), static_cast<UINT>(y1), 1};
        m_Context->CopySubresourceRegion(yuv420.cleanInput.Get(), 0, background.left, background.top, 0,
                                         yuv420.input.Get(), 0, &background);

        D3D11_MAPPED_SUBRESOURCE cbMap{};
        if (FAILED(m_Context->Map(yuv420.cursorCb.Get(), 0, D3D11_MAP_WRITE_DISCARD, 0, &cbMap))) return false;
        auto* cb = static_cast<CbCursorData*>(cbMap.pData);
        cb->originX = drawX;
        cb->originY = drawY;
        cb->sdrWhiteNits = yuv420.IsP010() ? std::max(1.0f, m_SdrWhiteScale) * 80.0f : 0.0f;
        cb->pad = 0.0f;
        m_Context->Unmap(yuv420.cursorCb.Get(), 0);

        m_Context->OMSetBlendState(nullptr, nullptr, 0xFFFFFFFF);
        m_Context->OMSetDepthStencilState(nullptr, 0);
        m_Context->RSSetState(nullptr);

        ID3D11RenderTargetView* rtv = yuv420.inputRtv.Get();
        m_Context->OMSetRenderTargets(1, &rtv, nullptr);

        D3D11_VIEWPORT vp{};
        vp.TopLeftX = static_cast<float>(x0);
        vp.TopLeftY = static_cast<float>(y0);
        vp.Width = static_cast<float>(x1 - x0);
        vp.Height = static_cast<float>(y1 - y0);
        vp.MinDepth = 0.0f;
        vp.MaxDepth = 1.0f;
        m_Context->RSSetViewports(1, &vp);

        m_Context->IASetInputLayout(nullptr);
        m_Context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLESTRIP);
        m_Context->VSSetShader(yuv420.cursorVs.Get(), nullptr, 0);
        m_Context->PSSetShader(yuv420.cursorPs.Get(), nullptr, 0);
        ID3D11Buffer* cbPtr = yuv420.cursorCb.Get();
        m_Context->PSSetConstantBuffers(0, 1, &cbPtr);
        ID3D11ShaderResourceView* srvs[3] = {
            yuv420.cleanInputSrv.Get(), yuv420.cursorBlackSrv.Get(), yuv420.cursorWhiteSrv.Get()
        };
        m_Context->PSSetShaderResources(0, 3, srvs);
        m_Context->Draw(4, 0);

        ID3D11ShaderResourceView* nullSrvs[3] = {nullptr, nullptr, nullptr};
        ID3D11RenderTargetView* nullRtv = nullptr;
        m_Context->PSSetShaderResources(0, 3, nullSrvs);
        m_Context->OMSetRenderTargets(1, &nullRtv, nullptr);

        yuv420.hasDrawnCursor = true;
        yuv420.lastCursorX = drawX;
        yuv420.lastCursorY = drawY;
        yuv420.lastBoxLeft = x0;
        yuv420.lastBoxTop = y0;
        yuv420.lastBoxRight = x1;
        yuv420.lastBoxBottom = y1;
        outChanged = true;
        return true;
    }

    bool HostCapture::RefreshCachedYuv420Cursor(bool keepOnGpu, bool captureCursor)
    {
        auto& yuv420 = m_Yuv420;
        if (!yuv420.ready || !yuv420.gpuCursorSupported || !yuv420.hasCleanInput) return false;

        bool changed = false;
        if (captureCursor)
        {
            if (!DrawGpuCursorOntoInput(false, changed)) return false;
        }
        else if (yuv420.hasDrawnCursor &&
            yuv420.lastBoxRight > yuv420.lastBoxLeft && yuv420.lastBoxBottom > yuv420.lastBoxTop)
        {
            D3D11_BOX oldBox{};
            oldBox.left = static_cast<UINT>(yuv420.lastBoxLeft);
            oldBox.top = static_cast<UINT>(yuv420.lastBoxTop);
            oldBox.front = 0;
            oldBox.right = static_cast<UINT>(yuv420.lastBoxRight);
            oldBox.bottom = static_cast<UINT>(yuv420.lastBoxBottom);
            oldBox.back = 1;
            m_Context->CopySubresourceRegion(
                yuv420.input.Get(), 0, oldBox.left, oldBox.top, 0,
                yuv420.cleanInput.Get(), 0, &oldBox);
            yuv420.hasDrawnCursor = false;
            changed = true;
        }

        if (!changed) return false;

        if (!BlitYuv420()) return false;
        if (!keepOnGpu)
        {
            yuv420.readbackPending = false;
            yuv420.readbackHasUnflushed = false;
            m_Context->CopyResource(yuv420.readback.Get(), yuv420.output.Get());
            if (!ReadStagingPixels(yuv420.readback.Get(), yuv420.RowBytes(),
                                   static_cast<size_t>(yuv420.outputHeight) * 3 / 2))
            {
                return false;
            }
        }
        ++m_LastFrameRevision;
        return true;
    }

    bool HostCapture::FlushPendingYuv420Readback()
    {
        auto& yuv420 = m_Yuv420;
        if (!m_LastFrameIsYuv420 || m_LastFrameInGpu || !yuv420.readback2 || !yuv420.readbackHasUnflushed)
        {
            return false;
        }
        ID3D11Texture2D* pendingTex =
            (yuv420.readbackIndex == 0) ? yuv420.readback2.Get() : yuv420.readback.Get();
        const size_t rows = static_cast<size_t>(yuv420.outputHeight) * 3 / 2;
        yuv420.readbackHasUnflushed = false;
        yuv420.readbackPending = false;
        return ReadStagingPixels(pendingTex, yuv420.RowBytes(), rows);
    }

    bool HostCapture::CaptureYuv420(ID3D11Texture2D* source, bool keepOnGpu, bool captureCursor)
    {
        if (!PrepareYuv420Conversion(m_Width, m_Height)) return false;
        auto& yuv420 = m_Yuv420;
        if (captureCursor && !yuv420.gpuCursorSupported) return false;

        if (source != yuv420.input.Get()) m_Context->CopyResource(yuv420.input.Get(), source);
        if (captureCursor)
        {
            yuv420.hasCleanInput = true;
            yuv420.hasDrawnCursor = false;
            bool cursorChanged = false;
            if (!DrawGpuCursorOntoInput(true, cursorChanged))
            {
                return false;
            }
        }
        else
        {
            yuv420.hasCleanInput = false;
            yuv420.hasDrawnCursor = false;
        }

        if (BlitYuv420())
        {
            if (keepOnGpu) return true;
            const size_t rows = static_cast<size_t>(yuv420.outputHeight) * 3 / 2;
            const size_t rowBytes = yuv420.RowBytes();
            if (!yuv420.readback && SUCCEEDED(CreateReadbackTexture(m_Device.Get(), yuv420.outputWidth,
                    yuv420.outputHeight, yuv420.outputFormat, yuv420.readback.GetAddressOf())))
            {
                CreateReadbackTexture(m_Device.Get(), yuv420.outputWidth, yuv420.outputHeight,
                                      yuv420.outputFormat, yuv420.readback2.GetAddressOf());
            }
            if (yuv420.readback2)
            {
                ID3D11Texture2D* writeTex =
                    (yuv420.readbackIndex == 0) ? yuv420.readback.Get() : yuv420.readback2.Get();
                ID3D11Texture2D* readTex =
                    (yuv420.readbackIndex == 0) ? yuv420.readback2.Get() : yuv420.readback.Get();
                bool ok = true;
                if (!yuv420.readbackPending)
                {
                    // 第一帧没有可读的旧数据，阻塞读一次把流水线建立起来
                    m_Context->CopyResource(writeTex, yuv420.output.Get());
                    ok = ReadStagingPixels(writeTex, rowBytes, rows);
                    yuv420.readbackPending = ok;
                    yuv420.readbackHasUnflushed = false;
                }
                else
                {
                    ok = ReadStagingPixels(readTex, rowBytes, rows);
                    if (ok)
                    {
                        m_Context->CopyResource(writeTex, yuv420.output.Get());
                        yuv420.readbackHasUnflushed = true;
                    }
                    else
                    {
                        yuv420.readbackPending = false;
                        yuv420.readbackHasUnflushed = false;
                    }
                }
                yuv420.readbackIndex ^= 1;
                if (ok) return true;
            }
            else if (yuv420.readback)
            {
                m_Context->CopyResource(yuv420.readback.Get(), yuv420.output.Get());
                if (ReadStagingPixels(yuv420.readback.Get(), rowBytes, rows))
                {
                    return true;
                }
            }
        }
        if (m_ReadbackTimedOut) return false;
        OSM_LOG_WARN("HostCapture GPU %s conversion or readback failed; using RGB capture", yuv420.IsP010() ? "P010" : "NV12");
        if (m_LastFrameInGpu) m_HasLastFrame = false;
        yuv420.ready = false;
        return false;
    }

    bool HostCapture::ReadStagingPixels(ID3D11Texture2D* texture, size_t rowBytes, size_t rows)
    {
        if (!m_BoundReadback && !m_ConsecutiveDuplFailures && !m_MissingFrameSinceMs)
            return SUCCEEDED(MapStagingPixels(texture, rowBytes, rows, 0));
        const auto startUs = NowMicros();
        auto hr = MapStagingPixels(texture, rowBytes, rows, D3D11_MAP_FLAG_DO_NOT_WAIT);
        if (hr == DXGI_ERROR_WAS_STILL_DRAWING)
        {
            HostVideoProgress::Scope step(m_Progress, "gpu-readback-wait");
            m_Context->Flush();
            do
            {
                const auto elapsedUs = NowMicros() - startUs;
                if (elapsedUs >= (m_BoundReadback ? 32000ULL : 200000ULL))
                {
                    m_ReadbackTimedOut = true;
                    OSM_LOG_WARN("GPU readback timeout after %lluus (generation=%llu)", elapsedUs, m_DuplicationGeneration);
                    return false;
                }
                if (elapsedUs >= 1000) Sleep(1);
                else SwitchToThread();
                hr = MapStagingPixels(texture, rowBytes, rows, D3D11_MAP_FLAG_DO_NOT_WAIT);
            } while (hr == DXGI_ERROR_WAS_STILL_DRAWING);
        }
        return SUCCEEDED(hr);
    }

    HRESULT HostCapture::MapStagingPixels(ID3D11Texture2D* texture, size_t rowBytes, size_t rows, UINT flags)
    {
        D3D11_MAPPED_SUBRESOURCE mapped{};
        HostVideoProgress::Scope step(m_Progress, "gpu-readback");
        const HRESULT hr = m_Context->Map(texture, 0, D3D11_MAP_READ, flags, &mapped);
        if (FAILED(hr)) return hr;
        if (mapped.RowPitch < rowBytes)
        {
            m_Context->Unmap(texture, 0);
            return E_FAIL;
        }
        const auto* source = static_cast<const uint8_t*>(mapped.pData);
        m_LastFramePixels.resize(rowBytes * rows);
        if (mapped.RowPitch == rowBytes)
        {
            std::memcpy(m_LastFramePixels.data(), source, m_LastFramePixels.size());
        }
        else
        {
            for (size_t y = 0; y < rows; ++y)
            {
                std::memcpy(m_LastFramePixels.data() + y * rowBytes, source + y * mapped.RowPitch, rowBytes);
            }
        }
        m_Context->Unmap(texture, 0);
        return S_OK;
    }

    bool HostCapture::CaptureHdrFrame(ID3D11Texture2D* source, const D3D11_TEXTURE2D_DESC& desc,
                                      bool wantYuv420, bool keepOnGpu, bool captureCursor)
    {
        m_HasTonemapSource = ConvertAcquiredTexture(source, desc, true, false);
        if (!m_HasTonemapSource) return false;
        if (wantYuv420 && CaptureYuv420(m_TonemapRtTex.Get(), keepOnGpu, captureCursor))
        {
            ++m_LastFrameRevision;
            m_LastFrameIsHdr10Pq = true;
            m_LastFrameIsYuv420 = true;
            m_LastFrameInGpu = keepOnGpu;
            m_LastFrameWidth = m_Yuv420Width;
            m_LastFrameHeight = m_Yuv420Height;
            m_HasLastFrame = true;
            return true;
        }

        if (!StageRgbTexture(m_TonemapRtTex.Get())) return false;
        m_HdrReadbackQueuedUs = NowMicros();
        m_Context->Flush();
        return true;
    }

    HRESULT HostCapture::ReadPendingHdrFrame()
    {
        if (m_HdrReadbackQueuedUs == 0) return S_FALSE;
        D3D11_TEXTURE2D_DESC desc{};
        if (m_StagingTex) m_StagingTex->GetDesc(&desc);
        if (desc.Format != DXGI_FORMAT_R10G10B10A2_UNORM ||
            desc.Width != static_cast<UINT>(m_Width) || desc.Height != static_cast<UINT>(m_Height))
        {
            m_HdrReadbackQueuedUs = 0;
            return E_FAIL;
        }
        const HRESULT hr = MapStagingPixels(m_StagingTex.Get(), static_cast<size_t>(desc.Width) * 4,
                                            desc.Height, D3D11_MAP_FLAG_DO_NOT_WAIT);
        if (hr == DXGI_ERROR_WAS_STILL_DRAWING) return hr;
        m_HdrReadbackQueuedUs = 0;
        if (FAILED(hr)) return hr;

        ++m_LastFrameRevision;
        m_LastFrameIsHdr10Pq = true;
        m_LastFrameIsYuv420 = false;
        m_LastFrameInGpu = false;
        m_LastFrameWidth = m_Width;
        m_LastFrameHeight = m_Height;
        m_HasLastFrame = true;
        return S_OK;
    }

    void HostCapture::PresentMirror(uint64_t deadlineUs)
    {
        if (m_Mirror && m_Duplication && m_HasLastFrame && m_LastFrameIsYuv420 && !m_LastFrameIsHdr10Pq &&
            m_Yuv420.input && !m_OnSecureDesktop.load(std::memory_order_relaxed))
            m_Mirror->Present(m_Context.Get(), m_Yuv420.input.Get(), m_DeviceName, m_LastFrameRevision, deadlineUs);
    }

    std::jthread HostCapture::BeginInitialGdiFrame(const std::atomic<bool>& privacyActive)
    {
        // Only overlap the known unsupported-duplication path. There are no
        // shared D3D resources to touch, and the codec stays on its usual thread.
        if (!m_DuplicationUnsupported || m_Device || m_Duplication || IsDesktopPair() ||
            m_DeviceName.empty() || m_OutputIsHdr || OnSecureDesktop() || privacyActive.load()) return {};
        try
        {
            return std::jthread([this, &privacyActive]
            {
                try
                {
                    SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
                    if (privacyActive.load() || HostSystemAgent::IsSessionLocked() || !OnDefaultInputDesktop()) return;
                    auto sample = std::make_unique<InitialGdiFrame>();
                    sample->device = m_DeviceName;
                    sample->bounds = m_DesktopRect;
                    sample->cursor = m_CaptureCursor.load(std::memory_order_relaxed);
                    sample->frame.captureTimeUs = NowMicros();
                    if (!CaptureViaGdi(sample->frame, sample->cursor) || privacyActive.load() ||
                        !OnDefaultInputDesktop()) return;
                    sample->frame.prefetchedUs = NowMicros();
                    m_InitialGdi = std::move(sample);
                }
                catch (const std::exception&)
                {
                    // Leave the ordinary first capture in charge if staging failed.
                }
            });
        }
        catch (const std::exception&)
        {
            return {};
        }
    }

    bool HostCapture::CaptureNextFrame(CapturedFrame& outFrame, int initialWaitMs, bool preferPqHdr,
                                       const std::atomic<bool>* privacyScreenActive, int cachedFrameWaitMs,
                                       uint64_t pairDeadlineMs)
    {
        HostVideoProgress::Scope captureStep(m_Progress, "desktop");
        // Single-use even if the normal secure desktop or privacy checks below
        // skip this frame. Never let a rejected image survive a desktop switch.
        auto initial = std::move(m_InitialGdi);
        outFrame.prefetchedUs = 0;
        if (IsDesktopPair())
        {
            const int budgetMs = m_HasLastFrame && cachedFrameWaitMs >= 0 ? cachedFrameWaitMs : initialWaitMs;
            return CaptureDesktopPair(outFrame, budgetMs, privacyScreenActive);
        }
        // [PATCH] 诊断：每 2 秒汇总一次 duplication 的真实行为
        {
            const uint64_t diagNow = NowMillis();
            if (m_DiagLastLogMs == 0) m_DiagLastLogMs = diagNow;
            if (diagNow - m_DiagLastLogMs >= 2000)
            {
                const double secs = static_cast<double>(diagNow - m_DiagLastLogMs) / 1000.0;
                OSM_LOG_INFO("[diag] capture calls=%.1f/s timeout=%.1f/s pointerOnly=%.1f/s newFrames=%.1f/s waitMs=%d dupl=%d held=%d "
                             "desktopUpdates=%.1f/s merged=%.1f/s acquire=%.2f/%.2f ms (per call/max) "
                             "cached=%.1f/s gdi=%.1f/s gdiErrors=%u gdiMs=%.2f/%.2f generation=%llu missingMs=%llu",
                             m_DiagCalls / secs, m_DiagTimeouts / secs, m_DiagPointerOnly / secs,
                             m_DiagNewFrames / secs, m_DiagLastWaitMs, m_Duplication ? 1 : 0,
                             m_DuplicationFrameHeld ? 1 : 0, m_DiagDesktopUpdates / secs, m_DiagMergedUpdates / secs,
                             m_DiagCalls ? m_DiagAcquireUs / (1000.0 * m_DiagCalls) : 0.0, m_DiagMaxAcquireUs / 1000.0,
                             m_DiagCachedFrames / secs, m_DiagGdiFrames / secs, m_DiagGdiErrors,
                             m_DiagGdiUs / (1000.0 * std::max(1u, m_DiagGdiFrames + m_DiagGdiErrors)),
                             m_DiagMaxGdiUs / 1000.0, m_DuplicationGeneration,
                             m_MissingFrameSinceMs ? diagNow - m_MissingFrameSinceMs : 0ULL);
                m_DiagCalls = 0;
                m_DiagTimeouts = 0;
                m_DiagPointerOnly = 0;
                m_DiagNewFrames = 0;
                m_DiagCachedFrames = m_DiagGdiFrames = m_DiagGdiErrors = 0;
                m_DiagGdiUs = m_DiagMaxGdiUs = 0;
                m_DiagDesktopUpdates = m_DiagMergedUpdates = 0;
                m_DiagAcquireUs = m_DiagMaxAcquireUs = 0;
                m_DiagLastLogMs = diagNow;
            }
            ++m_DiagCalls;
            m_DiagLastWaitMs = 0;
        }
        const bool captureCursor = m_CaptureCursor.load(std::memory_order_relaxed);
        m_ReadbackTimedOut = false;
        const auto privacyActive = [&] { return privacyScreenActive && privacyScreenActive->load(); };
        const bool useLogicalCursor = privacyActive();
        if (useLogicalCursor)
        {
            m_DxgiPointerSeen = m_DxgiPointerVisible = m_DxgiPointerHasShape = false;
            m_DxgiPointerShapeBytes = 0;
        }
        const auto captureGdi = [&](bool refreshBounds)
        {
            // Only the duplication path is used while the excluded overlay is visible.
            if (privacyActive()) return false;
            ReleaseDuplicationFrame();
            HostVideoProgress::Scope step(m_Progress, "gdi");
            const auto startUs = NowMicros();
            const bool haveBounds = !refreshBounds || RefreshMonitorBoundsForGdi();
            const bool useInitial = haveBounds && initial && !m_Duplication && !m_OutputIsHdr &&
                initial->device == m_DeviceName && EqualRect(&initial->bounds, &m_DesktopRect) &&
                initial->cursor == captureCursor && NowMicros() - initial->frame.prefetchedUs <= 80000 &&
                OnDefaultInputDesktop();
            if (useInitial) outFrame = std::move(initial->frame);
            const bool ok = haveBounds && (useInitial || CaptureViaGdi(outFrame, captureCursor)) && !privacyActive();
            const auto elapsedUs = NowMicros() - startUs;
            m_DiagGdiUs += elapsedUs;
            m_DiagMaxGdiUs = std::max(m_DiagMaxGdiUs, elapsedUs);
            if (ok) ++m_DiagGdiFrames;
            else ++m_DiagGdiErrors;
            return ok;
        };
        const auto waitForDesktop = [&]
        {
            if (m_HdrReadbackQueuedUs) return false;
            m_HasLastFrame = false;
            const auto now = NowMillis();
            if (!m_MissingFrameSinceMs)
            {
                m_MissingFrameSinceMs = now;
                m_NextFrameRetryMs = now + 500;
            }
            else if (now >= m_NextFrameRetryMs && !m_MonitorCapture.Active())
            {
                ++m_FrameRetries;
                OSM_LOG_WARN("DXGI first frame missing for %llums (generation=%llu, retry=%u, privacy=%d)",
                             now - m_MissingFrameSinceMs, m_DuplicationGeneration, m_FrameRetries, privacyActive() ? 1 : 0);
                if (m_FrameRetries >= 2 && now >= m_NextMonitorCaptureMs &&
                    !privacyActive() && !m_OnSecureDesktop && !HostSystemAgent::IsInputDesktopSecure() &&
                    !HostSystemAgent::IsSessionLocked())
                {
                    const auto status = m_MonitorCapture.Start(m_Device.Get(), m_DesktopRect, m_DeviceName, m_OutputIsHdr);
                    m_NextMonitorCaptureMs = now + 30000;
                    if (SUCCEEDED(status))
                    {
                        OSM_LOG_INFO("Trying Windows Graphics Capture while DXGI has no desktop frames");
                        m_Yuv420.readbackPending = m_Yuv420.readbackHasUnflushed = false;
                        return captureGdi(false);
                    }
                    OSM_LOG_WARN("Windows Graphics Capture unavailable (hr=0x%08X)", static_cast<uint32_t>(status));
                }
                const auto retryDelay = 500ULL << std::min(m_FrameRetries, 5u);
                const bool opened = InitDuplication(!m_OutputIsHdr && (m_FrameRetries % 2 == 1));
                m_LastDuplRetryMs = NowMillis();
                m_NextFrameRetryMs = m_LastDuplRetryMs + retryDelay;
                if (!opened) m_GdiFallbackUntilMs = m_NextFrameRetryMs;
            }
            return captureGdi(!m_Duplication);
        };
        outFrame.captureTimeUs = NowMicros();
        outFrame.isHdr10Pq = false;
        outFrame.isYuv420 = false;
        outFrame.yuv420Texture.Reset();
        if (CaptureSecureDesktop(outFrame, captureCursor))
        {
            return true;
        }
        if (m_OnSecureDesktop) return false;
        RefreshOutputHdrState();
        if (m_MonitorCapture.Active() && privacyActive())
        {
            m_MonitorCapture.Stop();
            m_HasLastFrame = false;
            m_Yuv420.readbackPending = m_Yuv420.readbackHasUnflushed = false;
        }

        const uint64_t nowMs = NowMillis();
        if (m_GdiFallbackUntilMs != 0 && nowMs < m_GdiFallbackUntilMs)
        {
            return captureGdi(true);
        }

        if (m_Duplication && m_DuplicationOpenedForHdr != m_OutputIsHdr)
        {
            m_LastDuplRetryMs = nowMs;
            if (!InitDuplication()) return captureGdi(true);
        }
        if (m_Duplication && nowMs - m_LastDisplayModeCheckMs >= 500)
        {
            m_LastDisplayModeCheckMs = nowMs;
            DEVMODEW mode{};
            if (ReadDesktopMode(m_DeviceName.c_str(), mode) && DesktopModeChanged(m_DuplicationDisplayMode, mode))
            {
                m_LastDuplRetryMs = nowMs;
                if (!InitDuplication()) return captureGdi(true);
            }
        }

        if (!m_Duplication)
        {
            // Back off only while GDI is working. Privacy mode and transient
            // duplication failures still need the short retry interval.
            const uint64_t retryMs = m_DuplicationUnsupported && m_GdiBitmap && !privacyActive() ? 2000ULL : 250ULL;
            if (nowMs - m_LastDuplRetryMs >= retryMs &&
                GetAdvancedTuning().hostCaptureMode.load(std::memory_order_relaxed) != 1)
            {
                m_LastDuplRetryMs = nowMs;
                if (!InitDuplication() && m_MissingFrameSinceMs)
                {
                    m_GdiFallbackUntilMs = NowMillis() + 4000;
                    m_NextFrameRetryMs = m_GdiFallbackUntilMs + 500;
                }
            }
            if (!m_Duplication)
            {
                return captureGdi(true);
            }
        }

        const bool wantPq = preferPqHdr && m_OutputIsHdr;
        if (!wantPq) m_HdrReadbackQueuedUs = 0;
        const uint64_t hdrCaptureUs = m_HdrReadbackQueuedUs;
        const HRESULT hdrReadback = ReadPendingHdrFrame();
        const bool newHdrFrame = hdrReadback == S_OK;
        if (hdrReadback == DXGI_ERROR_WAS_STILL_DRAWING)
        {
            if (NowMicros() - hdrCaptureUs >= 300000) return false;
        }
        else if (FAILED(hdrReadback))
        {
            OSM_LOG_WARN("HDR desktop readback failed (hr=0x%08X)", static_cast<uint32_t>(hdrReadback));
            m_HasLastFrame = false;
            return false;
        }
        const bool wantYuv420 = m_Yuv420Format == (wantPq ? DXGI_FORMAT_P010 : DXGI_FORMAT_NV12) &&
            m_Yuv420Width > 0 && m_Yuv420Height > 0 && (m_Yuv420Width % 2 == 0) && (m_Yuv420Height % 2 == 0);
        const bool wantGpuFrame = wantYuv420 && m_EncoderDevice && m_EncoderDevice == m_Device.Get();
        const auto hasUsableCache = [&]
        {
            return m_HasLastFrame && m_LastFrameIsHdr10Pq == wantPq && (!m_LastFrameInGpu || wantGpuFrame) &&
                (!m_LastFrameIsYuv420 || (wantYuv420 && m_LastFrameWidth == m_Yuv420Width &&
                    m_LastFrameHeight == m_Yuv420Height && (!captureCursor || m_Yuv420.hasCleanInput)));
        };
        auto copyCachedFrame = [&](bool updated)
        {
            if (m_GdiBitmap) ReleaseGdiBitmap();
            if (m_MissingFrameSinceMs && m_HasLastFrame)
            {
                OSM_LOG_INFO("%s first frame recovered after %llums (generation=%llu, retries=%u)",
                             m_MonitorCapture.Active() ? "Windows Graphics Capture" : "DXGI",
                             NowMillis() - m_MissingFrameSinceMs, m_DuplicationGeneration, m_FrameRetries);
                m_MissingFrameSinceMs = m_NextFrameRetryMs = 0;
                m_FrameRetries = 0;
            }
            // A cached desktop can still have a new cursor. Propagate that change
            // to the encoder even when WGC/DXGI reported no new desktop pixels.
            if (m_LastFrameIsYuv420 && !updated)
            {
                updated = RefreshCachedYuv420Cursor(m_LastFrameInGpu, captureCursor);
                if (!updated && FlushPendingYuv420Readback())
                {
                    ++m_LastFrameRevision;
                    updated = true;
                }
            }
            const uint64_t revision = (captureCursor && !m_LastFrameIsYuv420) ? 0 : m_LastFrameRevision;
            if (m_LastFrameInGpu)
            {
                outFrame.yuv420Texture = m_Yuv420.output;
            }
            else if (revision == 0 || revision != outFrame.pixelRevision)
            {
                outFrame.pixels = m_LastFramePixels;
            }
            outFrame.width = m_LastFrameWidth;
            outFrame.height = m_LastFrameHeight;
            outFrame.stride = m_LastFrameIsYuv420 ? m_Yuv420.RowBytes() : m_LastFrameWidth * 4;
            outFrame.pixelRevision = revision;
            outFrame.isHdr10Pq = m_LastFrameIsHdr10Pq;
            outFrame.isYuv420 = m_LastFrameIsYuv420;
            if (newHdrFrame && outFrame.isHdr10Pq && !outFrame.isYuv420) outFrame.captureTimeUs = hdrCaptureUs;
            CursorOverlay overlay{};
            if (captureCursor && !m_LastFrameIsYuv420) OverlayCursor(outFrame, overlay);
            outFrame.updated = updated || overlay != m_LastOverlay;
            m_LastOverlay = overlay;
            if (outFrame.updated) m_TimeoutsSinceFrame = 0;
            else ++m_DiagCachedFrames;
            return true;
        };

        // The host loop already paces frame sampling. Reuse the cached desktop if no update is ready.
        const int minWaitMs = !m_HasLastFrame && m_OutputIsHdr ? 40 : 0;
        // [PATCH] 有缓存帧时也必须给 DXGI 一个非零等待窗口。
        // 原来这里是 `hasUsableCache ? 0 : ...`，即第一帧之后永远 AcquireNextFrame(0) 纯轮询。
        // 零超时与 DWM 的 Present 相位稍一错开就返回 WAIT_TIMEOUT，上层只会拿到缓存帧
        //（updated=false），于是 fresh fps 只有目标帧率的 1/3~1/6，画面卡成 PPT。
        // 用调用方算好的 initialWaitMs（≈一个帧间隔）等待，有 Present 时立即返回，不拖慢
        // 有帧的循环；只在桌面真的静止时才等满，而此时本来也没有新帧可发。
        const bool boundedCacheWait = hasUsableCache() && cachedFrameWaitMs >= 0;
        int waitMs = boundedCacheWait ? cachedFrameWaitMs : std::max(initialWaitMs, minWaitMs);
        const uint64_t waitStartMs = NowMillis();
        // Both outputs share one deadline, including cold HDR startup and timeout backoff.
        if (pairDeadlineMs)
        {
            const auto remaining = pairDeadlineMs > waitStartMs ? pairDeadlineMs - waitStartMs : 0;
            waitMs = std::min(initialWaitMs, static_cast<int>(remaining));
        }
        // [PATCH] 自适应放大等待窗口。initialWaitMs 是"一个目标帧间隔"，当目标帧率高于
        // 桌面实际的 Present 频率时（例如 240fps 目标 → 4~5ms），这个窗口短于 DWM 的
        // Present 间隔，AcquireNextFrame 会持续空转超时。连续超时就把窗口翻倍，
        // 拿到帧后立刻回落，静止时才会停在放大值（而此时本来也没有新帧可发）。
        else if (!boundedCacheWait && m_TimeoutsSinceFrame > 0)
        {
            const int steps = std::min<int>(static_cast<int>(m_TimeoutsSinceFrame), 3);
            waitMs = std::max(waitMs, std::min(33, std::max(waitMs, 4) << steps));
        }
        // Before the first DXGI pointer event we poll GDI for cursor motion.
        if (captureCursor && !m_DxgiPointerSeen && hasUsableCache())
            waitMs = std::min(waitMs, std::max(initialWaitMs - 2, 1));
        if (newHdrFrame || m_MonitorCapture.Active()) waitMs = 0;
        else if (!m_HasLastFrame && m_MissingFrameSinceMs) waitMs = std::min(waitMs, 2);
        m_DiagLastWaitMs = waitMs;

        const uint64_t waitDeadlineMs = waitStartMs + static_cast<uint64_t>(waitMs);
        int pointerOnlyDrains = 0;
        constexpr int kMaxPointerOnlyDrains = 32;
        bool drainedPointerOnlyToDeadline = false;
        DXGI_OUTDUPL_FRAME_INFO frameInfo{};
        ComPtr<IDXGIResource> desktopRes;
        HRESULT hr = DXGI_ERROR_WAIT_TIMEOUT;

        for (;;)
        {
            UINT remainingMs = static_cast<UINT>(waitMs);
            if (pointerOnlyDrains > 0)
            {
                const uint64_t curMs = NowMillis();
                if (curMs >= waitDeadlineMs || pointerOnlyDrains >= kMaxPointerOnlyDrains)
                {
                    drainedPointerOnlyToDeadline = true;
                    hr = DXGI_ERROR_WAIT_TIMEOUT;
                    break;
                }
                remainingMs = static_cast<UINT>(waitDeadlineMs - curMs);
            }

            // Let DXGI coalesce desktop updates while encoding and pacing the last frame.
            ReleaseDuplicationFrame();
            desktopRes.Reset();
            frameInfo = {};
            if (FAILED(m_ReleaseFrameResult))
            {
                hr = m_ReleaseFrameResult;
                break;
            }
            const auto acquireStartUs = NowMicros();
            {
                HostVideoProgress::Scope step(m_Progress, "dxgi-acquire");
                hr = m_Duplication->AcquireNextFrame(remainingMs, &frameInfo, &desktopRes);
            }
            const auto acquireUs = NowMicros() - acquireStartUs;
            m_DiagAcquireUs += acquireUs;
            m_DiagMaxAcquireUs = std::max(m_DiagMaxAcquireUs, acquireUs);
            if (hr == DXGI_ERROR_WAIT_TIMEOUT || FAILED(hr))
            {
                break;
            }

            m_DuplicationFrameHeld = true;
            if (frameInfo.LastPresentTime.QuadPart != 0)
            {
                m_DiagDesktopUpdates += frameInfo.AccumulatedFrames;
                if (frameInfo.AccumulatedFrames > 1) m_DiagMergedUpdates += frameInfo.AccumulatedFrames - 1;
            }
            m_LastDxgiFrameOrGdiProbeMs = NowMillis();
            m_InitialHdrTimeouts = 0;

            // Capture native DWM pointer updates (handles .ani frames & Accessibility oversized pointers)
            // while the DXGI duplication frame is held, even for pointer-only updates.
            if (!useLogicalCursor) UpdateDxgiPointer(frameInfo);
            if (m_MonitorCapture.Active() && !frameInfo.LastPresentTime.QuadPart)
            {
                desktopRes.Reset();
                ReleaseDuplicationFrame();
                hr = DXGI_ERROR_WAIT_TIMEOUT;
                break;
            }

            // A pointer-only update can reuse the desktop unless a previous readback failed.
            if (frameInfo.LastPresentTime.QuadPart == 0 && hasUsableCache() && m_ConsecutiveDuplFailures == 0)
            {
                ++m_DiagPointerOnly;
                if (captureCursor || newHdrFrame || (m_LastFrameIsYuv420 && m_Yuv420.hasDrawnCursor))
                {
                    m_TimeoutsSinceFrame = 0;
                    return copyCachedFrame(newHdrFrame);
                }

                // Flush any pipelined NV12 tail frame instead of holding it behind pointer-only events.
                if (FlushPendingYuv420Readback())
                {
                    desktopRes.Reset();
                    ReleaseDuplicationFrame();
                    m_TimeoutsSinceFrame = 0;
                    ++m_LastFrameRevision;
                    return copyCachedFrame(true);
                }

                // Host cursor is hidden (client draws local cursor); release this pointer-only update
                // and keep waiting within the current timeout budget for a real desktop pixel Present.
                desktopRes.Reset();
                ReleaseDuplicationFrame();
                // Deliver a shape change immediately. Draining more positions
                // can otherwise swallow a brief hover over a resize boundary.
                if (frameInfo.PointerShapeBufferSize != 0)
                    return copyCachedFrame(false);
                ++pointerOnlyDrains;
                continue;
            }

            m_TimeoutsSinceFrame = 0;
            break;
        }

        bool monitorFrame = false;
        if (m_MonitorCapture.Active() && hr == DXGI_ERROR_WAIT_TIMEOUT)
        {
            if (privacyActive()) return false;
            const HRESULT status = m_MonitorCapture.Acquire(desktopRes.ReleaseAndGetAddressOf());
            if (FAILED(status))
            {
                OSM_LOG_WARN("Windows Graphics Capture stopped (hr=0x%08X)", static_cast<uint32_t>(status));
                m_MonitorCapture.Stop();
                m_NextMonitorCaptureMs = NowMillis() + 30000;
                m_HasLastFrame = false;
                m_Yuv420.readbackPending = m_Yuv420.readbackHasUnflushed = false;
            }
            else if (status == S_OK)
            {
                if (privacyActive()) return false;
                monitorFrame = true;
                hr = S_OK;
                ++m_DiagDesktopUpdates;
                m_TimeoutsSinceFrame = 0;
                m_LastDxgiFrameOrGdiProbeMs = NowMillis();
            }
        }
        else if (m_MonitorCapture.Active() && SUCCEEDED(hr))
        {
            OSM_LOG_INFO("DXGI desktop resumed, releasing Windows Graphics Capture");
            m_MonitorCapture.Stop();
            m_HasLastFrame = false;
            m_Yuv420.readbackPending = m_Yuv420.readbackHasUnflushed = false;
        }

        if (hr == DXGI_ERROR_WAIT_TIMEOUT)
        {
            if (hasUsableCache())
            {
                if (m_LastFrameIsYuv420 && !m_LastFrameInGpu)
                {
                    // Desktop went idle; reset double-buffered staging so the next discrete UI update
                    // is read immediately instead of waiting behind an old staging slot.
                    m_Yuv420.readbackPending = false;
                }
            }

            ++m_TimeoutsSinceFrame;
            if (!drainedPointerOnlyToDeadline)
            {
                ++m_DiagTimeouts;
            }
            if (hasUsableCache())
            {
                // When DXGI Desktop Duplication is healthy and simply waiting because desktop
                // pixels haven't changed, never inject GDI BitBlt CPU frames into a GPU NV12
                // pipeline (which caused periodic chroma/filter shifts and 20-40ms hitches).
                if (!m_OutputIsHdr && !m_LastFrameIsYuv420 && nowMs - m_LastDxgiFrameOrGdiProbeMs >= 4000)
                {
                    m_LastDxgiFrameOrGdiProbeMs = nowMs;
                    if (captureGdi(false))
                    {
                        if (!captureCursor &&
                            outFrame.width == m_LastFrameWidth && outFrame.height == m_LastFrameHeight)
                        {
                            m_LastFramePixels = outFrame.pixels;
                            outFrame.pixelRevision = ++m_LastFrameRevision;
                        }
                        return true;
                    }
                }
                return copyCachedFrame(newHdrFrame);
            }
            if (m_HasLastFrame && m_HasTonemapSource && m_SrcCopyTex && m_LastFrameIsHdr10Pq != wantPq)
            {
                auto source = m_SrcCopyTex;
                D3D11_TEXTURE2D_DESC desc{};
                source->GetDesc(&desc);
                if (wantPq && IsHdrCaptureFormat(desc.Format))
                {
                    return m_HdrReadbackQueuedUs == 0 &&
                        CaptureHdrFrame(source.Get(), desc, wantYuv420, wantGpuFrame, captureCursor) &&
                        m_HdrReadbackQueuedUs == 0 && copyCachedFrame(true);
                }
                if (!wantPq && IsHdrCaptureFormat(desc.Format) && ConvertAcquiredTexture(source.Get(), desc, false) &&
                    ReadStagingPixels(m_StagingTex.Get(), static_cast<size_t>(m_Width) * 4, m_Height))
                {
                    ++m_LastFrameRevision;
                    m_LastFrameIsHdr10Pq = false;
                    m_LastFrameIsYuv420 = false;
                    m_LastFrameInGpu = false;
                    m_LastFrameWidth = m_Width;
                    m_LastFrameHeight = m_Height;
                    return copyCachedFrame(true);
                }
            }
            if (m_HasLastFrame && !m_LastFrameIsYuv420)
            {
                if (wantPq && !m_LastFrameIsHdr10Pq) return copyCachedFrame(false);
                return false;
            }
            if (m_OutputIsHdr && ++m_InitialHdrTimeouts < 4)
            {
                return false;
            }
            return waitForDesktop();
        }

        if (FAILED(hr))
        {
            RecordDuplicationFailure();
            OSM_LOG_WARN("AcquireNextFrame failed (hr=0x%08X, count=%u, generation=%llu, device=0x%08X)",
                         hr, m_ConsecutiveDuplFailures, m_DuplicationGeneration, m_Device->GetDeviceRemovedReason());
            m_LastDuplRetryMs = NowMillis();
            if (hr == DXGI_ERROR_ACCESS_LOST && m_ConsecutiveDuplFailures < 3 && RestoreDuplication())
            {
                OSM_LOG_INFO("DXGI reopened on existing device (generation=%llu, elapsed=%llums)",
                             m_DuplicationGeneration, NowMillis() - m_LastDuplRetryMs);
                return false;
            }
            if (m_ConsecutiveDuplFailures >= 3)
            {
                OSM_LOG_WARN("DXGI Desktop Duplication repeatedly failed; falling back to GDI for 5s");
                ReleaseD3DResources();
                m_GdiFallbackUntilMs = m_LastDuplRetryMs + 5000;
                m_ConsecutiveDuplFailures = 0;
                return captureGdi(true);
            }
            if (InitDuplication()) return false;
            return captureGdi(true);
        }

        if (!monitorFrame && frameInfo.LastPresentTime.QuadPart == 0 && !m_HasLastFrame)
        {
            desktopRes.Reset();
            return waitForDesktop();
        }

        HostVideoProgress::Scope pixels(m_Progress, "dxgi-pixels");
        bool mapSucceeded = false;
        ComPtr<ID3D11Texture2D> acquiredTex;
        if (SUCCEEDED(desktopRes.As(&acquiredTex)))
        {
            D3D11_TEXTURE2D_DESC acqDesc{};
            acquiredTex->GetDesc(&acqDesc);

            if (acqDesc.Format != m_LastLoggedAcqFmt)
            {
                m_LastLoggedAcqFmt = acqDesc.Format;
                m_LastWhiteQueryMs = 0;
                RefreshOutputHdrState();
                OSM_LOG_INFO("HostCapture acquired frame format=%u (%ux%u, hdr=%d, sdrWhite=%.2fx)",
                             static_cast<unsigned>(acqDesc.Format), acqDesc.Width, acqDesc.Height,
                             m_OutputIsHdr ? 1 : 0, m_SdrWhiteScale);
            }

            const auto desktopModeRotation = (m_DuplicationDisplayMode.dmFields & DM_DISPLAYORIENTATION) &&
                m_DuplicationDisplayMode.dmDisplayOrientation <= DMDO_270
                ? static_cast<DXGI_MODE_ROTATION>(
                    m_DuplicationDisplayMode.dmDisplayOrientation + DXGI_MODE_ROTATION_IDENTITY)
                : DXGI_MODE_ROTATION_UNSPECIFIED;
            m_DuplicationRotation = monitorFrame ? DXGI_MODE_ROTATION_IDENTITY : ResolveDuplicationRotation(
                m_ReportedDuplicationRotation, m_OutputRotation, desktopModeRotation,
                acqDesc.Width, acqDesc.Height, static_cast<UINT>(m_Width), static_cast<UINT>(m_Height));
            if (m_DuplicationRotation == DXGI_MODE_ROTATION_UNSPECIFIED)
            {
                m_HasLastFrame = false;
                return captureGdi(true);
            }

            if (m_HdrReadbackQueuedUs != 0) return hasUsableCache() && copyCachedFrame(false);
            if (wantPq && IsHdrCaptureFormat(acqDesc.Format))
            {
                if (!CaptureHdrFrame(acquiredTex.Get(), acqDesc, wantYuv420, wantGpuFrame, captureCursor)) return false;
                m_ConsecutiveDuplFailures = 0;
                if (frameInfo.LastPresentTime.QuadPart != 0) ++m_DiagNewFrames;
                const bool hdrFrameReady = m_HdrReadbackQueuedUs == 0;
                return hasUsableCache() && copyCachedFrame(hdrFrameReady || newHdrFrame);
            }

            bool outputYuv420 = false;
            bool copied = false;
            m_HasTonemapSource = false;
            const bool rotated = m_DuplicationRotation >= DXGI_MODE_ROTATION_ROTATE90;
            const bool bgra = acqDesc.Format == DXGI_FORMAT_B8G8R8A8_UNORM;
            if (!wantPq && wantYuv420 && bgra && !rotated &&
                CaptureYuv420(acquiredTex.Get(), wantGpuFrame, captureCursor))
            {
                outputYuv420 = true;
                mapSucceeded = true;
            }
            else if ((bgra && rotated) || acqDesc.Format == DXGI_FORMAT_R16G16B16A16_FLOAT ||
                acqDesc.Format == DXGI_FORMAT_R10G10B10A2_UNORM)
            {
                if (!wantPq && wantYuv420)
                {
                    const bool direct = wantGpuFrame && !captureCursor &&
                        PrepareYuv420Conversion(m_Width, m_Height) && m_Yuv420.inputRtv;
                    auto* target = direct ? m_Yuv420.inputRtv.Get() : nullptr;
                    if (ConvertAcquiredTexture(acquiredTex.Get(), acqDesc, false, false, target))
                    {
                        m_HasTonemapSource = true;
                        auto* converted = direct ? m_Yuv420.input.Get() : m_TonemapRtTex.Get();
                        if (CaptureYuv420(converted, wantGpuFrame, captureCursor))
                        {
                            outputYuv420 = true;
                            mapSucceeded = true;
                        }
                    else if (!m_ReadbackTimedOut)
                        {
                            copied = StageRgbTexture(converted);
                        }
                    }
                }
                else
                {
                    copied = ConvertAcquiredTexture(acquiredTex.Get(), acqDesc, false);
                    m_HasTonemapSource = copied;
                }
            }
            else if (bgra && !m_ReadbackTimedOut)
            {
                copied = StageRgbTexture(acquiredTex.Get());
            }

            if (copied)
            {
                mapSucceeded = ReadStagingPixels(m_StagingTex.Get(), static_cast<size_t>(m_Width) * 4, m_Height);
            }
            if (mapSucceeded)
            {
                ++m_LastFrameRevision;
                if (m_Mirror && !outputYuv420 && !privacyActive() && !m_OnSecureDesktop.load(std::memory_order_relaxed))
                    m_Mirror->Present(m_Context.Get(), acquiredTex.Get(), m_DeviceName, m_LastFrameRevision);
                m_LastFrameIsHdr10Pq = false;
                m_LastFrameIsYuv420 = outputYuv420;
                m_LastFrameInGpu = outputYuv420 && wantGpuFrame;
                m_LastFrameWidth = outputYuv420 ? m_Yuv420Width : m_Width;
                m_LastFrameHeight = outputYuv420 ? m_Yuv420Height : m_Height;
                m_HasLastFrame = true;
            }
        }

        if (!mapSucceeded)
        {
            const auto failures = RecordDuplicationFailure();
            if (failures >= 3 || (m_ReadbackTimedOut && failures >= 2 && !privacyActive()))
            {
                const auto now = NowMillis();
                const unsigned retryMs = m_BoundReadback && m_ReadbackTimedOut &&
                    (!m_LastReadbackFallbackMs || now - m_LastReadbackFallbackMs > 10000) ? 750 : 5000;
                m_LastReadbackFallbackMs = now;
                OSM_LOG_WARN("DXGI frame readback failed %u times; falling back to GDI for %ums",
                             failures, retryMs);
                ReleaseD3DResources();
                m_GdiFallbackUntilMs = NowMillis() + retryMs;
                m_ConsecutiveDuplFailures = 0;
            }
            return captureGdi(true);
        }

        m_ConsecutiveDuplFailures = 0;
        m_GdiFallbackUntilMs = 0;
        ++m_DiagNewFrames;

        return copyCachedFrame(true);
    }

    void HostCapture::ReleaseGdiBitmap()
    {
        if (m_GdiBitmap) DeleteObject(m_GdiBitmap);
        m_GdiBitmap = nullptr;
        m_GdiBits = nullptr;
        m_GdiWidth = m_GdiHeight = 0;
    }

    bool HostCapture::EnsureGdiBitmap(HDC screen)
    {
        if (m_GdiBitmap && m_GdiWidth == m_Width && m_GdiHeight == m_Height) return true;
        ReleaseGdiBitmap();
        BITMAPINFO bmi{};
        bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
        bmi.bmiHeader.biWidth = m_Width;
        bmi.bmiHeader.biHeight = -m_Height;
        bmi.bmiHeader.biPlanes = 1;
        bmi.bmiHeader.biBitCount = 32;
        bmi.bmiHeader.biCompression = BI_RGB;
        m_GdiBitmap = CreateDIBSection(screen, &bmi, DIB_RGB_COLORS, &m_GdiBits, nullptr, 0);
        if (!m_GdiBitmap || !m_GdiBits)
        {
            ReleaseGdiBitmap();
            return false;
        }
        m_GdiWidth = m_Width;
        m_GdiHeight = m_Height;
        return true;
    }

    bool HostCapture::CaptureViaGdi(CapturedFrame& outFrame, bool captureCursor, bool requireSecure)
    {
        HostVideoProgress::Scope step(m_Progress, requireSecure ? "secure-gdi" : "gdi-capture");
        const auto previousDesktop = m_CaptureDesk;
        const auto previousRevision = outFrame.pixelRevision;
        outFrame.pixelRevision = 0;
        outFrame.width = m_Width;
        outFrame.height = m_Height;
        outFrame.stride = m_Width * 4;
        outFrame.isHdr10Pq = false;
        outFrame.isYuv420 = false;
        // SyncThreadDesktopToInput already attached this thread to the desktop that currently owns
        // the user's input. Only the normal-desktop path needs to prove it is *not* on a secure
        // desktop; the secure path must not insist on the desktop being named "Winlogon", because
        // Windows renames/moves input during the lock and logon transitions (issue #39).
        if (!HostSystemAgent::SyncThreadDesktopToInput(&m_CaptureDesk) ||
            (!requireSecure && HostSystemAgent::IsInputDesktopSecure())) return false;
        if (previousDesktop != m_CaptureDesk) ReleaseGdiBitmap();
        const bool compare = !requireSecure && m_GdiBitmap && m_GdiWidth == m_Width && m_GdiHeight == m_Height &&
            previousRevision == 0;
        HDC hScreen = GetDC(nullptr);
        if (!hScreen) return false;

        HDC hMem = CreateCompatibleDC(hScreen);
        if (!hMem)
        {
            ReleaseDC(nullptr, hScreen);
            return false;
        }

        if (!EnsureGdiBitmap(hScreen))
        {
            DeleteDC(hMem);
            ReleaseDC(nullptr, hScreen);
            return false;
        }

        m_Progress.Set("gdi-bitblt");
        HGDIOBJ oldObj = SelectObject(hMem, m_GdiBitmap);
        if (!oldObj || oldObj == HGDI_ERROR ||
            !BitBlt(hMem, 0, 0, m_Width, m_Height, hScreen, m_DesktopRect.left, m_DesktopRect.top,
                    SRCCOPY | CAPTUREBLT))
        {
            DeleteDC(hMem);
            ReleaseDC(nullptr, hScreen);
            ReleaseGdiBitmap();
            return false;
        }

        if (captureCursor)
        {
            CURSORINFO ci{};
            ci.cbSize = sizeof(ci);
            if (GetCursorInfo(&ci) && (ci.flags & CURSOR_SHOWING) && !(ci.flags & CURSOR_SUPPRESSED) && ci.hCursor)
            {
                int hotX = 0, hotY = 0, curW = 0, curH = 0;
                if (QueryGdiCursorMetrics(ci.hCursor, hotX, hotY, curW, curH))
                {
                    int drawX = ci.ptScreenPos.x - m_DesktopRect.left - hotX;
                    int drawY = ci.ptScreenPos.y - m_DesktopRect.top - hotY;
                    const UINT aniStep = ResolveGdiAniStep(ci.hCursor, curW, curH, NowMillis());
                    DrawIconEx(hMem, drawX, drawY, ci.hCursor, 0, 0, aniStep, nullptr, DI_NORMAL);
                }
            }
        }

        m_Progress.Set("gdi-flush");
        const bool ready = GdiFlush() != FALSE;
        SelectObject(hMem, oldObj);
        DeleteDC(hMem);
        ReleaseDC(nullptr, hScreen);
        if (!ready)
        {
            ReleaseGdiBitmap();
            return false;
        }
        const size_t totalBytes = static_cast<size_t>(m_Width) * static_cast<size_t>(m_Height) * 4;
        outFrame.updated = !compare || outFrame.pixels.size() != totalBytes ||
            std::memcmp(outFrame.pixels.data(), m_GdiBits, totalBytes) != 0;
        if (outFrame.updated)
        {
            outFrame.pixels.resize(totalBytes);
            memcpy(outFrame.pixels.data(), m_GdiBits, totalBytes);
        }
        return true;
    }

    bool HostCapture::CaptureSecureDesktop(CapturedFrame& outFrame, bool captureCursor)
    {
        const uint64_t nowMs = NowMillis();
        if (nowMs - m_LastSecureCheckMs >= 250)
        {
            m_LastSecureCheckMs = nowMs;
            const bool locked = HostSystemAgent::IsSessionLocked();
            const bool secureDesktop = HostSystemAgent::IsInputDesktopSecure();
            bool secure = secureDesktop || locked;

            // Leaving secure capture means switching back to DXGI duplication. Do that only once
            // the "normal desktop" signal has been stable for a while: a locked/logon session
            // briefly reports a Default input desktop, and duplicating that desktop yields an
            // all-black picture while the logon UI is still on screen (issue #39).
            constexpr uint64_t kNormalDesktopConfirmMs = 1800;
            if (!secure && m_OnSecureDesktop)
            {
                if (m_NormalDesktopSinceMs == 0)
                {
                    m_NormalDesktopSinceMs = nowMs;
                }
                if (nowMs - m_NormalDesktopSinceMs < kNormalDesktopConfirmMs)
                {
                    secure = true;
                }
            }
            else
            {
                m_NormalDesktopSinceMs = 0;
            }

            if (secure != m_OnSecureDesktop)
            {
                m_HasLastFrame = false;
                m_SecureFrame.clear();
                m_LastSecureFrameMs = 0;
                m_SecureCaptureFailureLogged = false;
                m_SecureCaptureAttempts = 0;
                ReleaseCursorScratch();
                ReleaseGdiBitmap();
                m_MissingFrameSinceMs = m_NextFrameRetryMs = 0;
                m_FrameRetries = 0;
                m_MonitorCapture.Stop();
                if (secure)
                {
                    m_SecureEnteredMs = nowMs;
                    RefreshMonitorBoundsForGdi();
                }
                else
                {
                    // Desktop Duplication and cached frames belong to the previous desktop.
                    if (HostSystemAgent::SyncThreadDesktopToInput(&m_CaptureDesk)) InitDuplication();
                    else ReleaseD3DResources();
                    m_LastDuplRetryMs = nowMs;
                    m_GdiFallbackUntilMs = 0;
                }
                m_OnSecureDesktop = secure;
                OSM_LOG_INFO("Host capture switched to %s desktop (sessionLocked=%d secureDesktop=%d)",
                             secure ? "secure" : "normal", locked ? 1 : 0, secureDesktop ? 1 : 0);
            }
        }
        if (!m_OnSecureDesktop) return false;

        // The secure desktop changes slowly; capture at ~15 fps to limit copies and pipe traffic.
        // While nothing has been captured yet, retry faster so a transient agent hiccup does not
        // leave the controller staring at a frozen frame for seconds.
        const bool haveFrame = !m_SecureFrame.empty();
        const uint64_t minIntervalMs = haveFrame ? 66 : 120;
        const bool fresh = m_LastSecureFrameMs == 0 || nowMs - m_LastSecureFrameMs >= minIntervalMs;
        if (fresh)
        {
            m_LastSecureFrameMs = nowMs;
            if (!haveFrame) RefreshMonitorBoundsForGdi();
            static const bool s_RunningAsSystem = DriverSetupHelper::IsRunningAsSystem();
            bool captured;
            if (s_RunningAsSystem)
            {
                captured = CaptureViaGdi(outFrame, captureCursor, true);
                if (captured) m_SecureFrame.swap(outFrame.pixels);
            }
            else
            {
                captured = m_SecureCapture.Capture(m_DesktopRect, captureCursor, m_SecureFrame);
            }
            ++m_SecureCaptureAttempts;
            if (!captured)
            {
                m_SecureFrame.clear();
                if (!m_SecureCaptureFailureLogged && m_SecureCaptureAttempts >= 8)
                {
                    m_SecureCaptureFailureLogged = true;
                    OSM_LOG_WARN("Host secure desktop has no frame from the capture path (%s, %u attempts)",
                                 s_RunningAsSystem ? "local SYSTEM" : "SYSTEM input agent", m_SecureCaptureAttempts);
                }
                else if (m_SecureEnteredMs != 0 && m_SecureCaptureAttempts % 60 == 0 &&
                         nowMs - m_SecureEnteredMs >= 5000)
                {
                    OSM_LOG_WARN("Secure desktop capture still failing after %llu ms (%u attempts); "
                                 "check the Osmium system input agent",
                                 static_cast<unsigned long long>(nowMs - m_SecureEnteredMs), m_SecureCaptureAttempts);
                }
                return false;
            }
            if (m_SecureCaptureFailureLogged)
            {
                m_SecureCaptureFailureLogged = false;
                OSM_LOG_INFO("Host secure desktop capture recovered after %u attempts", m_SecureCaptureAttempts);
            }
        }
        if (m_SecureFrame.empty()) return false;
        outFrame.pixels = m_SecureFrame;
        outFrame.width = m_Width;
        outFrame.height = m_Height;
        outFrame.stride = m_Width * 4;
        outFrame.pixelRevision = 0;
        outFrame.updated = fresh;
        return true;
    }

    void HostCapture::OverlayCursor(CapturedFrame& frame, CursorOverlay& overlay)
    {
        auto pqToSrgbChan = [](double v) -> uint8_t
        {
            double c = std::clamp(v, 0.0, 1.0);
            double s = (c <= 0.0031308) ? (12.92 * c) : (1.055 * std::pow(c, 1.0 / 2.4) - 0.055);
            return static_cast<uint8_t>(std::clamp(std::lround(s * 255.0), 0L, 255L));
        };
        auto srgbToLin = [](uint8_t b) -> double
        {
            double s = static_cast<double>(b) / 255.0;
            return (s <= 0.04045) ? (s / 12.92) : std::pow((s + 0.055) / 1.055, 2.4);
        };
        auto nitsToPq10 = [](double nits) -> uint32_t
        {
            constexpr double m1 = 0.1593017578125;
            constexpr double m2 = 78.84375;
            constexpr double c1 = 0.8359375;
            constexpr double c2 = 18.8515625;
            constexpr double c3 = 18.6875;
            double L = std::clamp(nits / 10000.0, 0.0, 1.0);
            if (L <= 1e-9) return 0U;
            double Lm1 = std::pow(L, m1);
            double pq = std::pow(std::clamp((c1 + c2 * Lm1) / (1.0 + c3 * Lm1), 0.0, 1.0), m2);
            return static_cast<uint32_t>(std::clamp(std::lround(pq * 1023.0), 0L, 1023L));
        };
        auto pq10ToNits = [](uint32_t code) -> double
        {
            constexpr double m1 = 0.1593017578125;
            constexpr double m2 = 78.84375;
            constexpr double c1 = 0.8359375;
            constexpr double c2 = 18.8515625;
            constexpr double c3 = 18.6875;
            double pq = static_cast<double>(code & 0x3FFU) / 1023.0;
            if (pq <= 1e-6) return 0.0;
            double p = std::pow(pq, 1.0 / m2);
            double num = std::max(0.0, p - c1);
            double den = std::max(1e-6, c2 - c3 * p);
            return 10000.0 * std::pow(num / den, 1.0 / m1);
        };

        // Fast path when DXGI Desktop Duplication provides native pointer shape
        // (supports .ani frames and Accessibility oversized cursors in HDR / BGRA modes too).
        if (m_DxgiPointerSeen && (!m_DxgiPointerVisible || m_DxgiPointerHasShape))
        {
            if (!m_DxgiPointerVisible || !m_DxgiPointerHasShape) return;
            const int drawX = m_DxgiPointerX;
            const int drawY = m_DxgiPointerY;
            const int curW = m_DxgiPointerW;
            const int curH = m_DxgiPointerH;
            overlay = {drawX, drawY, m_DxgiPointerHandle, m_DxgiPointerShapeGen};
            const double whiteNits = std::max(1.0f, m_SdrWhiteScale) * 80.0;

            auto blendChan = [](uint8_t dst, uint8_t b, uint8_t w) -> uint8_t
            {
                const int val = static_cast<int>(b) +
                    (static_cast<int>(dst) * (static_cast<int>(w) - static_cast<int>(b)) + 127) / 255;
                return static_cast<uint8_t>(std::clamp(val, 0, 255));
            };

            for (int y = 0; y < curH; ++y)
            {
                const int sy = drawY + y;
                if (sy < 0 || sy >= frame.height) continue;
                for (int x = 0; x < curW; ++x)
                {
                    const int sx = drawX + x;
                    if (sx < 0 || sx >= frame.width) continue;
                    const size_t idx = static_cast<size_t>(y) * curW + x;
                    const uint32_t bp = m_DxgiPointerBlack[idx];
                    const uint32_t wp = m_DxgiPointerWhite[idx];
                    if (bp == 0xFF000000U && wp == 0xFFFFFFFFU) continue; // Fully transparent pixel

                    uint8_t* dst = frame.pixels.data() + (static_cast<size_t>(sy) * frame.stride) +
                        static_cast<size_t>(sx) * 4;
                    const uint8_t bb = static_cast<uint8_t>(bp & 0xFFU);
                    const uint8_t bg = static_cast<uint8_t>((bp >> 8) & 0xFFU);
                    const uint8_t br = static_cast<uint8_t>((bp >> 16) & 0xFFU);
                    const uint8_t wb = static_cast<uint8_t>(wp & 0xFFU);
                    const uint8_t wg = static_cast<uint8_t>((wp >> 8) & 0xFFU);
                    const uint8_t wr = static_cast<uint8_t>((wp >> 16) & 0xFFU);

                    if (frame.isHdr10Pq)
                    {
                        uint32_t packed = *reinterpret_cast<const uint32_t*>(dst);
                        double r20 = pq10ToNits(packed) / whiteNits;
                        double g20 = pq10ToNits(packed >> 10) / whiteNits;
                        double b20 = pq10ToNits(packed >> 20) / whiteNits;
                        double r709 = 1.660491 * r20 - 0.587641 * g20 - 0.072850 * b20;
                        double g709 = -0.124550 * r20 + 1.132900 * g20 - 0.008349 * b20;
                        double b709 = -0.018151 * r20 - 0.100579 * g20 + 1.118730 * b20;
                        const uint8_t ob = blendChan(pqToSrgbChan(b709), bb, wb);
                        const uint8_t og = blendChan(pqToSrgbChan(g709), bg, wg);
                        const uint8_t or_ = blendChan(pqToSrgbChan(r709), br, wr);
                        double nr709 = srgbToLin(or_) * whiteNits;
                        double ng709 = srgbToLin(og) * whiteNits;
                        double nb709 = srgbToLin(ob) * whiteNits;
                        double nr20 = 0.6274040 * nr709 + 0.3292830 * ng709 + 0.0433130 * nb709;
                        double ng20 = 0.0690970 * nr709 + 0.9195400 * ng709 + 0.0113620 * nb709;
                        double nb20 = 0.0163916 * nr709 + 0.0880132 * ng709 + 0.8955950 * nb709;
                        *reinterpret_cast<uint32_t*>(dst) =
                            0xC0000000U | nitsToPq10(nr20) | (nitsToPq10(ng20) << 10) | (nitsToPq10(nb20) << 20);
                    }
                    else
                    {
                        dst[0] = blendChan(dst[0], bb, wb);
                        dst[1] = blendChan(dst[1], bg, wg);
                        dst[2] = blendChan(dst[2], br, wr);
                        dst[3] = 0xFF;
                    }
                }
            }
            return;
        }

        CURSORINFO ci{};
        ci.cbSize = sizeof(ci);
        if (!GetCursorInfo(&ci) || !(ci.flags & CURSOR_SHOWING) || (ci.flags & CURSOR_SUPPRESSED) || !ci.hCursor) return;

        int cx = ci.ptScreenPos.x - m_DesktopRect.left;
        int cy = ci.ptScreenPos.y - m_DesktopRect.top;
        if (cx < -kMaxCursorBoxSize || cy < -kMaxCursorBoxSize ||
            cx >= frame.width + kMaxCursorBoxSize || cy >= frame.height + kMaxCursorBoxSize)
            return;

        int hotX = 0, hotY = 0, curW = 0, curH = 0;
        if (!QueryGdiCursorMetrics(ci.hCursor, hotX, hotY, curW, curH)) return;

        int drawX = cx - hotX;
        int drawY = cy - hotY;

        if (!EnsureCursorScratch(std::max(curW, curH))) return;
        const UINT aniStep = ResolveGdiAniStep(ci.hCursor, curW, curH, NowMillis());
        overlay = {drawX, drawY, ci.hCursor, aniStep};
        HDC hMem = m_CursorBlackDc;
        uint32_t* pixels = m_CursorBlackBits;
        const int stride = m_CursorScratchSize;
        {
            std::vector<uint32_t> beforePatch;
            if (frame.isHdr10Pq)
            {
                beforePatch.assign(static_cast<size_t>(curW) * static_cast<size_t>(curH), 0U);
            }

            const double whiteNits = std::max(1.0f, m_SdrWhiteScale) * 80.0;

            for (int y = 0; y < curH; ++y)
            {
                int sy = drawY + y;
                if (sy < 0 || sy >= frame.height) continue;
                for (int x = 0; x < curW; ++x)
                {
                    int sx = drawX + x;
                    if (sx < 0 || sx >= frame.width) continue;
                    const uint8_t* src = frame.pixels.data() + (static_cast<size_t>(sy) * frame.stride) + static_cast<
                        size_t>(sx) * 4;
                    if (frame.isHdr10Pq)
                    {
                        uint32_t packed = *reinterpret_cast<const uint32_t*>(src);
                        double r20 = pq10ToNits(packed) / whiteNits;
                        double g20 = pq10ToNits(packed >> 10) / whiteNits;
                        double b20 = pq10ToNits(packed >> 20) / whiteNits;
                        double r709 = 1.660491 * r20 - 0.587641 * g20 - 0.072850 * b20;
                        double g709 = -0.124550 * r20 + 1.132900 * g20 - 0.008349 * b20;
                        double b709 = -0.018151 * r20 - 0.100579 * g20 + 1.118730 * b20;
                        uint8_t rb = pqToSrgbChan(r709);
                        uint8_t gb = pqToSrgbChan(g709);
                        uint8_t bb = pqToSrgbChan(b709);
                        uint32_t bg = uint32_t(bb) | (uint32_t(gb) << 8) | (uint32_t(rb) << 16) | 0xFF000000U;
                        pixels[y * stride + x] = bg;
                        beforePatch[static_cast<size_t>(y) * curW + x] = bg;
                    }
                    else
                    {
                        uint32_t bg = uint32_t(src[0]) | (uint32_t(src[1]) << 8) | (uint32_t(src[2]) << 16) |
                            0xFF000000U;
                        pixels[y * stride + x] = bg;
                    }
                }
            }

            DrawIconEx(hMem, 0, 0, ci.hCursor, 0, 0, aniStep, nullptr, DI_NORMAL);
            GdiFlush();

            for (int y = 0; y < curH; ++y)
            {
                int sy = drawY + y;
                if (sy < 0 || sy >= frame.height) continue;
                for (int x = 0; x < curW; ++x)
                {
                    int sx = drawX + x;
                    if (sx < 0 || sx >= frame.width) continue;
                    uint32_t px = pixels[y * stride + x];
                    uint8_t* dst = frame.pixels.data() + (static_cast<size_t>(sy) * frame.stride) + static_cast<size_t>(
                        sx) * 4;
                    if (frame.isHdr10Pq)
                    {
                        if (px == beforePatch[static_cast<size_t>(y) * curW + x]) continue;
                        double r709 = srgbToLin(static_cast<uint8_t>((px >> 16) & 0xFF)) * whiteNits;
                        double g709 = srgbToLin(static_cast<uint8_t>((px >> 8) & 0xFF)) * whiteNits;
                        double b709 = srgbToLin(static_cast<uint8_t>(px & 0xFF)) * whiteNits;
                        double r20 = 0.6274040 * r709 + 0.3292830 * g709 + 0.0433130 * b709;
                        double g20 = 0.0690970 * r709 + 0.9195400 * g709 + 0.0113620 * b709;
                        double b20 = 0.0163916 * r709 + 0.0880132 * g709 + 0.8955950 * b709;
                        uint32_t packed = 0xC0000000U | nitsToPq10(r20) | (nitsToPq10(g20) << 10) | (nitsToPq10(b20) <<
                            20);
                        *reinterpret_cast<uint32_t*>(dst) = packed;
                    }
                    else
                    {
                        dst[0] = static_cast<uint8_t>(px & 0xFF);
                        dst[1] = static_cast<uint8_t>((px >> 8) & 0xFF);
                        dst[2] = static_cast<uint8_t>((px >> 16) & 0xFF);
                        dst[3] = 0xFF;
                    }
                }
            }
        }
    }
}
