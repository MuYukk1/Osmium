using System.Collections.Concurrent;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using Microsoft.UI;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using ShapesPath = Microsoft.UI.Xaml.Shapes.Path;
using Osmium.App.Helpers;
using Osmium.App.Services;
using Osmium.Core.Interop;
using Osmium.Core.Models;
using Osmium.Core.Network;
using Windows.ApplicationModel.DataTransfer;
using Windows.Foundation;
using Windows.Graphics;
using Windows.System;
using WinRT;
using WinRT.Interop;
using DispatcherQueueTimer = Microsoft.UI.Dispatching.DispatcherQueueTimer;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.UI.Input;
using Windows.Win32.UI.Input.KeyboardAndMouse;
using Windows.Win32.UI.WindowsAndMessaging;

namespace Osmium.App.Views;

public sealed partial class RemoteSessionWindow : Window
{
    private void StartMousePacer()
    {
        if (_mousePacerThread != null) return;
        _mousePacerStop = false;
        _timerPeriodActive = PInvoke.timeBeginPeriod(1) == 0;
        _mousePacerThread = new Thread(MousePacerLoop)
        {
            IsBackground = true,
            Name = "OsmiumMousePacer",
            Priority = ThreadPriority.AboveNormal
        };
        _mousePacerThread.Start();
    }

    private void StopMousePacer()
    {
        _mousePacerStop = true;
        _mousePacerWake.Set();
        var t = Interlocked.Exchange(ref _mousePacerThread, null);
        if (t != null && t.IsAlive)
        {
            t.Join(250);
        }

        if (_timerPeriodActive)
        {
            _timerPeriodActive = false;
            PInvoke.timeEndPeriod(1);
        }
    }

    // Absolute and relative motion both need a short batching window,
    // including on a low frame rate desktop. Preserve higher configured rates.
    private long MouseSendIntervalTicks() =>
        Math.Max(1L, Stopwatch.Frequency / Math.Max(250, _targetMouseSamplingHz));

    private void MousePacerLoop()
    {
        while (!_mousePacerStop)
        {
            _mousePacerWake.Wait();
            if (_mousePacerStop) break;

            int sleepMs = 0;
            lock (_mousePacerLock)
            {
                IntPtr handle = _clientHandle;
                if (handle == IntPtr.Zero || _isClosed || _remoteSessionEnded)
                {
                    _pendingRelX = 0.0;
                    _pendingRelY = 0.0;
                    _hasPendingAbsMove = false;
                    _mousePacerWake.Reset();
                    continue;
                }

                bool hasWork = (_isCursorCaptured && (_pendingRelX != 0.0 || _pendingRelY != 0.0)) ||
                               (!_isCursorCaptured && _hasPendingAbsMove);
                if (!hasWork)
                {
                    _mousePacerWake.Reset();
                    continue;
                }

                long minTicks = MouseSendIntervalTicks();
                long now = Stopwatch.GetTimestamp();
                long remaining = (_lastMouseSendTicks + minTicks) - now;
                if (remaining <= 0)
                {
                    FlushPendingMouseLocked(handle, now);
                    _mousePacerWake.Reset();
                    continue;
                }

                sleepMs = (int)((remaining * 1000L) / Stopwatch.Frequency);
            }

            if (sleepMs >= 1)
            {
                Thread.Sleep(Math.Min(sleepMs, 6));
            }
            else
            {
                Thread.SpinWait(64);
                Thread.Yield();
            }
        }
    }

    private unsafe void ProcessSessionRawInput(IntPtr hRawInput)
    {
        if (_clientHandle == IntPtr.Zero || _remoteSessionEnded) return;

        uint size = 0;
        uint hdrSize = (uint)Marshal.SizeOf<RawInputHeader>();
        if (GetRawInputData(hRawInput, RidInput, IntPtr.Zero, ref size, hdrSize) != 0 ||
            size < hdrSize || size > 512)
        {
            return;
        }

        byte* buf = stackalloc byte[(int)size];
        if (GetRawInputData(hRawInput, RidInput, (IntPtr)buf, ref size, hdrSize) != size) return;

        uint type = ((RawInputHeader*)buf)->Type;
        if (type != RimTypeMouse || Volatile.Read(ref _rawMouseTarget) != _hwnd ||
            size < Marshal.SizeOf<RawInputMousePacket>()) return;

        RawInputMousePacket* pkt = (RawInputMousePacket*)buf;
        ref readonly RawMouse rm = ref pkt->Mouse;
        bool captured = _isCursorCaptured;
        ushort bf = rm.ButtonFlags;
        if (!captured)
        {
            // XAML handles presses. Raw releases also cover drags ending
            // outside the video surface, without moving during a local pan.
            const ushort upFlags = 0x0002 | 0x0008 | 0x0020 | 0x0080 | 0x0200;
            ushort releases = (ushort)(bf & upFlags);
            if (releases == 0 && (IsOsdPointerActive || _isPanningView || _pointerInTopBar ||
                                  (rm.LastX == 0 && rm.LastY == 0))) return;
            if (releases == 0)
            {
                ScheduleAbsoluteMouseSample();
                return;
            }

            IntPtr handle = _clientHandle;
            if (handle == IntPtr.Zero || _isClosed || _remoteSessionEnded) return;
            if (TrySampleCurrentCursorNorm(out float nx, out float ny))
                SendAbsoluteMouseImmediate(nx, ny, force: true);
            ForwardRawButtons(handle, releases);
            return;
        }

        double dx = 0.0;
        double dy = 0.0;
        if ((rm.Flags & MouseMoveAbsolute) == 0)
        {
            _hasPrevRawAbs = false;
            dx = rm.LastX;
            dy = rm.LastY;
        }
        else if (rm.LastX != 0 || rm.LastY != 0)
        {
            if (_hasPrevRawAbs)
            {
                // Keep sub-count motion in the origin instead of discarding
                // slow movement or rounding each high-rate report separately.
                const int unitsPerCount = 40;
                int stepX = (rm.LastX - _prevRawAbsX) / unitsPerCount;
                int stepY = (rm.LastY - _prevRawAbsY) / unitsPerCount;
                _prevRawAbsX += stepX * unitsPerCount;
                _prevRawAbsY += stepY * unitsPerCount;
                dx = stepX;
                dy = stepY;
            }
            else
            {
                _prevRawAbsX = rm.LastX;
                _prevRawAbsY = rm.LastY;
                _hasPrevRawAbs = true;
            }
        }

        bool hasButtons = (bf & 0x03FF) != 0;
        bool hasWheel = (bf & 0x0C00) != 0;
        lock (_mousePacerLock)
        {
            IntPtr handle = _clientHandle;
            if (handle == IntPtr.Zero || _isClosed || _remoteSessionEnded) return;

            if (dx != 0.0 || dy != 0.0)
            {
                _pendingRelX += dx;
                _pendingRelY += dy;
            }

            long now = Stopwatch.GetTimestamp();
            if (hasButtons || hasWheel || now - _lastMouseSendTicks >= MouseSendIntervalTicks())
            {
                FlushPendingMouseLocked(handle, now);
            }
            else if (_pendingRelX != 0.0 || _pendingRelY != 0.0)
            {
                _mousePacerWake.Set();
            }
        }

        if (!hasButtons && !hasWheel) return;
        IntPtr btnHandle = Volatile.Read(ref _clientHandle);
        if (btnHandle == IntPtr.Zero) return;
        if (hasButtons) ForwardRawButtons(btnHandle, bf);
        if ((bf & 0x0400) != 0) SendMouseWheelInput(0, (short)rm.ButtonData);
        if ((bf & 0x0800) != 0) SendMouseWheelInput((short)rm.ButtonData, 0);
    }

    private static void ForwardRawButtons(IntPtr handle, ushort bf)
    {
        if ((bf & 0x0001) != 0) NativeMethods.Osmium_ClientSendMouseButton(handle, 1, 1);
        if ((bf & 0x0002) != 0) NativeMethods.Osmium_ClientSendMouseButton(handle, 1, 0);
        if ((bf & 0x0004) != 0) NativeMethods.Osmium_ClientSendMouseButton(handle, 3, 1);
        if ((bf & 0x0008) != 0) NativeMethods.Osmium_ClientSendMouseButton(handle, 3, 0);
        if ((bf & 0x0010) != 0) NativeMethods.Osmium_ClientSendMouseButton(handle, 2, 1);
        if ((bf & 0x0020) != 0) NativeMethods.Osmium_ClientSendMouseButton(handle, 2, 0);
        if ((bf & 0x0040) != 0) NativeMethods.Osmium_ClientSendMouseButton(handle, 4, 1);
        if ((bf & 0x0080) != 0) NativeMethods.Osmium_ClientSendMouseButton(handle, 4, 0);
        if ((bf & 0x0100) != 0) NativeMethods.Osmium_ClientSendMouseButton(handle, 5, 1);
        if ((bf & 0x0200) != 0) NativeMethods.Osmium_ClientSendMouseButton(handle, 5, 0);
    }

    private bool IsWindowMinimizedOrHidden()
        => _hwnd == IntPtr.Zero || !IsWindow(_hwnd) || IsIconic(_hwnd) || !IsWindowVisible(_hwnd);

    private bool IsSessionWindowForeground(out IntPtr fg)
    {
        fg = GetForegroundWindow();
        if (_hwnd == IntPtr.Zero || fg == IntPtr.Zero || IsWindowMinimizedOrHidden()) return false;
        return fg == _hwnd ||
               GetAncestor(fg, GaRootOwner) == _hwnd ||
               GetAncestor(fg, GaRoot) == _hwnd;
    }

    private bool _showingCloseConfirmation;

    private void RemoteSessionWindow_Closing(AppWindow sender, AppWindowClosingEventArgs args)
    {
        if (_isClosed || _remoteSessionEnded || _connectionFailed ||
            !App.Engine.SettingsService.Settings.ConfirmRemoteWindowClose)
            return;

        args.Cancel = true;
        if (_showingCloseConfirmation) return;
        _showingCloseConfirmation = DispatcherQueue.TryEnqueue(() => ConfirmWindowClose(sender));
        args.Cancel = _showingCloseConfirmation;
    }

    private async void ConfirmWindowClose(AppWindow sender)
    {
        if (_isClosed || Content is not FrameworkElement { XamlRoot: { } root } content)
        {
            _showingCloseConfirmation = false;
            return;
        }

        // A connection can attach and start accepting input while the dialog is open.
        _openFlyoutCount++;
        try
        {
            if (HasAttachedSession)
            {
                ReleaseCursorCapture(manualPause: false);
                ReleaseHeldRemoteInput(includeKeys: true);
                PollGamepads();
                SyncKeyboardHookAndCursorCapture();
            }

            var dialog = new ContentDialog
            {
                XamlRoot = root,
                RequestedTheme = (App.MainWindowInstance?.Content as FrameworkElement)?.ActualTheme
                                 ?? content.ActualTheme,
                Title = LocalizationService.GetString("Session_ConfirmWindowCloseTitle"),
                Content = new TextBlock
                {
                    Text = LocalizationService.GetString("Session_ConfirmWindowCloseMessage"),
                    FontSize = 13,
                    MaxWidth = 400,
                    TextWrapping = TextWrapping.Wrap
                },
                PrimaryButtonText = LocalizationService.GetString("Session_DisconnectBtn"),
                CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
                DefaultButton = ContentDialogButton.Close
            };
            if (await dialog.ShowAsync() != ContentDialogResult.Primary || _isClosed) return;
            _gamepadTimer.Stop();
            sender.Closing -= RemoteSessionWindow_Closing;
            Close();
        }
        catch (Exception ex)
        {
            if (!_isClosed) App.Engine.Logging.Warn($"Could not finish the remote window close confirmation: {ex.Message}");
        }
        finally
        {
            _showingCloseConfirmation = false;
            if (!_isClosed && !_remoteSessionEnded && HasAttachedSession)
                SettingsFlyout_Closed(this, EventArgs.Empty);
            else
                _openFlyoutCount--;
        }
    }

    private void RemoteSessionWindow_Closed(object sender, WindowEventArgs args)
    {
        if (_isClosed) return;
        StopInk(true);
        _isClosed = true;
        App.Engine.SettingsService.SessionClipboardPolicyChanged -= OnSessionClipboardPolicyChanged;
        _remoteSessionEnded = true;
        if (!HasAttachedSession)
        {
            ClearConnectionProgress();
            _mousePacerWake.Dispose();
            return;
        }
        if (_lastWindowPlacement is { } placement)
        {
            try
            {
                App.Engine.SettingsService.SaveSessionWindowSize(_launchArgs.TargetDeviceId, placement);
            }
            catch (IOException ex)
            {
                App.Engine.Logging.Warn($"Could not save remote window size: {ex.Message}");
            }
            catch (UnauthorizedAccessException ex)
            {
                App.Engine.Logging.Warn($"Could not save remote window size: {ex.Message}");
            }
        }

        _sessionClock.Stop();
        WaitingProgressRing.IsActive = false;
        VideoSwapChainPanel.SizeChanged -= VideoSwapChainPanel_SizeChanged;
        VideoSwapChainPanel.CompositionScaleChanged -= VideoSwapChainPanel_CompositionScaleChanged;
        App.Engine.Coordinator.ClientSessionEstablished -= OnCoordinatorClientSessionEstablished;
        App.Engine.Coordinator.ClientSessionEnded -= OnCoordinatorClientSessionEnded;
        App.Engine.Signaling.RelayBitrateChanged -= OnRelayBitrateChanged;
        LocalizationService.LanguageChanged -= OnLanguageChanged;

        _uiTimer.Stop();
        _uiTimer.Tick -= UiTimer_Tick;
        _gamepadTimer.Stop();
        _toastHideTimer.Stop();
        _bandwidthNoticeTimer.Stop();
        _fullscreenBarHideTimer.Stop();

        StopMousePacer();
        DisposeOsdPositions();
        ReleaseCursorCapture(manualPause: false);
        DetachInputWndProcAndHooks();
        DisposeAuxTransferChannel();
        VideoInputSurface.CustomCursor = null;
        RootSessionGrid.CustomCursor = null;
        ClearRemoteCursorImage();
        _winUiBlankCursor?.Dispose();
        _winUiBlankCursor = null;
        foreach (var cur in _remoteInputCursors.Values) cur.Dispose();
        _remoteInputCursors.Clear();
        _mousePacerWake.Dispose();

        IntPtr handle = Interlocked.Exchange(ref _clientHandle, IntPtr.Zero);
        if (handle != IntPtr.Zero)
        {
            NativeMethods.Osmium_ClientSetCursorShapeCallback(handle, null);
            NativeMethods.Osmium_ClientSetCursorImageCallback(handle, null);
            _launchArgs.OnClientHandleReady?.Invoke(IntPtr.Zero);
            NativeMethods.Osmium_StopClientEmbedded(handle);
        }

        _startedDel = null;
        _statsDel = null;
        _endedDel = null;
        _statusJsonDel = null;
        _cursorShapeDel = null;
        _cursorImageDel = null;
        _auxDataDel = null;
        _logDel = null;
        _wndProcDel = null;
        _enumChildDel = null;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativePoint
    {
        public int X;
        public int Y;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeRect
    {
        public int Left;
        public int Top;
        public int Right;
        public int Bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct RawInputDevice
    {
        public ushort UsagePage;
        public ushort Usage;
        public uint Flags;
        public IntPtr Target;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct RawInputHeader
    {
        public uint Type;
        public uint Size;
        public IntPtr Device;
        public UIntPtr WParam;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct RawMouse
    {
        public ushort Flags;
        public ushort Padding;
        public ushort ButtonFlags;
        public ushort ButtonData;
        public uint RawButtons;
        public int LastX;
        public int LastY;
        public uint ExtraInformation;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct RawInputMousePacket
    {
        public RawInputHeader Header;
        public RawMouse Mouse;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct KbdLlHookStruct
    {
        public uint VkCode;
        public uint ScanCode;
        public uint Flags;
        public uint Time;
        public UIntPtr ExtraInfo;
    }

    private static short GetAsyncKeyState(int key) => PInvoke.GetAsyncKeyState(key);

    private static bool SetCursorPos(int x, int y) => PInvoke.SetCursorPos(x, y);

    private static uint MapVirtualKey(uint code, uint mapType) =>
        PInvoke.MapVirtualKeyW(code, (MAP_VIRTUAL_KEY_TYPE)mapType);

    private static unsafe bool ClientToScreen(IntPtr hWnd, ref NativePoint pt)
    {
        fixed (NativePoint* pPt = &pt)
        {
            return PInvoke.ClientToScreen((HWND)hWnd, (global::System.Drawing.Point*)pPt);
        }
    }

    private static unsafe bool ScreenToClient(IntPtr hWnd, ref NativePoint pt)
    {
        fixed (NativePoint* pPt = &pt)
        {
            return PInvoke.ScreenToClient((HWND)hWnd, (global::System.Drawing.Point*)pPt);
        }
    }

    private static unsafe bool GetCursorPos(out NativePoint pt)
    {
        pt = default;
        fixed (NativePoint* pPt = &pt)
        {
            return PInvoke.GetCursorPos((global::System.Drawing.Point*)pPt);
        }
    }

    [LibraryImport("user32.dll")]
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    private static partial IntPtr WindowFromPoint(NativePoint point);

    private static IntPtr GetAncestor(IntPtr hwnd, uint gaFlags) =>
        (IntPtr)PInvoke.GetAncestor((HWND)hwnd, (GET_ANCESTOR_FLAGS)gaFlags);

    private static unsafe bool ClipCursor(ref NativeRect rect)
    {
        fixed (NativeRect* pRect = &rect)
        {
            return PInvoke.ClipCursor((RECT*)pRect);
        }
    }

    private static unsafe bool ClipCursor(IntPtr rectNull) => PInvoke.ClipCursor((RECT*)rectNull);

    private static unsafe bool GetClipCursor(out NativeRect rect)
    {
        rect = default;
        fixed (NativeRect* pRect = &rect)
        {
            return PInvoke.GetClipCursor((RECT*)pRect);
        }
    }

    private static int ShowCursor(bool show) => PInvoke.ShowCursor(show);

    private static IntPtr SetCursor(IntPtr hCursor) => (IntPtr)PInvoke.SetCursor((HCURSOR)hCursor);

    private const uint WmRefreshVideoCursor = 0x8000 + 0x4C1;

    private static bool PostVideoCursorRefresh(IntPtr hwnd) =>
        PInvoke.PostMessageW((HWND)hwnd, WmRefreshVideoCursor, default, default);

    private static unsafe IntPtr CreateCursor(IntPtr hInst, int xHotSpot, int yHotSpot, int nWidth, int nHeight,
        byte[] pvANDPlane, byte[] pvXORPlane)
    {
        fixed (byte* pPvANDPlane = pvANDPlane)
        fixed (byte* pPvXORPlane = pvXORPlane)
        {
            return (IntPtr)PInvoke.CreateCursor(
                (HINSTANCE)hInst, xHotSpot, yHotSpot, nWidth, nHeight, (void*)pPvANDPlane, (void*)pPvXORPlane);
        }
    }

    private static bool DestroyCursor(IntPtr hCursor) => PInvoke.DestroyCursor((HCURSOR)hCursor);

    private static unsafe IntPtr LoadCursor(IntPtr hInstance, IntPtr lpCursorName) =>
        (IntPtr)PInvoke.LoadCursorW((HINSTANCE)hInstance, new PCWSTR((char*)lpCursorName));

    private static unsafe bool EnumChildWindows(IntPtr hWndParent, EnumWindowsProc lpEnumFunc, IntPtr lParam)
    {
        bool result = PInvoke.EnumChildWindows(
            (HWND)hWndParent,
            (delegate* unmanaged[Stdcall]<HWND, LPARAM, BOOL>)Marshal.GetFunctionPointerForDelegate(lpEnumFunc),
            (LPARAM)lParam);
        GC.KeepAlive(lpEnumFunc);
        return result;
    }

    private static bool IsWindow(IntPtr hWnd) => PInvoke.IsWindow((HWND)hWnd);

    private static bool IsIconic(IntPtr hWnd) => PInvoke.IsIconic((HWND)hWnd);

    private static bool IsWindowVisible(IntPtr hWnd) => PInvoke.IsWindowVisible((HWND)hWnd);

    private static unsafe uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId)
    {
        lpdwProcessId = default;
        fixed (uint* pLpdwProcessId = &lpdwProcessId)
        {
            return PInvoke.GetWindowThreadProcessId((HWND)hWnd, pLpdwProcessId);
        }
    }

    private static IntPtr GetForegroundWindow() => (IntPtr)PInvoke.GetForegroundWindow();

    private static bool SetForegroundWindow(IntPtr hWnd) => PInvoke.SetForegroundWindow((HWND)hWnd);

    private static unsafe bool RegisterRawInputDevices(RawInputDevice[] devices, uint numDevices, uint size)
    {
        fixed (RawInputDevice* pDevices = devices)
        {
            return PInvoke.RegisterRawInputDevices((RAWINPUTDEVICE*)pDevices, numDevices, size);
        }
    }

    private static unsafe uint GetRawInputData(IntPtr hRawInput, uint command, IntPtr data, ref uint size,
        uint sizeHeader)
    {
        fixed (uint* pSize = &size)
        {
            return PInvoke.GetRawInputData((HRAWINPUT)hRawInput, (RAW_INPUT_DATA_COMMAND_FLAGS)command, (void*)data, pSize, sizeHeader);
        }
    }

    private static IntPtr GetWindowLongPtr64(IntPtr hWnd, int nIndex) =>
        (IntPtr)PInvoke.GetWindowLongPtrW((HWND)hWnd, (WINDOW_LONG_PTR_INDEX)nIndex);

    private static int GetWindowLong32(IntPtr hWnd, int nIndex) =>
        PInvoke.GetWindowLongW((HWND)hWnd, (WINDOW_LONG_PTR_INDEX)nIndex);

    private static IntPtr SetWindowLongPtr64(IntPtr hWnd, int nIndex, IntPtr dwNewLong) =>
        (IntPtr)PInvoke.SetWindowLongPtrW((HWND)hWnd, (WINDOW_LONG_PTR_INDEX)nIndex, (nint)dwNewLong);

    private static int SetWindowLong32(IntPtr hWnd, int nIndex, int dwNewLong) =>
        PInvoke.SetWindowLongW((HWND)hWnd, (WINDOW_LONG_PTR_INDEX)nIndex, dwNewLong);

    private static IntPtr SetClassLongPtr64(IntPtr hWnd, int nIndex, IntPtr dwNewLong) =>
        unchecked((nint)PInvoke.SetClassLongPtrW((HWND)hWnd, (GET_CLASS_LONG_INDEX)nIndex, (nint)dwNewLong));

    private static int SetClassLong32(IntPtr hWnd, int nIndex, int dwNewLong) =>
        unchecked((int)PInvoke.SetClassLongW((HWND)hWnd, (GET_CLASS_LONG_INDEX)nIndex, dwNewLong));

    private static unsafe IntPtr CallWindowProc(IntPtr lpPrevWndFunc, IntPtr hWnd, uint msg, IntPtr wParam,
        IntPtr lParam) =>
        (IntPtr)PInvoke.CallWindowProcW(
            (delegate* unmanaged[Stdcall]<HWND, uint, WPARAM, LPARAM, LRESULT>)lpPrevWndFunc, (HWND)hWnd, msg,
            (WPARAM)(nuint)wParam, (LPARAM)lParam);

    private static IntPtr DefWindowProc(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam) =>
        (IntPtr)PInvoke.DefWindowProcW((HWND)hWnd, msg, (WPARAM)(nuint)wParam, (LPARAM)lParam);

    private static IntPtr GetWindowLongPtr(IntPtr hWnd, int nIndex)
        => IntPtr.Size == 8 ? GetWindowLongPtr64(hWnd, nIndex) : new IntPtr(GetWindowLong32(hWnd, nIndex));

    private static IntPtr SetWindowLongPtr(IntPtr hWnd, int nIndex, IntPtr dwNewLong)
        => IntPtr.Size == 8
            ? SetWindowLongPtr64(hWnd, nIndex, dwNewLong)
            : new IntPtr(SetWindowLong32(hWnd, nIndex, dwNewLong.ToInt32()));

    private static IntPtr SetClassLongPtr(IntPtr hWnd, int nIndex, IntPtr dwNewLong)
        => IntPtr.Size == 8
            ? SetClassLongPtr64(hWnd, nIndex, dwNewLong)
            : new IntPtr(SetClassLong32(hWnd, nIndex, dwNewLong.ToInt32()));

    private static unsafe IntPtr SetWindowsHookEx(int idHook, LowLevelKeyboardProc lpfn, IntPtr hMod, uint dwThreadId)
    {
        IntPtr result = (IntPtr)PInvoke.SetWindowsHookExW(
            (WINDOWS_HOOK_ID)idHook,
            (delegate* unmanaged[Stdcall]<int, WPARAM, LPARAM, LRESULT>)Marshal.GetFunctionPointerForDelegate(lpfn),
            (HINSTANCE)hMod, dwThreadId);
        GC.KeepAlive(lpfn);
        return result;
    }

    private static bool UnhookWindowsHookEx(IntPtr hhk) => PInvoke.UnhookWindowsHookEx((HHOOK)hhk);

    private static IntPtr CallNextHookEx(IntPtr hhk, int nCode, IntPtr wParam, IntPtr lParam) =>
        (IntPtr)PInvoke.CallNextHookEx((HHOOK)hhk, nCode, (WPARAM)(nuint)wParam, (LPARAM)lParam);

    private static unsafe IntPtr GetModuleHandle(string? moduleName)
    {
        fixed (char* pModuleName = moduleName)
        {
            return (IntPtr)PInvoke.GetModuleHandleW(new PCWSTR(pModuleName));
        }
    }

    private static uint GetDpiForWindow(IntPtr hwnd) => PInvoke.GetDpiForWindow((HWND)hwnd);

    private static unsafe bool GetWindowRect(IntPtr hWnd, out NativeRect lpRect)
    {
        lpRect = default;
        fixed (NativeRect* pLpRect = &lpRect)
        {
            return PInvoke.GetWindowRect((HWND)hWnd, (RECT*)pLpRect);
        }
    }

    private static unsafe bool GetClientRect(IntPtr hWnd, out NativeRect lpRect)
    {
        lpRect = default;
        fixed (NativeRect* pLpRect = &lpRect)
        {
            return PInvoke.GetClientRect((HWND)hWnd, (RECT*)pLpRect);
        }
    }

    private static bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy,
        uint uFlags) =>
        PInvoke.SetWindowPos((HWND)hWnd, (HWND)hWndInsertAfter, X, Y, cx, cy, (SET_WINDOW_POS_FLAGS)uFlags);

    private static bool AddClipboardFormatListener(IntPtr hwnd) => PInvoke.AddClipboardFormatListener((HWND)hwnd);

    private static bool RemoveClipboardFormatListener(IntPtr hwnd) => PInvoke.RemoveClipboardFormatListener((HWND)hwnd);
}
