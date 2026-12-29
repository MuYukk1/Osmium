#pragma once

#include "OsmiumCommon.h"
#include "HostSystemAgent.h"
#include "HostVideoProgress.h"
#include "HostMonitorCapture.h"
#include <d3d11_1.h>
#include <dxgi1_6.h>
#include <wrl/client.h>
#include <algorithm>
#include <atomic>
#include <array>
#include <memory>
#include <span>
#include <string>
#include <thread>
#include <vector>

namespace osmium
{
    class HostDisplayMirror;

    struct CapturedFrame
    {
        std::vector<uint8_t> pixels;
        Microsoft::WRL::ComPtr<ID3D11Texture2D> yuv420Texture;
        int width = 0;
        int height = 0;
        int stride = 0;
        uint64_t captureTimeUs = 0;
        uint64_t prefetchedUs = 0;

        uint64_t pixelRevision = 0;
        bool updated = false;
        bool isHdr10Pq = false;
        bool isYuv420 = false;
    };

    struct CapturedCursorShape
    {
        DXGI_OUTDUPL_POINTER_SHAPE_INFO info{};
        std::span<const uint8_t> pixels;
        uint64_t generation = 0;
    };

    class HostCapture
    {
    public:
        HostCapture() = default;
        ~HostCapture();

        static std::vector<OsmiumDisplayInfo> EnumerateDisplays(std::vector<std::wstring>* gdiNames = nullptr);
        static bool GetDesktopPairBounds(const std::vector<OsmiumDisplayInfo>& displays, RECT& bounds);

        bool Initialize(int displayIndex, bool captureCursor, const std::wstring& targetDeviceName = L"");
        bool InitializeDesktopPair(int displayIndex);
        // Join before using the capture again. Encoder setup only needs GetDevice().
        std::jthread BeginInitialGdiFrame(const std::atomic<bool>& privacyActive);
        void Shutdown();
        bool IsDesktopPair() const { return m_DesktopPair[0] != nullptr; }
        bool IsDesktopPairValid() const { return IsDesktopPair() && m_DesktopPairValid; }

        void SetCaptureCursor(bool captureCursor) { m_CaptureCursor.store(captureCursor, std::memory_order_relaxed); }

        void SetYuv420OutputSize(int width, int height, DXGI_FORMAT format, ID3D11Device* encoderDevice,
                                 bool boundReadback)
        {
            if (m_LastFrameIsYuv420 && (m_Yuv420Width != width || m_Yuv420Height != height ||
                m_Yuv420Format != format || (m_LastFrameInGpu && encoderDevice != m_Device.Get())))
            {
                m_HasLastFrame = false;
                m_TimeoutsSinceFrame = 0;
            }
            m_Yuv420Width = width;
            m_Yuv420Height = height;
            m_Yuv420Format = format;
            m_EncoderDevice = encoderDevice;
            m_BoundReadback = boundReadback;
        }

        ID3D11Device* GetDevice() const { return m_Device.Get(); }
        uint64_t DuplicationGeneration() const { return m_DuplicationGeneration; }
        bool HasDuplicationFrame() const { return m_Duplication && m_HasLastFrame && !OnSecureDesktop(); }
        bool WaitingForDesktop() const
        {
            return !IsDesktopPair() && !OnSecureDesktop() && (!m_Duplication ||
                (m_MissingFrameSinceMs && (m_EncoderDevice != m_Device.Get() ||
                    NowMillis() - m_MissingFrameSinceMs >= 250)));
        }
        HostVideoProgress::Sample Progress(uint64_t nowMs) const { return m_Progress.Read(nowMs); }
        void ReleaseDuplicationFrame();
        void SetMirror(HostDisplayMirror* mirror) { m_Mirror = mirror; }
        void PresentMirror(uint64_t deadlineUs);
        bool CaptureNextFrame(CapturedFrame& outFrame, int initialWaitMs, bool preferPqHdr = false,
                              const std::atomic<bool>* privacyScreenActive = nullptr, int cachedFrameWaitMs = -1,
                              uint64_t pairDeadlineMs = 0);
        CapturedCursorShape GetCursorShape(HCURSOR cursor) const;
        bool OnSecureDesktop() const { return m_OnSecureDesktop.load(std::memory_order_relaxed); }
        bool HasDesktopDuplication() const
        {
            return m_Duplication != nullptr || (IsDesktopPair() &&
                m_DesktopPair[0]->HasDesktopDuplication() && m_DesktopPair[1]->HasDesktopDuplication());
        }
        void RefreshOutputHdrState();
        bool RefreshOutputRefreshRate();

        int GetDisplayIndex() const { return m_DisplayIndex; }
        int GetWidth() const { return m_Width; }
        int GetHeight() const { return m_Height; }
        int GetRefreshRate() const { return m_RefreshRateHz; }
        void GetDesktopPairReferenceSize(int& width, int& height) const
        {
            if (!IsDesktopPair())
            {
                width = m_Width;
                height = m_Height;
                return;
            }
            width = std::max(m_DesktopPair[0]->GetWidth(), m_DesktopPair[1]->GetWidth());
            height = std::max(m_DesktopPair[0]->GetHeight(), m_DesktopPair[1]->GetHeight());
        }
        RECT GetDesktopRect() const { return m_DesktopRect; }
        bool IsOutputHdr() const { return m_OutputIsHdr && !m_OnSecureDesktop.load(std::memory_order_relaxed); }
        float GetSdrWhiteScale() const { return m_SdrWhiteScale; }

    private:
        static constexpr int kMinCursorBoxSize = 64;
        static constexpr int kMaxCursorBoxSize = 512;

        bool InitDuplication(bool legacy = false);
        bool OpenDuplication(IDXGIOutput* output, bool legacy);
        bool RestoreDuplication();
        uint32_t RecordDuplicationFailure();
        void ReleaseD3DResources();
        bool EnsureCursorScratch(int minSize);
        void ReleaseCursorScratch();
        bool QueryGdiCursorMetrics(HCURSOR hCursor, int& outHotX, int& outHotY, int& outW, int& outH) const;
        UINT ResolveGdiAniStep(HCURSOR hCursor, int curW, int curH, uint64_t nowMs);
        void UpdateDxgiPointer(const DXGI_OUTDUPL_FRAME_INFO& frameInfo);
        bool EnsureGpuCursorPipeline();
        bool EnsureGpuCursorTextures(int minWidth, int minHeight);
        bool DrawGpuCursorOntoInput(bool freshFrame, bool& outChanged);
        bool RefreshCachedYuv420Cursor(bool keepOnGpu, bool captureCursor);
        bool RefreshMonitorBoundsForGdi();
        bool EnsureGdiBitmap(HDC screen);
        void ReleaseGdiBitmap();
        bool CaptureViaGdi(CapturedFrame& outFrame, bool captureCursor, bool requireSecure = false);
        bool CaptureSecureDesktop(CapturedFrame& outFrame, bool captureCursor);
        struct CursorOverlay
        {
            int x = 0;
            int y = 0;
            HCURSOR handle = nullptr;
            uint64_t shape = 0;
            bool operator==(const CursorOverlay&) const = default;
        };
        void OverlayCursor(CapturedFrame& frame, CursorOverlay& overlay);
        CursorOverlay m_LastOverlay;
        bool EnsureHdrTonemapPipeline(UINT width, UINT height, DXGI_FORMAT srcFmt, DXGI_FORMAT dstFmt);
        bool IsHdrCaptureFormat(DXGI_FORMAT format) const;
        bool ConvertAcquiredTexture(ID3D11Texture2D* srcTex, const D3D11_TEXTURE2D_DESC& srcDesc, bool outputPqHdr,
                                    bool copyToStaging = true, ID3D11RenderTargetView* target = nullptr);
        bool StageRgbTexture(ID3D11Texture2D* source);
        bool CaptureHdrFrame(ID3D11Texture2D* source, const D3D11_TEXTURE2D_DESC& desc,
                             bool wantYuv420, bool keepOnGpu, bool captureCursor);
        HRESULT ReadPendingHdrFrame();
        bool PrepareYuv420Conversion(int sourceWidth, int sourceHeight);
        bool PrepareP010Conversion();
        bool BlitYuv420();
        bool CaptureYuv420(ID3D11Texture2D* source, bool keepOnGpu, bool captureCursor);
        bool FlushPendingYuv420Readback();
        bool ReadStagingPixels(ID3D11Texture2D* texture, size_t rowBytes, size_t rows);
        HRESULT MapStagingPixels(ID3D11Texture2D* texture, size_t rowBytes, size_t rows, UINT flags);
        void QueryOutputHdrStateAndWhite(const wchar_t* gdiDeviceName, DXGI_COLOR_SPACE_TYPE dxgiColorSpace,
                                         bool& outIsHdr, float& outSdrScale) const;
        bool CaptureDesktopPair(CapturedFrame& outFrame, int waitMs, const std::atomic<bool>* privacyScreenActive);

        int m_DisplayIndex = 0;
        std::array<std::unique_ptr<HostCapture>, 2> m_DesktopPair;
        std::array<RECT, 2> m_DesktopPairRects{};
        std::array<CapturedFrame, 2> m_DesktopPairFrames{};
        bool m_DesktopPairValid = false;
        bool m_DesktopPairDirty = false;
        uint64_t m_LastCompleteDesktopPairMs = 0;
        std::wstring m_TargetDeviceName;
        std::atomic<bool> m_CaptureCursor{true};
        int m_Width = 1920;
        int m_Height = 1080;
        int m_RefreshRateHz = 0;
        RECT m_DesktopRect{0, 0, 1920, 1080};
        DXGI_MODE_ROTATION m_DuplicationRotation = DXGI_MODE_ROTATION_IDENTITY;
        DXGI_MODE_ROTATION m_ReportedDuplicationRotation = DXGI_MODE_ROTATION_UNSPECIFIED;
        DXGI_MODE_ROTATION m_OutputRotation = DXGI_MODE_ROTATION_UNSPECIFIED;
        DEVMODEW m_DuplicationDisplayMode{};
        uint64_t m_LastDisplayModeCheckMs = 0;
        std::wstring m_DeviceName;
        HostDisplayMirror* m_Mirror = nullptr;
        bool m_OutputIsHdr = false;
        DXGI_COLOR_SPACE_TYPE m_OutputColorSpace = DXGI_COLOR_SPACE_RGB_FULL_G22_NONE_P709;
        float m_SdrWhiteScale = 1.0f;
        uint64_t m_LastWhiteQueryMs = 0;
        uint64_t m_LastDuplRetryMs = 0;
        bool m_DuplicationUnsupported = false;
        HostVideoProgress m_Progress;
        uint64_t m_DuplicationGeneration = 0;
        uint64_t m_LastDuplFailureMs = 0;
        uint64_t m_LastReadbackFallbackMs = 0;
        uint64_t m_MissingFrameSinceMs = 0;
        uint64_t m_NextFrameRetryMs = 0;
        uint32_t m_FrameRetries = 0;
        HostMonitorCapture m_MonitorCapture;
        uint64_t m_NextMonitorCaptureMs = 0;
        bool m_ReadbackTimedOut = false;
        uint64_t m_GdiFallbackUntilMs = 0;
        struct InitialGdiFrame
        {
            CapturedFrame frame;
            std::wstring device;
            RECT bounds{};
            bool cursor = false;
        };
        std::unique_ptr<InitialGdiFrame> m_InitialGdi;
        HBITMAP m_GdiBitmap = nullptr;
        void* m_GdiBits = nullptr;
        int m_GdiWidth = 0;
        int m_GdiHeight = 0;
        uint64_t m_LastDxgiFrameOrGdiProbeMs = 0;
        uint32_t m_InitialHdrTimeouts = 0;
        uint32_t m_ConsecutiveDuplFailures = 0;

        uint32_t m_TimeoutsSinceFrame = 0;

        uint32_t m_DiagCalls = 0;
        uint32_t m_DiagTimeouts = 0;
        uint32_t m_DiagPointerOnly = 0;
        uint32_t m_DiagNewFrames = 0;
        uint32_t m_DiagCachedFrames = 0;
        uint32_t m_DiagGdiFrames = 0;
        uint32_t m_DiagGdiErrors = 0;
        uint64_t m_DiagGdiUs = 0;
        uint64_t m_DiagMaxGdiUs = 0;
        uint64_t m_DiagDesktopUpdates = 0;
        uint64_t m_DiagMergedUpdates = 0;
        uint64_t m_DiagAcquireUs = 0;
        uint64_t m_DiagMaxAcquireUs = 0;
        uint64_t m_DiagLastLogMs = 0;
        int m_DiagLastWaitMs = 0;
        DXGI_FORMAT m_LastLoggedAcqFmt = DXGI_FORMAT_UNKNOWN;

        AgentSecureDesktopCapture m_SecureCapture;
        HDESK m_CaptureDesk = nullptr;
        bool m_SecureCaptureFailureLogged = false;
        std::vector<uint8_t> m_SecureFrame;
        std::atomic<bool> m_OnSecureDesktop{false};
        uint64_t m_LastSecureCheckMs = 0;
        uint64_t m_LastSecureFrameMs = 0;
        // The desktop the input is currently on flips between "Winlogon" and "Default" while the
        // user signs in/out; require the "normal desktop" signal to persist before leaving secure
        // capture, otherwise one noisy sample drops the host onto an empty Default desktop (black
        // picture) while the logon UI is still on screen.
        uint64_t m_NormalDesktopSinceMs = 0;
        uint64_t m_SecureEnteredMs = 0;
        uint32_t m_SecureCaptureAttempts = 0;

        Microsoft::WRL::ComPtr<ID3D11Device> m_Device;
        Microsoft::WRL::ComPtr<ID3D11DeviceContext> m_Context;
        Microsoft::WRL::ComPtr<IDXGIOutput6> m_CaptureOutput;
        Microsoft::WRL::ComPtr<IDXGIOutputDuplication> m_Duplication;
        bool m_DuplicationOpenedForHdr = false;
        bool m_DuplicationFrameHeld = false;
        HRESULT m_ReleaseFrameResult = S_OK;
        Microsoft::WRL::ComPtr<ID3D11Texture2D> m_StagingTex;
        uint64_t m_HdrReadbackQueuedUs = 0;

        Microsoft::WRL::ComPtr<ID3D11Texture2D> m_SrcCopyTex;
        DXGI_FORMAT m_SrcCopyFmt = DXGI_FORMAT_UNKNOWN;
        UINT m_SrcCopyW = 0;
        UINT m_SrcCopyH = 0;
        Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> m_SrcCopySrv;
        bool m_HasTonemapSource = false;
        Microsoft::WRL::ComPtr<ID3D11Texture2D> m_TonemapRtTex;
        DXGI_FORMAT m_TonemapFmt = DXGI_FORMAT_UNKNOWN;
        UINT m_TonemapW = 0;
        UINT m_TonemapH = 0;
        Microsoft::WRL::ComPtr<ID3D11RenderTargetView> m_TonemapRtv;
        Microsoft::WRL::ComPtr<ID3D11VertexShader> m_TonemapVs;
        Microsoft::WRL::ComPtr<ID3D11PixelShader> m_TonemapPs;
        Microsoft::WRL::ComPtr<ID3D11Buffer> m_TonemapCb;

        int m_Yuv420Width = 0;
        int m_Yuv420Height = 0;
        DXGI_FORMAT m_Yuv420Format = DXGI_FORMAT_UNKNOWN;
        ID3D11Device* m_EncoderDevice = nullptr;
        bool m_BoundReadback = false;

        struct Yuv420Conversion
        {
            int sourceWidth = 0;
            int sourceHeight = 0;
            int outputWidth = 0;
            int outputHeight = 0;
            DXGI_FORMAT outputFormat = DXGI_FORMAT_UNKNOWN;
            bool ready = false;
            bool gpuCursorSupported = false;
            bool hasCleanInput = false;
            bool hasDrawnCursor = false;
            int lastCursorX = 0;
            int lastCursorY = 0;
            int lastBoxLeft = 0;
            int lastBoxTop = 0;
            int lastBoxRight = 0;
            int lastBoxBottom = 0;
            int cursorTexWidth = 0;
            int cursorTexHeight = 0;
            int activeCursorW = 0;
            int activeCursorH = 0;
            bool uploadedFromDxgi = false;
            uint64_t uploadedDxgiShapeGen = 0;
            HCURSOR uploadedCursorHandle = nullptr;
            uint64_t uploadedCursorMs = 0;
            int uploadedHotX = 0;
            int uploadedHotY = 0;
            int uploadedGdiW = 0;
            int uploadedGdiH = 0;
            Microsoft::WRL::ComPtr<ID3D11VideoContext1> context;
            Microsoft::WRL::ComPtr<ID3D11VideoProcessor> processor;
            Microsoft::WRL::ComPtr<ID3D11VideoProcessorInputView> inputView;
            Microsoft::WRL::ComPtr<ID3D11VideoProcessorOutputView> outputView;
            Microsoft::WRL::ComPtr<ID3D11Texture2D> input;
            Microsoft::WRL::ComPtr<ID3D11RenderTargetView> inputRtv;
            Microsoft::WRL::ComPtr<ID3D11Texture2D> cleanInput;
            Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> cleanInputSrv;
            Microsoft::WRL::ComPtr<ID3D11Texture2D> cursorBlackTex;
            Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> cursorBlackSrv;
            Microsoft::WRL::ComPtr<ID3D11Texture2D> cursorWhiteTex;
            Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> cursorWhiteSrv;
            Microsoft::WRL::ComPtr<ID3D11VertexShader> cursorVs;
            Microsoft::WRL::ComPtr<ID3D11PixelShader> cursorPs;
            Microsoft::WRL::ComPtr<ID3D11Buffer> cursorCb;
            Microsoft::WRL::ComPtr<ID3D11Texture2D> output;
            Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> pqInputSrv;
            Microsoft::WRL::ComPtr<ID3D11Buffer> pqGeometry;
            std::array<Microsoft::WRL::ComPtr<ID3D11PixelShader>, 2> pqShaders;
            std::array<Microsoft::WRL::ComPtr<ID3D11RenderTargetView>, 2> pqOutputViews;
            Microsoft::WRL::ComPtr<ID3D11Texture2D> readback;


            Microsoft::WRL::ComPtr<ID3D11Texture2D> readback2;
            int readbackIndex = 0;
            bool readbackPending = false;
            bool readbackHasUnflushed = false;

            bool IsP010() const { return outputFormat == DXGI_FORMAT_P010; }
            int RowBytes() const { return outputWidth * (IsP010() ? 2 : 1); }
        } m_Yuv420;

        HDC m_CursorScreenDc = nullptr;
        HDC m_CursorBlackDc = nullptr;
        HBITMAP m_CursorBlackBmp = nullptr;
        HGDIOBJ m_CursorBlackOld = nullptr;
        uint32_t* m_CursorBlackBits = nullptr;
        HDC m_CursorWhiteDc = nullptr;
        HBITMAP m_CursorWhiteBmp = nullptr;
        HGDIOBJ m_CursorWhiteOld = nullptr;
        uint32_t* m_CursorWhiteBits = nullptr;
        int m_CursorScratchSize = 0;
        std::vector<uint32_t> m_CursorPrevBlack;
        std::vector<uint32_t> m_CursorPrevWhite;


        HCURSOR m_GdiAniHandle = nullptr;
        UINT m_GdiAniStep = 0;
        uint64_t m_GdiAniLastStepMs = 0;
        bool m_GdiAniProbedStatic = false;
        std::vector<uint32_t> m_GdiAniStep0Snapshot;


        bool m_DxgiPointerSeen = false;
        bool m_DxgiPointerVisible = false;
        bool m_DxgiPointerHasShape = false;
        int m_DxgiPointerX = 0;
        int m_DxgiPointerY = 0;
        int m_DxgiPointerW = 0;
        int m_DxgiPointerH = 0;
        uint64_t m_DxgiPointerShapeGen = 0;
        DXGI_OUTDUPL_POINTER_SHAPE_INFO m_DxgiPointerShapeInfo{};
        size_t m_DxgiPointerShapeBytes = 0;
        HCURSOR m_DxgiPointerHandle = nullptr;
        std::vector<uint8_t> m_DxgiPointerRawBuf;
        std::vector<uint32_t> m_DxgiPointerBlack;
        std::vector<uint32_t> m_DxgiPointerWhite;

        std::vector<uint8_t> m_LastFramePixels;
        uint64_t m_LastFrameRevision = 0;
        bool m_LastFrameIsHdr10Pq = false;
        bool m_LastFrameIsYuv420 = false;
        bool m_LastFrameInGpu = false;
        int m_LastFrameWidth = 0;
        int m_LastFrameHeight = 0;
        bool m_HasLastFrame = false;
    };
}
