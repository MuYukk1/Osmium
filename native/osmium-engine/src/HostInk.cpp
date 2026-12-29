#include "HostInk.h"
#include <objidl.h>
#include <gdiplus.h>
#include <algorithm>

namespace osmium::ink {
namespace {
LRESULT CALLBACK InkWindowProc(HWND wnd, UINT msg, WPARAM wp, LPARAM lp) {
    if (msg == WM_NCHITTEST) return HTTRANSPARENT;
    if (msg == WM_MOUSEACTIVATE) return MA_NOACTIVATE;
    return DefWindowProcW(wnd, msg, wp, lp);
}

class Layer {
    HWND window{};
    HDC memory{};
    HBITMAP bitmap{};
    HGDIOBJ original{};
    void* pixels{};
    int width{}, height{};

    void Reset() {
        if (original) SelectObject(memory, original);
        if (bitmap) DeleteObject(bitmap);
        original = nullptr;
        bitmap = nullptr;
        pixels = nullptr;
    }

    bool Ready(int w, int h) {
        if (bitmap && width == w && height == h) return true;
        Reset();
        BITMAPINFO info{};
        auto& header = info.bmiHeader;
        header.biSize = sizeof(header);
        header.biWidth = width = w;
        header.biHeight = -(height = h);
        header.biPlanes = 1;
        header.biBitCount = 32;
        header.biCompression = BI_RGB;
        bitmap = CreateDIBSection(memory, &info, DIB_RGB_COLORS, &pixels, nullptr, 0);
        if (!bitmap) return false;
        original = SelectObject(memory, bitmap);
        return original != nullptr;
    }

public:
    Layer() {
        WNDCLASSW cls{};
        cls.lpszClassName = L"Osmium.Session.Ink";
        cls.hInstance = GetModuleHandleW(nullptr);
        cls.lpfnWndProc = InkWindowProc;
        if (!RegisterClassW(&cls) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return;
        window = CreateWindowExW(WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW |
            WS_EX_NOACTIVATE | WS_EX_TOPMOST, cls.lpszClassName, L"", WS_POPUP,
            0, 0, 1, 1, nullptr, nullptr, cls.hInstance, nullptr);
        if (window) {
            SetWindowDisplayAffinity(window, WDA_EXCLUDEFROMCAPTURE);
            memory = CreateCompatibleDC(nullptr);
        }
    }
    ~Layer() {
        Reset();
        if (memory) DeleteDC(memory);
        if (window) DestroyWindow(window);
    }
    void Update(const Frame& frame, RECT bounds) {
        if (!window || !memory) return;
        const auto w = bounds.right - bounds.left;
        const auto h = bounds.bottom - bounds.top;
        if (!frame.count || w <= 0 || h <= 0 || w > 16384 || h > 16384 ||
            static_cast<int64_t>(w) * h > 36000000 || !Ready(w, h)) {
            ShowWindow(window, SW_HIDE);
            Reset();
            return;
        }
        {
            Gdiplus::Bitmap surface(w, h, w * 4, PixelFormat32bppPARGB, static_cast<BYTE*>(pixels));
            Gdiplus::Graphics graphics(&surface);
            graphics.Clear(Gdiplus::Color(0, 0, 0, 0));
            graphics.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
            std::vector<Gdiplus::PointF> path;
            path.reserve(MaxPoints + 1);
            Paint(frame, static_cast<float>(w), static_cast<float>(h), [&](const auto& points, uint32_t rgb, int alpha, float thickness) {
                Gdiplus::Pen pen(Gdiplus::Color((static_cast<UINT>(alpha) << 24) | rgb), thickness);
                pen.SetLineJoin(Gdiplus::LineJoinRound);
                pen.SetLineCap(Gdiplus::LineCapRound, Gdiplus::LineCapRound, Gdiplus::DashCapRound);
                path.clear();
                for (const auto& point : points) path.emplace_back(point.x, point.y);
                graphics.DrawLines(&pen, path.data(), static_cast<int>(path.size()));
            });
        }
        POINT destination{bounds.left, bounds.top}, zero{};
        SIZE size{w, h};
        BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
        if (UpdateLayeredWindow(window, nullptr, &destination, &size, memory, &zero, 0, &blend, ULW_ALPHA))
            SetWindowPos(window, HWND_TOPMOST, 0, 0, 0, 0, SWP_SHOWWINDOW | SWP_NOACTIVATE | SWP_NOSIZE | SWP_NOMOVE);
    }
};
}

void HostInk::Loop() {
    SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    Gdiplus::GdiplusStartupInput input;
    ULONG_PTR gdip{};
    if (Gdiplus::GdiplusStartup(&gdip, &input, nullptr) != Gdiplus::Ok) return;
    try {
        Layer layer;
        Frame frame;
        for (;;) {
            MSG msg{};
            while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
                TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }
            RECT bounds;
            {
                std::lock_guard lock(gate);
                if (stop) break;
                bounds = placement;
            }
            if (canvas.Read(frame)) layer.Update(frame, bounds);
            MsgWaitForMultipleObjects(1, &signal, FALSE, 250, QS_ALLINPUT);
            if (frame.count) Sleep(15);
        }
    } catch (...) {}
    Gdiplus::GdiplusShutdown(gdip);
}

void HostInk::Receive(const uint8_t* bytes, size_t length, RECT rect) {
    if (!Valid(bytes, length)) return;
    std::lock_guard lock(gate);
    if (stop) return;
    if (!EqualRect(&placement, &rect)) {
        canvas.Clear();
        placement = rect;
    }
    if (!canvas.Put(bytes, length)) return;
    if (!worker.joinable() && bytes[8] != 0) {
        if (!signal) signal = CreateEventW(nullptr, FALSE, FALSE, nullptr);
        if (!signal) return;
        try { worker = std::thread([this] { Loop(); }); } catch (...) { return; }
    }
    if (signal) SetEvent(signal);
}

void HostInk::Clear() {
    std::lock_guard lock(gate);
    canvas.Clear();
    if (signal) SetEvent(signal);
}

HostInk::~HostInk() {
    {
        std::lock_guard lock(gate);
        stop = true;
        if (signal) SetEvent(signal);
    }
    if (worker.joinable()) worker.join();
    if (signal) CloseHandle(signal);
}
}
