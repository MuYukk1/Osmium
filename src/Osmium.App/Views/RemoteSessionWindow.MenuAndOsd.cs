using System.Collections.Concurrent;
using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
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
using Osmium.Core.Services;
using Windows.ApplicationModel.DataTransfer;
using Windows.Foundation;
using Windows.Graphics;
using Windows.System;
using WinRT;
using WinRT.Interop;
using DispatcherQueueTimer = Microsoft.UI.Dispatching.DispatcherQueueTimer;

namespace Osmium.App.Views;

public sealed partial class RemoteSessionWindow : Window
{
    private InputCursor? EnsureWinUiBlankCursor()
    {
        if (_winUiBlankCursor != null) return _winUiBlankCursor;
        try
        {
            _winUiBlankCursor = InputDesktopResourceCursor.CreateFromModule("OsmiumEngine.dll", 101);
        }
        catch
        {
            try
            {
                string dllPath = Path.Combine(AppContext.BaseDirectory, "OsmiumEngine.dll");
                _winUiBlankCursor = InputDesktopResourceCursor.CreateFromModule(dllPath, 101);
            }
            catch
            {
            }
        }

        return _winUiBlankCursor;
    }

    private void EngageCursorCapture()
    {
        if (_isCursorCaptured || _hwnd == IntPtr.Zero || _remoteSessionEnded ||
            VideoInputSurface.XamlRoot == null || IsWindowMinimizedOrHidden()) return;

        try
        {
            if (!GetClientRect(_hwnd, out var cr) || (cr.Right - cr.Left) < 16 || (cr.Bottom - cr.Top) < 16) return;
            if (!GetWindowRect(_hwnd, out var wr) || (wr.Right - wr.Left) < 16 || (wr.Bottom - wr.Top) < 16) return;
            if (VideoInputSurface.ActualWidth < 16 || VideoInputSurface.ActualHeight < 16) return;

            EnsureChildHwndsSubclassed();
            UpdateCachedVideoSurfaceBounds();

            float scale = (float)VideoInputSurface.XamlRoot.RasterizationScale;
            var ptDip = VideoInputSurface.TransformToVisual(null).TransformPoint(new Point(0, 0));
            var topLeft = new NativePoint
            {
                X = (int)Math.Round(ptDip.X * scale),
                Y = (int)Math.Round(ptDip.Y * scale)
            };
            ClientToScreen(_hwnd, ref topLeft);

            int widthPx = Math.Max(16, (int)Math.Round(VideoInputSurface.ActualWidth * scale));
            int heightPx = Math.Max(16, (int)Math.Round(VideoInputSurface.ActualHeight * scale));
            int cx = topLeft.X + widthPx / 2;
            int cy = topLeft.Y + heightPx / 2;
            if (cx < wr.Left || cx >= wr.Right || cy < wr.Top || cy >= wr.Bottom) return;

            InputCursor? blankUi = EnsureWinUiBlankCursor();
            if (blankUi != null)
            {
                RootSessionGrid.CustomCursor = blankUi;
                VideoInputSurface.CustomCursor = blankUi;
            }

            if (_blankCursor == IntPtr.Zero)
            {
                _blankCursor = CreateBlankCursor();
            }

            if (IsSmartMouse) VideoInputSurface.ReleasePointerCaptures();
            _hasPrevRawAbs = false;
            lock (_mousePacerLock)
            {
                _isCursorCaptured = true;
                _smartMousePointerCaptured = IsSmartMouse;
                _hasPendingAbsMove = false;
                if (_clientHandle != IntPtr.Zero)
                {
                    if (_smartMousePointerCaptured)
                        NativeMethods.Osmium_ClientSetMouseMotionMode(_clientHandle, 0);
                    else
                        NativeMethods.Osmium_ClientSendMouseMove(_clientHandle, 0, 0, 0);
                }
            }

            SyncOsdHitTesting();
            SetBlankClassCursors(true);
            if (_blankCursor != IntPtr.Zero)
            {
                SetCursor(_blankCursor);
            }

            if (!_cursorHidden)
            {
                int guard = 0;
                while (ShowCursor(false) >= 0 && guard++ < 16)
                {
                }

                _cursorHidden = true;
            }

            var clip = new NativeRect { Left = cx, Top = cy, Right = cx + 1, Bottom = cy + 1 };
            SetCursorPos(cx + 1, cy);
            SetCursorPos(cx, cy);
            if (!ClipCursor(ref clip))
            {
                ReleaseCursorCapture(manualPause: false);
                return;
            }

            if (_blankCursor != IntPtr.Zero)
            {
                SetCursor(_blankCursor);
            }

            UpdateMouseModeStatusLabel();
            if (!IsSmartMouse)
                ShowTopToast(LocalizationService.GetString("Session_ToastCursorCaptured"));
            else if (!_smartMouseShortcutShown)
            {
                _smartMouseShortcutShown = true;
                ShowTopToast(LocalizationService.GetString("Session_ToastSmartCursorCaptured"));
            }
        }
        catch
        {
            ReleaseCursorCapture(manualPause: false);
        }
    }


    private void ReleaseCursorCaptureWin32()
    {
        bool wasCapturedOrHidden = _isCursorCaptured || _cursorHidden;
        _hasPrevRawAbs = false;
        lock (_mousePacerLock)
        {
            if (_isCursorCaptured)
            {
                ClipCursor(IntPtr.Zero);
                _isCursorCaptured = false;
                if (_smartMousePointerCaptured && _clientHandle != IntPtr.Zero)
                    NativeMethods.Osmium_ClientSetMouseMotionMode(_clientHandle, 1);
            }
            _smartMousePointerCaptured = false;
            _pendingRelX = 0.0;
            _pendingRelY = 0.0;
            _hasPendingAbsMove = false;
        }

        SetBlankClassCursors(false);

        if (_cursorHidden)
        {
            int guard = 0;
            while (ShowCursor(true) < 0 && guard++ < 16)
            {
            }

            _cursorHidden = false;
        }

        if (wasCapturedOrHidden)
        {
            IntPtr arrow = LoadCursor(IntPtr.Zero, (IntPtr)IdcArrow);
            if (arrow != IntPtr.Zero)
            {
                SetCursor(arrow);
            }
        }
    }

    private void InvalidateDynamicRemoteCursors()
    {
        if (_isClosed || _remoteSessionEnded) return;
        ReleaseInputBitmap();
        if (VideoInputSurface.CustomCursor is { } current && _remoteInputCursors.ContainsValue(current))
            VideoInputSurface.CustomCursor = null;
        foreach (var cursor in _remoteInputCursors.Values) cursor.Dispose();
        _remoteInputCursors.Clear();
        if (_remoteImageSource is { Pixels.Length: > 0 }) RefreshRemoteCursorImage(force: true);
        else ApplyRemoteCursorShapeToSurface();
    }

    private bool UsesLocalCursor => _mouseMode is 0 or 2;

    private void ApplyRemoteCursorShapeToSurface()
    {
        lock (_videoCursorLock) _activeRemoteCursor = IntPtr.Zero;
        if (_isClosed || _isCursorCaptured) return;
        if (!CanUseRemoteCursor)
        {
            VideoInputSurface.CustomCursor = null;
            return;
        }
        var image = UsesLocalCursor ? _remoteImageSource : null;
        int shapeId = image?.ShapeId ?? IdcArrow;
        if (ShouldHideLocalVideoCursor || shapeId == 0)
        {
            VideoInputSurface.CustomCursor = EnsureWinUiBlankCursor();
            if (UsesLocalCursor) ActivateVideoCursor(_blankCursor);
            else if (TrySampleCurrentCursorNorm(out _, out _)) SetCursor(_blankCursor);
            return;
        }

        IntPtr bitmap = image != null ? _remoteImageHCursor : IntPtr.Zero;
        if (bitmap != IntPtr.Zero)
        {
            if (_inputBitmapHandle != bitmap)
            {
                ReleaseInputBitmap();
                _inputBitmap = Win32CursorHelper.CreateInputCursor(bitmap);
                _inputBitmapHandle = bitmap;
            }
            VideoInputSurface.CustomCursor = _inputBitmap;
            ActivateVideoCursor(bitmap);
            return;
        }

        if (image == null && shapeId == IdcArrow)
        {
            VideoInputSurface.CustomCursor = null;
            return;
        }

        if (!_remoteInputCursors.TryGetValue(shapeId, out var cursor))
        {
            InputSystemCursorShape? shape = shapeId switch
            {
                IdcArrow => InputSystemCursorShape.Arrow,
                32513 => InputSystemCursorShape.IBeam,
                32514 => InputSystemCursorShape.Wait,
                32515 => InputSystemCursorShape.Cross,
                32516 => InputSystemCursorShape.UpArrow,
                32642 => InputSystemCursorShape.SizeNorthwestSoutheast,
                32643 => InputSystemCursorShape.SizeNortheastSouthwest,
                32644 => InputSystemCursorShape.SizeWestEast,
                32645 => InputSystemCursorShape.SizeNorthSouth,
                32646 => InputSystemCursorShape.SizeAll,
                32648 => InputSystemCursorShape.UniversalNo,
                32649 => InputSystemCursorShape.Hand,
                32650 => InputSystemCursorShape.AppStarting,
                32651 => InputSystemCursorShape.Help,
                IdcPin => InputSystemCursorShape.Pin,
                IdcPerson => InputSystemCursorShape.Person,
                _ => null
            };
            if (shape is not { } systemShape)
            {
                VideoInputSurface.CustomCursor = null;
                return;
            }
            cursor = InputSystemCursor.Create(systemShape);
            _remoteInputCursors[shapeId] = cursor;
        }

        VideoInputSurface.CustomCursor = cursor;
        ActivateVideoCursor(LoadCursor(IntPtr.Zero, (IntPtr)shapeId));
    }

    private OsmiumClientCursorImageDelegate? _cursorImageDel;
    private RemoteCursorImage? _queuedRemoteCursorImage;
    private RemoteCursorImage? _remoteImageSource;
    private RemoteCursorRaster? _remoteCursorRaster;
    private (int Width, int Height) _remoteImageSize;
    private (int W, int H, int InkW, int InkH, int TargetW, int TargetH, uint Dpi, string Format, string Filter) _lastCursorScale;
    private long _lastCursorScaleLog;
    private readonly object _videoCursorLock = new();
    private volatile IntPtr _activeRemoteCursor;
    private bool _videoCursorRefreshPending;
    private IntPtr _remoteImageHCursor;
    private IntPtr _inputBitmapHandle;
    private InputCursor? _inputBitmap;

    private void ReleaseInputBitmap()
    {
        _inputBitmapHandle = IntPtr.Zero;
        if (_inputBitmap == null) return;
        if (ReferenceEquals(VideoInputSurface.CustomCursor, _inputBitmap))
            VideoInputSurface.CustomCursor = null;
        _inputBitmap.Dispose();
        _inputBitmap = null;
    }

    private void QueueRemoteCursorImage(int shapeId, int width, int height, int hotX, int hotY,
        int hasColor, IntPtr pixels, int length)
    {
        if (_isClosed || _remoteSessionEnded || !UsesLocalCursor) return;
        byte[] image = [];
        if (length != 0)
        {
            if (pixels == IntPtr.Zero ||
                RemoteCursorImage.GetBitmapMaskLength(width, height, hotX, hotY, hasColor != 0, length) == 0)
                return;
            image = new byte[length];
            Marshal.Copy(pixels, image, 0, length);
        }

        var frame = new RemoteCursorImage(shapeId, width, height, hotX, hotY, hasColor != 0, image);
        if (Interlocked.Exchange(ref _queuedRemoteCursorImage, frame) == null &&
            !DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.High, ApplyQueuedRemoteCursorImage))
            Interlocked.Exchange(ref _queuedRemoteCursorImage, null);
    }

    private void ApplyQueuedRemoteCursorImage()
    {
        var frame = Interlocked.Exchange(ref _queuedRemoteCursorImage, null);
        if (frame == null || _isClosed || _remoteSessionEnded || !UsesLocalCursor) return;
        _remoteImageSource = frame;
        _remoteCursorRaster = frame.Pixels.Length > 0 ? new RemoteCursorRaster(frame) : null;
        RefreshRemoteCursorImage(force: true);
    }

    private void RefreshRemoteCursorImage(bool force = false)
    {
        if (_remoteImageSource is not { } frame || _isClosed || _remoteSessionEnded || !UsesLocalCursor) return;
        bool useRemoteBitmap = _remoteCursorRaster != null;
        if (_remoteCursorRaster is { } raster)
        {
            uint dpi = _hwnd != IntPtr.Zero ? GetDpiForWindow(_hwnd) : 96u;
            var size = raster.DisplaySize(dpi);
            if (!force && size == _remoteImageSize) return;
            int sourceWidth = frame.Width, sourceHeight = frame.Height;
            frame = raster.Render(size.Width, size.Height, out var filter);
            var info = (sourceWidth, sourceHeight, raster.InkWidth, raster.InkHeight,
                frame.Width, frame.Height, dpi, raster.Format, filter);
            long now = Environment.TickCount64;
            if (info != _lastCursorScale && (_lastCursorScaleLog == 0 || now - _lastCursorScaleLog >= 500))
            {
                _lastCursorScale = info;
                _lastCursorScaleLog = now;
                App.Engine.Logging.Info($"Client cursor {sourceWidth}x{sourceHeight} -> " +
                    $"{frame.Width}x{frame.Height} ink={raster.InkWidth}x{raster.InkHeight} " +
                    $"format={raster.Format} partial={raster.PartialAlpha} hot={frame.HotX},{frame.HotY} " +
                    $"dpi={dpi} filter={filter} mode={_mouseMode}");
            }
        }
        else if (!force) return;

        _remoteImageSize = useRemoteBitmap ? (frame.Width, frame.Height) : default;
        var previousHandle = _remoteImageHCursor;
        ReleaseInputBitmap();
        _remoteImageHCursor = !useRemoteBitmap ? IntPtr.Zero :
            Win32CursorHelper.CreateBitmapCursor(frame.Pixels, frame.Width, frame.Height, frame.HotX, frame.HotY,
                frame.HasColor);
        ApplyRemoteCursorShapeToSurface();
        Win32CursorHelper.DestroyCursorHandle(previousHandle);
    }

    private void ActivateVideoCursor(IntPtr handle)
    {
        if (handle == IntPtr.Zero) return;
        _activeRemoteCursor = handle;
        TrySetVideoCursor(_hwnd);
        QueueVideoCursorRefresh();
    }

    private void QueueVideoCursorRefresh()
    {
        if (_activeRemoteCursor == IntPtr.Zero || _videoCursorRefreshPending || _isClosed || _remoteSessionEnded) return;
        _videoCursorRefreshPending = DispatcherQueue.TryEnqueue(() =>
        {
            _videoCursorRefreshPending = false;
            if (_activeRemoteCursor == IntPtr.Zero || !CanUseRemoteCursor || _isCursorCaptured ||
                !TrySampleCurrentCursorNorm(out _, out _, out var hovered)) return;
            if (!SubclassedWindows.ContainsKey(hovered)) EnsureChildHwndsSubclassed();
            if (!SubclassedWindows.ContainsKey(hovered) || !PostVideoCursorRefresh(hovered))
                TrySetVideoCursor(_hwnd);
        });
    }

    private bool TrySetVideoCursor(IntPtr hwnd)
    {
        if (_activeRemoteCursor == IntPtr.Zero || !CanUseRemoteCursor || _isCursorCaptured ||
            !TrySampleCurrentCursorNorm(out _, out _, out var hovered) ||
            (hwnd != _hwnd && hwnd != hovered)) return false;
        lock (_videoCursorLock)
        {
            IntPtr handle = _activeRemoteCursor;
            if (handle == IntPtr.Zero) return false;
            if (!Win32CursorHelper.IsCurrentCursor(handle)) SetCursor(handle);
            return true;
        }
    }

    private void ClearRemoteCursorImage()
    {
        ReleaseInputBitmap();
        Interlocked.Exchange(ref _queuedRemoteCursorImage, null);
        _remoteImageSource = null;
        _remoteCursorRaster = null;
        _lastCursorScale = default;
        _lastCursorScaleLog = 0;
        _remoteImageSize = default;
        lock (_videoCursorLock) _activeRemoteCursor = IntPtr.Zero;
        Win32CursorHelper.DestroyCursorHandle(Interlocked.Exchange(ref _remoteImageHCursor, IntPtr.Zero));
    }

    private void ReleaseCursorCapture(bool manualPause)
    {
        if (manualPause)
        {
            _userPausedVirtualCapture = true;
            if (_smartMousePointerCaptured) ReleaseHeldRemoteInput(includeKeys: false);
        }

        ReleaseCursorCaptureWin32();
        SyncOsdHitTesting();
        ApplyRemoteCursorShapeToSurface();
        RootSessionGrid.CustomCursor = null;
        UpdateMouseModeStatusLabel();
    }

    private const int NetworkSampleTimeoutMs = 2_000;
    private const int NetworkWarningWindowMs = 4_000;
    private const int NetworkRecoveryMs = 6_000;
    private readonly Queue<long> _poorNetworkSamples = new();
    private bool _linkInterrupted;
    private long _linkInterruptedSince;
    private bool _weakNetwork;
    private bool _weakNetworkDismissed;
    private long _lastPoorNetworkTick;
    private long _lastNetworkQualityTick;
    private double _networkBaselineRttMs;

    private void ShowBandwidthNotice()
    {
        if (_isClosed || _remoteSessionEnded || _linkInterrupted || _weakNetworkDismissed ||
            _bandwidthNoticeTimer.IsRunning || !App.Engine.SettingsService.Settings.ShowConnectionWarnings) return;
        _poorNetworkSamples.Clear();
        _weakNetwork = false;
        WeakNetworkText.Text = LocalizationService.GetString("Session_BandwidthDropNotice");
        WeakNetworkBanner.Visibility = Visibility.Visible;
        _bandwidthNoticeTimer.Start();
    }

    private void HideBandwidthNotice()
    {
        _bandwidthNoticeTimer.Stop();
        if (_isClosed) return;
        WeakNetworkBanner.Visibility = Visibility.Collapsed;
        WeakNetworkText.Text = LocalizationService.GetString("Session_WeakNetworkNotice");
    }

    private void ObserveNetworkQuality(in OsmiumClientStats stats, long sampleTick, bool routeChanged)
    {
        if ((routeChanged || _linkInterrupted) && _bandwidthNoticeTimer.IsRunning) HideBandwidthNotice();
        if (sampleTick <= _lastNetworkQualityTick) return;
        long sampleInterval = sampleTick - _lastNetworkQualityTick;
        if (routeChanged || _linkInterrupted || sampleInterval > NetworkSampleTimeoutMs)
        {
            _poorNetworkSamples.Clear();
            _weakNetwork = false;
            _lastPoorNetworkTick = 0;
            _lastNetworkQualityTick = 0;
            _networkBaselineRttMs = 0;
            sampleInterval = 0;
        }
        if (_linkInterrupted || (stats.RttMs == 0 && stats.ReceivedPackets == 0 && stats.LinkSilentMs == 0)) return;
        _lastNetworkQualityTick = sampleTick;

        double rttMs = stats.RttMs;
        bool latencySpike = false;
        if (rttMs > 0)
        {
            if (_networkBaselineRttMs == 0 || rttMs < _networkBaselineRttMs)
                _networkBaselineRttMs = rttMs;
            else
                _networkBaselineRttMs = Math.Min(rttMs, _networkBaselineRttMs + sampleInterval * 0.002);
            latencySpike = rttMs - _networkBaselineRttMs >= Math.Max(35, _networkBaselineRttMs * 0.5);
        }

        while (_poorNetworkSamples.TryPeek(out long tick) && sampleTick - tick > NetworkWarningWindowMs)
            _poorNetworkSamples.Dequeue();

        if (_hostStatus.BandwidthDrop || _bandwidthNoticeTimer.IsRunning) return;
        bool poorQuality = latencySpike || rttMs >= 150 || stats.PacketLossPercent >= 3.0 ||
            (rttMs >= 100 && stats.PacketLossPercent >= 2.0) || stats.LinkSilentMs >= 600;
        if (poorQuality)
        {
            _lastPoorNetworkTick = sampleTick;
            _poorNetworkSamples.Enqueue(sampleTick);
            if (_poorNetworkSamples.Count >= 3 || stats.LinkSilentMs >= 1000)
                _weakNetwork = true;
        }
        else if (_weakNetwork && sampleTick - _lastPoorNetworkTick >= NetworkRecoveryMs)
        {
            _weakNetwork = false;
        }
    }


    private void UpdateLinkInterruptionNotice(int silentMs, int route)
    {
        long now = Environment.TickCount64;
        if (!_linkInterrupted)
        {
            if (silentMs < 2000) return;

            _linkInterruptedSince = now - silentMs;
            _linkInterrupted = true;
            _smartMouseStatus = null;
            ReleaseHeldRemoteInput(includeKeys: true);
            SyncKeyboardHookAndCursorCapture();
        }

        if (silentMs < 1000)
        {
            _linkInterrupted = false;
            SyncKeyboardHookAndCursorCapture();
            ShowTopToast(LocalizationService.GetString("Session_ToastLinkRestored"));
            return;
        }

        int recoveryLimit = route switch
        {
            1 => 5000,
            4 => CloudRelayTransport.RecoveryTimeoutSeconds * 1000,
            _ when _relaySwitchPending => 30000,
            _ when Continuation?.Recovery.RecentlyChanged == true => 8000,
            _ => 18000
        };
        if (silentMs >= recoveryLimit && RecoverInterruptedStream()) return;
        long elapsedSeconds = (now - _linkInterruptedSince) / 1000;
        int limitSeconds = route == 4 ? CloudRelayTransport.RecoveryTimeoutSeconds :
            _launchArgs.AutomaticVideoRecovery && App.Engine.SettingsService.Settings.AutomaticRelayFallback ? 35 : 20;
        if (elapsedSeconds >= limitSeconds)
        {
            HandleRemoteSessionEnded(LocalizationService.Format("Session_LinkLostReason", limitSeconds));
            return;
        }

        ShowTopToast(LocalizationService.Format("Session_ToastLinkInterruptedFmt", elapsedSeconds));
    }

    private bool _topToastHiding;
    private bool _relaySwitchPending;
    private int CurrentVideoRoute => _latestStats.TransportRoute > 0
        ? _latestStats.TransportRoute : _launchArgs.TransportRoute;
    private bool IsUsingVideoRelay => CurrentVideoRoute == 4;
    private bool IsLanVideo => _launchArgs.IsLan || CurrentVideoRoute == 1;

    private IReadOnlyList<SelectableNetworkAdapter> _cachedSessionAdapters = [];
    private int _sessionAdapterRefreshVersion;

    private void RefreshNetworkAdapterMenu()
    {
        RenderNetworkAdapterMenu();
        int version = Interlocked.Increment(ref _sessionAdapterRefreshVersion);
        _ = Task.Run(LanNetwork.GetSelectableAdapters).ContinueWith(t =>
        {
            if (t.IsFaulted) return;
            var adapters = t.Result;
            DispatcherQueue.TryEnqueue(() =>
            {
                if (_isClosed || version != _sessionAdapterRefreshVersion) return;
                _cachedSessionAdapters = adapters;
                RenderNetworkAdapterMenu();
            });
        });
    }

    private void RenderNetworkAdapterMenu()
    {
        if (MenuSubNetworkAdapter == null) return;
        var s = App.Engine.SettingsService.Settings;
        bool isAuto = s.NetworkAdapterPolicy == NetworkAdapterPolicy.Auto ||
                      string.IsNullOrWhiteSpace(s.PreferredNetworkAdapterId);
        bool isStrict = s.NetworkAdapterPolicy == NetworkAdapterPolicy.OnlySelected &&
                        !string.IsNullOrWhiteSpace(s.PreferredNetworkAdapterId);

        MenuSubNetworkAdapter.Items.Clear();

        var autoItem = new RadioMenuFlyoutItem
        {
            Text = LocalizationService.GetString("Session_NetworkAdapterAuto"),
            GroupName = "SessionNetAdapter",
            IsChecked = isAuto
        };
        autoItem.Click += (_, _) => SelectInSessionNetworkAdapter(null, LocalizationService.GetString("Session_NetworkAdapterAuto"));
        MenuSubNetworkAdapter.Items.Add(autoItem);

        MenuSubNetworkAdapter.Items.Add(new MenuFlyoutSeparator());

        var strictItem = new ToggleMenuFlyoutItem
        {
            Text = LocalizationService.GetString("Session_NetworkAdapterStrict"),
            IsChecked = isStrict,
            IsEnabled = !isAuto
        };
        strictItem.Click += (_, _) => ToggleInSessionAdapterStrict(strictItem.IsChecked);
        MenuSubNetworkAdapter.Items.Add(strictItem);

        if (_cachedSessionAdapters.Count > 0 || !isAuto)
        {
            MenuSubNetworkAdapter.Items.Add(new MenuFlyoutSeparator());
        }

        string physTag = LocalizationService.GetString("Session_NetworkAdapterPhysicalTag");
        string virtTag = LocalizationService.GetString("Session_NetworkAdapterVirtualTag");
        bool matchedSaved = isAuto;

        foreach (var nic in _cachedSessionAdapters)
        {
            bool selected = !isAuto && string.Equals(nic.Id, s.PreferredNetworkAdapterId, StringComparison.OrdinalIgnoreCase);
            if (selected) matchedSaved = true;
            string tag = nic.IsVirtual ? virtTag : physTag;
            string label = $"[{tag}] {nic.Name} ({nic.Ipv4})";
            var item = new RadioMenuFlyoutItem
            {
                Text = label,
                GroupName = "SessionNetAdapter",
                IsChecked = selected
            };
            string capturedId = nic.Id;
            string capturedName = nic.Name;
            item.Click += (_, _) => SelectInSessionNetworkAdapter(capturedId, capturedName);
            MenuSubNetworkAdapter.Items.Add(item);
        }

        if (!matchedSaved && !string.IsNullOrWhiteSpace(s.PreferredNetworkAdapterId))
        {
            var offlineItem = new RadioMenuFlyoutItem
            {
                Text = $"{s.PreferredNetworkAdapterId} ({LocalizationService.GetString("Set_PreferredAdapterOffline")})",
                GroupName = "SessionNetAdapter",
                IsChecked = true,
                IsEnabled = false
            };
            MenuSubNetworkAdapter.Items.Add(offlineItem);
        }
    }

    private void SelectInSessionNetworkAdapter(string? adapterId, string displayLabel)
    {
        if (_isClosed || _remoteSessionEnded) return;
        var s = App.Engine.SettingsService.Settings;
        var nextPolicy = string.IsNullOrWhiteSpace(adapterId)
            ? NetworkAdapterPolicy.Auto
            : (s.NetworkAdapterPolicy == NetworkAdapterPolicy.OnlySelected
                ? NetworkAdapterPolicy.OnlySelected
                : NetworkAdapterPolicy.PreferSelected);
        string nextId = string.IsNullOrWhiteSpace(adapterId) ? string.Empty : adapterId;

        bool unchanged = s.NetworkAdapterPolicy == nextPolicy &&
                         string.Equals(s.PreferredNetworkAdapterId, nextId, StringComparison.OrdinalIgnoreCase);
        if (unchanged) return;

        s.NetworkAdapterPolicy = nextPolicy;
        s.PreferredNetworkAdapterId = nextId;
        App.Engine.SettingsService.SaveSettings();
        App.Engine.ApplyNetworkPreferences();
        RenderNetworkAdapterMenu();
        TriggerInSessionAdapterReconnect(displayLabel);
    }

    private void ToggleInSessionAdapterStrict(bool strict)
    {
        if (_isClosed || _remoteSessionEnded) return;
        var s = App.Engine.SettingsService.Settings;
        if (string.IsNullOrWhiteSpace(s.PreferredNetworkAdapterId)) return;

        var nextPolicy = strict ? NetworkAdapterPolicy.OnlySelected : NetworkAdapterPolicy.PreferSelected;
        if (s.NetworkAdapterPolicy == nextPolicy) return;

        s.NetworkAdapterPolicy = nextPolicy;
        App.Engine.SettingsService.SaveSettings();
        App.Engine.ApplyNetworkPreferences();
        RenderNetworkAdapterMenu();

        string label = _cachedSessionAdapters
            .FirstOrDefault(a => string.Equals(a.Id, s.PreferredNetworkAdapterId, StringComparison.OrdinalIgnoreCase))
            ?.Name ?? s.PreferredNetworkAdapterId;
        TriggerInSessionAdapterReconnect(label);
    }

    private void TriggerInSessionAdapterReconnect(string displayLabel)
    {
        if (Continuation is { } state && !_launchArgs.RelayOnly)
        {
            state.Recovery.RouteSelection = SessionRouteSelection.Automatic;
            state.Recovery.Stable();
            ShowTopToast(LocalizationService.Format("Session_ToastSwitchingAdapterFmt", displayLabel), persistent: true);
            if (RecoverInterruptedStream()) return;
        }

        ShowTopToast(LocalizationService.Format("Session_ToastAdapterSavedNextFmt", displayLabel));
    }

    private void UpdateRelayMenuItems()
    {
        UseRelayMenuItem.Visibility = IsLanVideo ? Visibility.Collapsed : Visibility.Visible;
        UseRelayMenuItem.IsChecked = IsUsingVideoRelay;
        UseRelayMenuItem.IsEnabled = !IsLanVideo && !_relaySwitchPending;
        AutomaticRelayFallbackMenuItem.Visibility = !IsLanVideo && _launchArgs.CanAutomaticallyUseRelay &&
            !_videoRoutePinned
            ? Visibility.Visible : Visibility.Collapsed;
        AutomaticRelayFallbackMenuItem.IsChecked = App.Engine.SettingsService.Settings.AutomaticRelayFallback;
    }

    private void AutomaticRelayFallbackMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (_isClosed || _remoteSessionEnded || IsLanVideo || _videoRoutePinned || !_launchArgs.CanAutomaticallyUseRelay) return;
        App.Engine.Coordinator.SetAutomaticRelayFallback(AutomaticRelayFallbackMenuItem.IsChecked);
        UpdateRelayMenuItems();
    }

    private async void UseRelayMenuItem_Click(object sender, RoutedEventArgs e)
    {
        bool preferRelay = UseRelayMenuItem.IsChecked;
        UseRelayMenuItem.IsChecked = IsUsingVideoRelay;
        if (_isClosed || _remoteSessionEnded || _relaySwitchPending || IsLanVideo) return;
        if (!preferRelay && IsUsingVideoRelay)
        {
            await LeaveVideoRelayAsync();
            return;
        }

        _relaySwitchPending = true;
        UseRelayMenuItem.IsEnabled = false;
        UseRelayMenuItem.Text = LocalizationService.GetString("Session_RelaySwitching");
        bool applied = false;
        try
        {
            int state = NativeMethods.Osmium_SetTransportRelayPreference(_launchArgs.Transport, preferRelay ? 1 : 0);
            if (preferRelay && state != 4 && _launchArgs.GetVideoRelayInfo?.Invoke() != null)
            {
                ShowTopToast(UseRelayMenuItem.Text, persistent: true);
                for (int attempt = 0; attempt < 12 && state != 4; ++attempt)
                {
                    await Task.Delay(250);
                    if (_isClosed || _remoteSessionEnded || IsLanVideo) return;
                    state = NativeMethods.Osmium_SetTransportRelayPreference(_launchArgs.Transport, 1);
                }
                applied = state == 4;
            }
            else if (preferRelay && state == 1 && _launchArgs.RequestRelaySwitchAsync is { } request)
            {
                ShowTopToast(UseRelayMenuItem.Text, persistent: true);
                applied = await request();
            }
            else
            {
                applied = preferRelay ? state == 4 : state != 0;
            }
            if (_isClosed || _remoteSessionEnded) return;
            if (preferRelay)
            {
                applied = NativeMethods.Osmium_GetTransportRoute(_launchArgs.Transport) == 4;
                if (!applied) NativeMethods.Osmium_SetTransportRelayPreference(_launchArgs.Transport, 0);
                else PinVideoRoute(SessionRouteSelection.Relay);
            }
        }
        catch (EntryPointNotFoundException)
        {
        }
        finally
        {
            _relaySwitchPending = false;
            if (!_isClosed && !_remoteSessionEnded)
            {
                UpdateRelayMenuItems();
                UseRelayMenuItem.Text = LocalizationService.GetString("Session_UseRelay");
                if (preferRelay)
                    ShowTopToast(LocalizationService.GetString(applied ? "Session_RelaySwitched" : "Session_RelaySwitchFailed"));
            }
        }
    }

    private bool _videoRoutePinned;

    private void PinVideoRoute(SessionRouteSelection selection)
    {
        _videoRoutePinned = true;
        _launchArgs.PinVideoRoute?.Invoke(selection);
        if (Continuation != null) Continuation.Recovery.RouteSelection = selection;
    }

    private async Task LeaveVideoRelayAsync()
    {
        _relaySwitchPending = true;
        UseRelayMenuItem.IsEnabled = false;
        UseRelayMenuItem.Text = LocalizationService.GetString("Session_DirectSwitching");
        ShowTopToast(UseRelayMenuItem.Text, persistent: true);
        bool switched = false;
        try
        {
            _launchArgs.ArmDirectUpgrade?.Invoke();
            int route = NativeMethods.Osmium_SetTransportRelayPreference(_launchArgs.Transport, 3);
            for (int attempt = 0; attempt < 80 && route == 4; ++attempt)
            {
                await Task.Delay(250);
                if (_isClosed || _remoteSessionEnded) return;
                route = NativeMethods.Osmium_GetTransportRoute(_launchArgs.Transport);
            }
            switched = route is not (0 or 4);
            if (switched) PinVideoRoute(SessionRouteSelection.Direct);
            else if (_videoRoutePinned || _launchArgs.RelayOnly)
                NativeMethods.Osmium_SetTransportRelayPreference(_launchArgs.Transport, 1);
        }
        catch (EntryPointNotFoundException)
        {
        }
        finally
        {
            _relaySwitchPending = false;
            if (!_isClosed && !_remoteSessionEnded)
            {
                UpdateRelayMenuItems();
                UseRelayMenuItem.Text = LocalizationService.GetString("Session_UseRelay");
                ShowTopToast(LocalizationService.GetString(switched ? "Session_DirectSwitched" : "Session_DirectSwitchFailed"));
            }
        }
    }

    private void ShowWindowsFpsLimitNotice()
    {
        if (!_firstVideoFrameSeen || _remoteSessionEnded || WaitingForDisplaySwitch) return;
        int requestedFps = GetViewedSessionVirtualDisplay(_hostStatus)?.RefreshRate ?? _currentFps;
        var limit = _hostStatus.WindowsFpsLimit;
        if (limit == null || limit.Max <= 0 || limit.Requested <= limit.Max || limit.Requested != requestedFps)
        {
            _shownWindowsFpsLimit = null;
            return;
        }
        if (limit == _shownWindowsFpsLimit) return;
        _shownWindowsFpsLimit = limit;
        ShowTopToast(LocalizationService.Format("Session_ToastWindowsFpsLimitFmt", limit.Requested, limit.Max));
    }

    private void ShowTopToast(string text) => ShowTopToast(text, persistent: false);

    private void ShowTopToast(string text, bool persistent)
    {
        _toastHideTimer.Stop();
        TopToastText.Text = text;
        if (TopToastBanner.Visibility == Visibility.Visible && !_topToastHiding)
        {
            if (!persistent) _toastHideTimer.Start();
            return;
        }

        _topToastHiding = false;
        _toastStoryboard?.Stop();
        _toastStoryboard = null;

        if (TopToastBanner.Visibility != Visibility.Visible)
        {
            TopToastTranslate.Y = -72;
            TopToastBanner.Opacity = 0;
            TopToastBanner.Visibility = Visibility.Visible;
        }

        var sb = new Storyboard();
        var slideIn = new DoubleAnimation
        {
            From = TopToastTranslate.Y,
            To = 0,
            Duration = new Duration(TimeSpan.FromMilliseconds(260)),
            EasingFunction = new ExponentialEase { Exponent = 5, EasingMode = EasingMode.EaseOut }
        };
        Storyboard.SetTarget(slideIn, TopToastTranslate);
        Storyboard.SetTargetProperty(slideIn, "Y");

        var fadeIn = new DoubleAnimation
        {
            From = TopToastBanner.Opacity,
            To = 1.0,
            Duration = new Duration(TimeSpan.FromMilliseconds(180)),
            EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut }
        };
        Storyboard.SetTarget(fadeIn, TopToastBanner);
        Storyboard.SetTargetProperty(fadeIn, "Opacity");

        sb.Children.Add(slideIn);
        sb.Children.Add(fadeIn);
        _toastStoryboard = sb;
        sb.Completed += (_, _) =>
        {
            if (ReferenceEquals(_toastStoryboard, sb))
            {
                TopToastTranslate.Y = 0;
                TopToastBanner.Opacity = 1.0;
                _toastStoryboard = null;
            }
        };
        sb.Begin();

        if (!persistent) _toastHideTimer.Start();
    }

    private void HideTopToastAnimated()
    {
        if (_isClosed || _topToastHiding || TopToastBanner.Visibility != Visibility.Visible) return;
        _topToastHiding = true;
        _toastStoryboard?.Stop();

        var sb = new Storyboard();
        var slideOut = new DoubleAnimation
        {
            From = TopToastTranslate.Y,
            To = -72,
            Duration = new Duration(TimeSpan.FromMilliseconds(220)),
            EasingFunction = new CubicEase { EasingMode = EasingMode.EaseIn }
        };
        Storyboard.SetTarget(slideOut, TopToastTranslate);
        Storyboard.SetTargetProperty(slideOut, "Y");

        var fadeOut = new DoubleAnimation
        {
            From = TopToastBanner.Opacity,
            To = 0.0,
            Duration = new Duration(TimeSpan.FromMilliseconds(180)),
            EasingFunction = new CubicEase { EasingMode = EasingMode.EaseIn }
        };
        Storyboard.SetTarget(fadeOut, TopToastBanner);
        Storyboard.SetTargetProperty(fadeOut, "Opacity");

        sb.Children.Add(slideOut);
        sb.Children.Add(fadeOut);
        _toastStoryboard = sb;
        sb.Completed += (_, _) =>
        {
            if (!ReferenceEquals(_toastStoryboard, sb)) return;
            _toastStoryboard = null;
            _topToastHiding = false;
            TopToastTranslate.Y = -72;
            TopToastBanner.Opacity = 0;
            TopToastBanner.Visibility = Visibility.Collapsed;
        };
        sb.Begin();
    }

    private void UiTimer_Tick(DispatcherQueueTimer sender, object args)
    {
        if (_isClosed || _remoteSessionEnded || CheckStreamHealth()) return;
        UpdateDesktopPair();
        CheckSessionVirtualDisplayRequestTimeout();
        if (WaitingForDisplaySwitch && Environment.TickCount64 >= _displaySwitchDeadline && !_desktopPairRequested)
        {
            int active = _hostStatus.ActiveDisplayIndex;
            var fallback = FindAvailableDisplay(_displaySwitchOrigin, _displaySwitchOriginKey);
            bool onTarget = IsActiveDisplay(_hostStatus, _pendingDisplaySwitchIndex, _pendingDisplaySwitchKey);
            bool onOrigin = IsActiveDisplay(_hostStatus, _displaySwitchOrigin, _displaySwitchOriginKey);
            bool validFrame = HasPresentedSwitchFrame(_hostStatus, onOrigin) &&
                              (onOrigin || onTarget || _pendingDisplaySwitchKey == null || active == fallback?.Index);
            if (active >= 0 && _latestStats.ActiveDisplayIndex == active && validFrame)
            {
                // Keep the target for late confirmation if the host stayed on another usable display.
                if (onTarget) ConfirmDisplaySwitch(_hostStatus);
                else Volatile.Write(ref _displaySwitchDeadline, 0);
                SyncHostDisplaySettingsMenu();
            }
            else if (fallback != null &&
                     (fallback.Index != _pendingDisplaySwitchIndex || fallback.DisplayKey != _pendingDisplaySwitchKey))
            {
                SwitchToHostDisplay(fallback.Index, remember: false);
            }
        }
        bool isOurFgNow = _hwnd != IntPtr.Zero && IsSessionWindowForeground(out _);
        if (_isWindowFocused != isOurFgNow)
        {
            _isWindowFocused = isOurFgNow;
            SyncKeyboardHookAndCursorCapture();
        }
        else if (ShouldCaptureCursorNow != _isCursorCaptured)
        {
            SyncKeyboardHookAndCursorCapture();
        }
        else
        {
            SyncSessionKeyboardCapture();
        }

        if (_firstVideoFrameSeen && !_sessionMutuallyEstablished && !_remoteSessionEnded &&
            Environment.TickCount64 - _lastConfirmRetryTickMs >= 2000)
        {
            _lastConfirmRetryTickMs = Environment.TickCount64;
            _ = App.Engine.Coordinator.ConfirmClientSessionAsync(_launchArgs.SessionId);
        }

        UpdateOsdDisplay();
    }

    private void DismissWeakNetwork_Click(object sender, RoutedEventArgs e)
    {
        _weakNetworkDismissed = true;
        _bandwidthNoticeTimer.Stop();
        WeakNetworkBanner.Visibility = Visibility.Collapsed;
    }

    // On-screen numbers show the mean of the samples taken over the previous two seconds.
    private const long OsdReadoutWindowMs = 2000;
    private bool _osdReadoutsHeld;
    private long _osdReadoutWindowStart;
    private int _osdSampleCount;
    private int _osdRttSampleCount;
    private double _osdFpsSum, _osdBitrateSum, _osdDecodeSum, _osdLossSum, _osdRttSum;
    private double _osdFps, _osdBitrate, _osdDecode, _osdLoss;
    private uint _osdRtt;

    private string HttpProtocolLabel(int route, bool compact = false)
    {
        string? protocol = _launchArgs.GetSignalingProtocol?.Invoke();
        string signal = string.IsNullOrEmpty(protocol) ? string.Empty :
            LocalizationService.Format("Session_OsdSignalHttp", protocol);
        if (route != 4 || _launchArgs.GetVideoRelayInfo?.Invoke() is not { Protocol.Length: > 0 } relay)
            return signal;
        string media = LocalizationService.Format("Session_OsdRelayHttp", relay.Protocol);
        return compact || signal.Length == 0 ? media : media + Environment.NewLine + signal;
    }

    private void AccumulateOsdReadouts(in OsmiumClientStats stats, long tick)
    {
        ++_osdSampleCount;
        _osdFpsSum += stats.Fps;
        _osdBitrateSum += stats.BitrateMbps;
        _osdDecodeSum += stats.DecodeLatencyMs;
        _osdLossSum += stats.PacketLossPercent;
        if (stats.RttMs > 0 && stats.LinkSilentMs < 1500)
        {
            ++_osdRttSampleCount;
            _osdRttSum += stats.RttMs;
        }
        if (_osdReadoutsHeld && tick - _osdReadoutWindowStart < OsdReadoutWindowMs) return;

        _osdFps = _osdFpsSum / _osdSampleCount;
        _osdBitrate = _osdBitrateSum / _osdSampleCount;
        _osdDecode = _osdDecodeSum / _osdSampleCount;
        _osdLoss = _osdLossSum / _osdSampleCount;
        _osdRtt = _osdRttSampleCount == 0 ? 0 : (uint)Math.Round(_osdRttSum / _osdRttSampleCount);
        _osdReadoutsHeld = true;
        _osdReadoutWindowStart = tick;
        _osdSampleCount = _osdRttSampleCount = 0;
        _osdFpsSum = _osdBitrateSum = _osdDecodeSum = _osdLossSum = _osdRttSum = 0;
    }

    private void ApplyOsdReadouts(ref OsmiumClientStats stats)
    {
        if (!_osdReadoutsHeld) return;
        stats.Fps = _osdFps;
        stats.BitrateMbps = _osdBitrate;
        stats.DecodeLatencyMs = _osdDecode;
        stats.PacketLossPercent = _osdLoss;
        stats.RttMs = _osdRtt;
    }

    private void UpdateOsdDisplay()
    {
        if (_isClosed || IsWindowMinimizedOrHidden()) return;
        var s = _latestStats;
        ApplyOsdReadouts(ref s);
        bool showWeakNetwork = _weakNetwork && !_hostStatus.BandwidthDrop &&
            Environment.TickCount64 - _lastNetworkQualityTick <= NetworkSampleTimeoutMs;
        WeakNetworkBanner.Visibility = App.Engine.SettingsService.Settings.ShowConnectionWarnings &&
            (_bandwidthNoticeTimer.IsRunning || showWeakNetwork) && !_weakNetworkDismissed &&
            !_remoteSessionEnded && !_linkInterrupted
            ? Visibility.Visible
            : Visibility.Collapsed;
        int route = s.TransportRoute > 0 ? s.TransportRoute : _launchArgs.TransportRoute;
        string routeLabel = FormatSessionRouteLabel(route, in s);
        TitleNetworkPanel.Visibility = _remoteSessionEnded ? Visibility.Collapsed : Visibility.Visible;
        if (!_remoteSessionEnded)
        {
            TitleLatencyText.Text = $"{s.RttMs} ms";
            TitleBitrateText.Text = $"{s.BitrateMbps:F2} Mbps";
            TitlePacketLossText.Text = LocalizationService.Format("Session_TitlePacketLossFmt", s.PacketLossPercent);
            TitleFpsText.Text = $"{s.Fps:F1} FPS";
            TitleRouteText.Text = routeLabel;
        }

        if (OsdOverlayBorder.Visibility != Visibility.Visible) return;

        var elapsed = _sessionClock.Elapsed;
        string elapsedStr = $"{(int)elapsed.TotalHours:00}:{elapsed.Minutes:00}:{elapsed.Seconds:00}";
        int natW = s.NativeWidth > 0 ? s.NativeWidth : _hostStatus.NativeWidth;
        int natH = s.NativeHeight > 0 ? s.NativeHeight : _hostStatus.NativeHeight;
        int vidW = s.VideoWidth > 0 ? s.VideoWidth : natW;
        int vidH = s.VideoHeight > 0 ? s.VideoHeight : natH;

        OsdConnTypeText.Text = LocalizationService.Format("Session_OsdConnTypeFmt", routeLabel);
        OsdHttpText.Text = HttpProtocolLabel(route);
        OsdHttpText.Visibility = OsdHttpText.Text.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
        OsdLatencyText.Text = LocalizationService.Format("Session_OsdLatencyFmt", s.RttMs);
        OsdNativeResText.Text = LocalizationService.Format("Session_OsdNativeResFmt", natW, natH);
        OsdStreamResText.Text = LocalizationService.Format("Session_OsdStreamResFmt", vidW, vidH);
        OsdFpsText.Text = LocalizationService.Format("Session_OsdFpsFmt", $"{s.Fps:F1}");
        OsdBitrateText.Text = LocalizationService.Format("Session_OsdBitrateFmt", $"{s.BitrateMbps:F2}");
        OsdDurationText.Text = LocalizationService.Format("Session_OsdDurationFmt", elapsedStr);

        var detail = App.Engine.SettingsService.Settings.OsdDetailLevel;
        if (detail == OsdDetailLevel.Compact)
        {
            OsdStreamResText.Visibility = Visibility.Collapsed;
            OsdPacketLossText.Visibility = Visibility.Collapsed;
            OsdDecodeText.Visibility = Visibility.Collapsed;
            OsdCodecText.Visibility = Visibility.Collapsed;
            OsdMouseText.Visibility = Visibility.Collapsed;
            OsdPeerText.Visibility = Visibility.Collapsed;
        }
        else if (detail == OsdDetailLevel.Standard)
        {
            OsdStreamResText.Visibility = Visibility.Visible;
            OsdPacketLossText.Visibility = Visibility.Visible;
            OsdPacketLossText.Text = LocalizationService.Format("Session_OsdPacketLossSimpleFmt",
                $"{s.PacketLossPercent:F2}", s.DroppedFrames);
            OsdDecodeText.Visibility = Visibility.Collapsed;
            OsdCodecText.Visibility = Visibility.Collapsed;
            OsdMouseText.Visibility = Visibility.Collapsed;
            OsdPeerText.Visibility = Visibility.Collapsed;
        }
        else
        {
            OsdStreamResText.Visibility = Visibility.Visible;
            OsdPacketLossText.Visibility = Visibility.Visible;
            OsdPacketLossText.Text = LocalizationService.Format("Session_OsdPacketLossDetailedFmt",
                $"{s.PacketLossPercent:F2}", s.LostPackets, s.ReceivedPackets + s.LostPackets, s.DroppedFrames);
            OsdDecodeText.Visibility = Visibility.Visible;
            OsdDecodeText.Text = LocalizationService.Format("Session_OsdDecodeFmt", $"{s.DecodeLatencyMs:F1}");
            OsdCodecText.Visibility = Visibility.Visible;
            string hdrTag = s.EnableHdr != 0 ? "HDR10" : "SDR";
            string cFmt = s.EnableYuv444 != 0 ? "YUV444" : "YUV420";
            OsdCodecText.Text = LocalizationService.Format("Session_OsdCodecFmt",
                string.IsNullOrEmpty(s.CodecName) ? "--" : s.CodecName,
                string.IsNullOrEmpty(s.DecoderName) ? "--" : s.DecoderName, hdrTag, cFmt);
            OsdMouseText.Visibility = Visibility.Visible;
            string mText = _mouseMode switch
            {
                1 => LocalizationService.GetString("Session_OsdMouseVirtual"),
                2 when _smartMousePointerCaptured => LocalizationService.GetString("Session_OsdMouseSmartRelative"),
                2 when CurrentSmartMouseStatus is { Mode: SmartMouseMode.Confined } =>
                    LocalizationService.GetString("Session_OsdMouseSmartConfined"),
                2 => LocalizationService.GetString("Session_OsdMouseSmartController"),
                _ => LocalizationService.GetString("Session_OsdMouseController")
            };
            OsdMouseText.Text = LocalizationService.Format("Session_OsdMouseFmt", mText);
            OsdPeerText.Visibility = route == 4 ? Visibility.Collapsed : Visibility.Visible;
            if (route != 4)
            {
                OsdPeerText.Text = LocalizationService.Format("Session_OsdPeerFmt", s.PeerEndpoint);
            }
        }

        SyncOsdShadow();
    }

    private const long RouteAdapterCacheTtlMs = 15_000;
    private string? _cachedRoutePeerIp;
    private string? _cachedRouteLocalIp;
    private long _cachedRouteTimestampMs;
    private LanNetworkRouteInfo? _cachedRouteInfo;

    private void InvalidateRouteAdapterCache()
    {
        _cachedRoutePeerIp = null;
        _cachedRouteLocalIp = null;
        _cachedRouteTimestampMs = 0;
        _cachedRouteInfo = null;
    }

    private LanNetworkRouteInfo? GetCachedEndpointNetwork(string? peerIp, string? localIp)
    {
        long now = Environment.TickCount64;
        if (_cachedRouteTimestampMs > 0 &&
            now - _cachedRouteTimestampMs < RouteAdapterCacheTtlMs &&
            string.Equals(_cachedRoutePeerIp, peerIp, StringComparison.OrdinalIgnoreCase) &&
            string.Equals(_cachedRouteLocalIp, localIp, StringComparison.OrdinalIgnoreCase))
        {
            return _cachedRouteInfo;
        }

        var resolved = LanNetwork.DescribeEndpointNetwork(peerIp, localIp);
        _cachedRoutePeerIp = peerIp;
        _cachedRouteLocalIp = localIp;
        _cachedRouteTimestampMs = now;
        _cachedRouteInfo = resolved;
        return resolved;
    }

    private static bool TryExtractEndpointAddress(string? endpoint, out IPAddress address)
    {
        address = IPAddress.None;
        if (string.IsNullOrWhiteSpace(endpoint)) return false;
        string trimmed = endpoint.Trim();
        IPAddress? parsed = null;
        if (IPEndPoint.TryParse(trimmed, out var ep))
            parsed = ep.Address;
        else if (IPAddress.TryParse(trimmed.Trim('[', ']'), out var ip))
            parsed = ip;

        if (parsed == null) return false;
        if (parsed.IsIPv4MappedToIPv6) parsed = parsed.MapToIPv4();
        if (parsed.Equals(IPAddress.Any) || parsed.Equals(IPAddress.None) || parsed.Equals(IPAddress.IPv6Any))
            return false;

        address = parsed;
        return true;
    }

    private static bool IsOfficialSignalingServer(string? url)
    {
        if (string.IsNullOrWhiteSpace(url)) return true;
        string trimmed = url.Trim();
        if (Uri.TryCreate(trimmed, UriKind.Absolute, out var actual) &&
            Uri.TryCreate(OsmiumSettings.FixedSignalingServerUrl, UriKind.Absolute, out var official))
        {
            return string.Equals(actual.Scheme, official.Scheme, StringComparison.OrdinalIgnoreCase) &&
                   string.Equals(actual.Host, official.Host, StringComparison.OrdinalIgnoreCase) &&
                   actual.Port == official.Port;
        }

        return string.Equals(trimmed.TrimEnd('/'), OsmiumSettings.FixedSignalingServerUrl.TrimEnd('/'),
            StringComparison.OrdinalIgnoreCase);
    }

    private static string StripCidr(string? value)
    {
        if (string.IsNullOrWhiteSpace(value)) return string.Empty;
        string trimmed = value.Trim();
        int slash = trimmed.IndexOf('/');
        return slash >= 0 ? trimmed[..slash].Trim() : trimmed;
    }

    private string FormatSessionRouteLabel(int route, in OsmiumClientStats stats)
    {
        if (route == 4)
        {
            string baseLabel = LocalizationService.GetString(
                IsOfficialSignalingServer(_launchArgs.SignalingServerUrl)
                    ? "Session_RouteOfficialRelay"
                    : "Session_RouteCustomRelay");
            if (_launchArgs.GetVideoRelayInfo?.Invoke() is { } relay)
            {
                string detail = !string.IsNullOrWhiteSpace(relay.Location)
                    ? relay.Location.Trim()
                    : relay.NodeLabel?.Trim() ?? string.Empty;
                if (detail.Length > 0)
                    return $"{baseLabel} · {detail}";
            }
            return baseLabel;
        }

        string peerEp = !string.IsNullOrWhiteSpace(stats.PeerEndpoint) ? stats.PeerEndpoint : _launchArgs.ActiveEndpoint;
        bool hasPeerIp = TryExtractEndpointAddress(peerEp, out var peerIp);
        bool hasLocalIp = TryExtractEndpointAddress(stats.LocalEndpoint, out var localIp);

        if (route == 2 || (hasPeerIp && peerIp.AddressFamily == AddressFamily.InterNetworkV6))
            return LocalizationService.GetString("Session_RouteIpv6");

        string? peerIpStr = null;
        if (hasPeerIp && peerIp.AddressFamily == AddressFamily.InterNetwork)
        {
            peerIpStr = peerIp.ToString();
            var snap = App.Engine.EasyTier.GetSnapshot();
            if (snap.State == EasyTierRoomState.Running)
            {
                foreach (var peer in snap.Peers)
                {
                    if (!peer.IsLocal && string.Equals(StripCidr(peer.Ipv4), peerIpStr, StringComparison.OrdinalIgnoreCase))
                    {
                        return LocalizationService.GetString(peer.IsDirectP2p
                            ? "Session_RouteEasyTierDirect"
                            : "Session_RouteEasyTierRelay");
                    }
                }
            }
        }

        string? localIpStr = hasLocalIp && localIp.AddressFamily == AddressFamily.InterNetwork ? localIp.ToString() : null;
        var net = GetCachedEndpointNetwork(peerIpStr, localIpStr);
        if (net != null)
        {
            if (net.IsBuiltInVirtualLan)
                return LocalizationService.GetString("Session_RouteEasyTier");
            if (net.IsEasyTier)
                return LocalizationService.Format("Session_RouteEasyTierAdapterFmt", net.AdapterName);
            if (net.IsVirtual)
            {
                return string.IsNullOrWhiteSpace(net.AdapterName) ||
                       string.Equals(net.AdapterName, "CGNAT", StringComparison.OrdinalIgnoreCase)
                    ? LocalizationService.GetString("Session_RouteVirtualLan")
                    : LocalizationService.Format("Session_RouteVirtualLanFmt", net.AdapterName);
            }
            return LocalizationService.GetString("Session_RouteLan");
        }

        if (route == 1)
            return LocalizationService.GetString("Session_RouteLan");

        if (hasPeerIp && peerIp.AddressFamily == AddressFamily.InterNetwork)
        {
            if (!LanNetwork.IsPrivate(peerIp) && !LanNetwork.IsCgnat(peerIp) && !IPAddress.IsLoopback(peerIp))
                return LocalizationService.GetString("Session_RoutePublicP2p");
            if (LanNetwork.IsCgnat(peerIp))
                return LocalizationService.GetString("Session_RouteVirtualLan");
            if (LanNetwork.IsPrivate(peerIp))
                return LocalizationService.GetString(_launchArgs.IsLan ? "Session_RouteLan" : "Session_RouteDirect");
        }

        return LocalizationService.GetString("Session_RouteDirect");
    }

    private string BuildDebugSnapshotText()
    {
        var s = _latestStats;
        var elapsed = _sessionClock.Elapsed;
        string elapsedStr = $"{(int)elapsed.TotalHours:00}:{elapsed.Minutes:00}:{elapsed.Seconds:00}";
        int route = s.TransportRoute > 0 ? s.TransportRoute : _launchArgs.TransportRoute;
        string routeLabel = FormatSessionRouteLabel(route, in s);

        int natW = s.NativeWidth > 0 ? s.NativeWidth : _hostStatus.NativeWidth;
        int natH = s.NativeHeight > 0 ? s.NativeHeight : _hostStatus.NativeHeight;
        string localEp = !string.IsNullOrWhiteSpace(s.LocalEndpoint)
            ? s.LocalEndpoint
            : (s.LocalPort > 0 ? $"0.0.0.0:{s.LocalPort}" : LocalizationService.GetString("Session_LocalAutoPort"));
        var sb = new StringBuilder();
        sb.AppendLine(LocalizationService.Format("Session_DbgLineRouteFmt", routeLabel));
        var protocols = HttpProtocolLabel(route);
        if (protocols.Length > 0) sb.AppendLine(protocols);
        sb.AppendLine(LocalizationService.Format("Session_DbgLineLocalFmt", localEp));
        if (route == 4)
        {
            AppendRelayDebugLine(sb, "Session_DbgLineVideoRelayFmt", _launchArgs.GetVideoRelayInfo?.Invoke());
        }
        else
        {
            string peerEp = !string.IsNullOrWhiteSpace(s.PeerEndpoint) ? s.PeerEndpoint : _launchArgs.ActiveEndpoint;
            sb.AppendLine(LocalizationService.Format("Session_DbgLinePeerFmt", peerEp));
        }
        if (!_launchArgs.IsLan)
        {
            AppendRelayDebugLine(sb, "Session_DbgLineAudioRelayFmt", _launchArgs.GetAudioRelayInfo?.Invoke());
            sb.AppendLine(LocalizationService.Format("Session_DbgLineSigHostFmt", _launchArgs.SignalingServerHost,
                _launchArgs.SignalingServerIp));
            sb.AppendLine(LocalizationService.Format("Session_DbgLineSigUriFmt", _launchArgs.SignalingServerUrl));
        }
        sb.AppendLine(LocalizationService.Format("Session_DbgLineNativeFmt", natW, natH));
        sb.AppendLine(LocalizationService.Format("Session_DbgLineStreamFmt", s.VideoWidth, s.VideoHeight));
        sb.AppendLine(LocalizationService.Format("Session_DbgLinePerfFmt", $"{s.Fps:F1}", s.RttMs,
            $"{s.DecodeLatencyMs:F2}"));
        int hostHz = _hostStatus.Displays.FirstOrDefault(d => d.Index == _hostStatus.ActiveDisplayIndex)?.RefreshRate ??
                     0;
        int clientHz = GetSessionMonitorRefreshRate();
        sb.AppendLine(LocalizationService.Format("Session_DbgLineFpsPathFmt",
            _currentFps, _hostStatus.Fps > 0 ? _hostStatus.Fps.ToString() : "—",
            _receivedVideoFps?.ToString("F1") ?? "—",
            hostHz > 0 ? hostHz.ToString() : "—", clientHz > 0 ? clientHz.ToString() : "—",
            LocalizationService.GetString(_enableVsync ? "Common_On" : "Common_Off")));
        sb.AppendLine(LocalizationService.Format("Session_DbgLineBitrateFmt", $"{_requestedBitrateKbps / 1000.0:F1}",
            _hostStatus.BitrateKbps > 0 ? $"{_hostStatus.BitrateKbps / 1000.0:F1}" : "—", $"{s.BitrateMbps:F2}"));
        sb.AppendLine(LocalizationService.Format("Session_DbgLineDurationFmt", elapsedStr));
        sb.AppendLine(LocalizationService.Format("Session_DbgLineLossFmt", $"{s.PacketLossPercent:F2}", s.LostPackets,
            s.ReceivedPackets, s.DroppedFrames));
        sb.AppendLine(LocalizationService.Format("Session_DbgLineCodecFmt", s.CodecName, s.DecoderName,
            s.EnableHdr != 0 ? "HDR10" : "SDR", s.EnableYuv444 != 0 ? "4:4:4" : "4:2:0"));
        sb.AppendLine(LocalizationService.Format("Session_DbgLinePeripheralFmt", _mouseMode, _isCursorCaptured,
            _hostStatus.VirtualSpeakerActive, _hostStatus.VirtualMicActive));
        return sb.ToString().TrimEnd();
    }

    private RectInt32 _refreshRateDisplayBounds;
    private long _refreshRateCacheUntil;
    private int _cachedDisplayRefreshRate;

    private int GetSessionMonitorRefreshRate()
    {
        if (_appWindow == null) return 0;
        var area = DisplayArea.GetFromWindowId(_appWindow.Id, DisplayAreaFallback.Nearest);
        if (area == null) return 0;

        var bounds = area.OuterBounds;
        long now = Environment.TickCount64;
        if (now < _refreshRateCacheUntil && _refreshRateDisplayBounds.Equals(bounds))
            return _cachedDisplayRefreshRate;

        var displays = new OsmiumDisplayInfo[16];
        int count = NativeMethods.Osmium_EnumDisplays(displays, displays.Length);
        int refreshRate = 0;
        for (int i = 0; i < Math.Min(count, displays.Length); i++)
        {
            var d = displays[i];
            if (d.Left == bounds.X && d.Top == bounds.Y && d.Width == bounds.Width && d.Height == bounds.Height)
            {
                refreshRate = d.RefreshRate;
                break;
            }
        }

        _refreshRateDisplayBounds = bounds;
        _cachedDisplayRefreshRate = refreshRate;
        _refreshRateCacheUntil = now + 2000;
        return refreshRate;
    }

    private void ApplyOsdVisibilityAndDetailLayout()
    {
        OsdOverlayBorder.Visibility = App.Engine.SettingsService.Settings.ShowPerformanceOverlay
            ? Visibility.Visible
            : Visibility.Collapsed;
        UpdateOsdDisplay();
        LayoutNetworkOsd();
    }

    private void DisplayTabSwitch_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button { Tag: int idx })
        {
            SwitchToHostDisplay(idx);
        }
    }

    private void DisplayMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (sender is RadioMenuFlyoutItem { Tag: int idx })
        {
            SwitchToHostDisplay(idx);
        }
    }

    private HostStatusDisplayDto? FindAvailableDisplay(int preferred, string? key = null)
    {
        var displays = _hostStatus.Displays.Where(d => d.Index >= 0 && d.Width > 0 && d.Height > 0 &&
            d.Index != _hostStatus.SessionVirtualDisplay?.Index);
        var match = key == null ? displays.FirstOrDefault(d => d.Index == preferred)
            : displays.FirstOrDefault(d => d.DisplayKey == key);
        return match ?? displays.FirstOrDefault(d => d.IsPrimary) ?? displays.FirstOrDefault();
    }

    private static bool IsActiveDisplay(HostSessionStatusDto status, int index, string? key) =>
        key == null ? status.ActiveDisplayIndex == index :
            status.Displays.Any(d => d.Index == status.ActiveDisplayIndex && d.DisplayKey == key);

    private void SwitchToHostDisplay(int idx, bool remember = true)
    {
        if (_clientHandle == IntPtr.Zero || _isClosed || _remoteSessionEnded) return;
        if (_pendingDisplaySwitchIndex < 0 && _hostStatus.ActiveDisplayIndex == idx) return;
        // Hot-plugging can reuse either index before the first frame arrives.
        if (!WaitingForDisplaySwitch)
        {
            _displaySwitchOrigin = _hostStatus.ActiveDisplayIndex;
            _displaySwitchOriginFrameId = _hostStatus.DisplayFirstFrameId;
            _displaySwitchOriginKey = _hostStatus.Displays.FirstOrDefault(d => d.Index == _displaySwitchOrigin)?.DisplayKey;
        }
        var key = _hostStatus.Displays.FirstOrDefault(d => d.Index == idx)?.DisplayKey;
        if (!WaitingForDisplaySwitch || idx != _pendingDisplaySwitchIndex || key != _pendingDisplaySwitchKey)
            _displaySwitchStartFrame = NativeMethods.Osmium_ClientPresentedFrameId(_clientHandle);
        Volatile.Write(ref _displaySwitchDeadline, Environment.TickCount64 + 5000);
        _rememberDisplaySwitch = remember;
        _pendingDisplaySwitchKey = key;
        _pendingDisplaySwitchIndex = idx;
        _smartMouseStatus = null;
        ReleaseHeldRemoteInput(includeKeys: false);
        if (_isCursorCaptured) ReleaseCursorCapture(manualPause: false);
        NativeMethods.Osmium_ClientSwitchDisplay(_clientHandle, idx);
        UpdateDisplayMenuSelection();
        SyncHostDisplaySettingsMenu();

        DispatcherQueue.TryEnqueue(() =>
        {
            if (!_isClosed)
            {
                VideoInputSurface.Focus(FocusState.Programmatic);
            }
        });
    }

    private bool HasPresentedSwitchFrame(HostSessionStatusDto status, bool allowUnchanged)
    {
        // Repaints and delayed stats do not prove a frame from the new screen was displayed.
        uint frame = NativeMethods.Osmium_ClientPresentedFrameId(_clientHandle);
        uint first = status.DisplayFirstFrameId;
        if (first == 0)
            return allowUnchanged || (frame != 0 && unchecked((int)(frame - _displaySwitchStartFrame)) > 0);
        int advance = unchecked((int)(first - _displaySwitchOriginFrameId));
        return (_displaySwitchOriginFrameId == 0 || advance > 0 || (advance == 0 && allowUnchanged)) &&
               frame != 0 && unchecked((int)(frame - first)) >= 0;
    }

    private void ConfirmDisplaySwitch(HostSessionStatusDto status)
    {
        int idx = status.ActiveDisplayIndex;
        if (_pendingDisplaySwitchIndex < 0 || idx < 0 || status.DesktopPair?.Active == true ||
            !IsActiveDisplay(status, _pendingDisplaySwitchIndex, _pendingDisplaySwitchKey)) return;
        // Host status confirms transmission. A static desktop's only new frame may arrive before it.
        // Cancelling back to an unchanged desktop need not produce another frame.
        bool unchanged = IsActiveDisplay(status, _displaySwitchOrigin, _displaySwitchOriginKey) &&
                         Environment.TickCount64 >= _displaySwitchDeadline;
        if (_latestStats.ActiveDisplayIndex != idx || !HasPresentedSwitchFrame(status, unchanged))
        {
            if (!WaitingForDisplaySwitch) Volatile.Write(ref _displaySwitchDeadline, Environment.TickCount64 + 5000);
            return;
        }
        _pendingDisplaySwitchIndex = -1;
        var display = status.Displays.FirstOrDefault(d => d.Index == idx);
        if (display == null) return;
        if (_rememberDisplaySwitch && status.SessionVirtualDisplay?.Index != idx &&
            (_displayIndex != idx || _displayKey != display.DisplayKey))
        {
            _displayIndex = idx;
            _displayKey = display.DisplayKey;
            UpdateSessionProfileOverride(p =>
            {
                p.DisplayIndex = _displayIndex;
                p.DisplayKey = _displayKey;
            });
        }
        string label = string.IsNullOrWhiteSpace(display.DeviceName)
            ? $"#{idx + 1}" : $"{idx + 1}. {display.DeviceName.Trim()}";
        ShowTopToast(LocalizationService.Format("Session_SwitchedDisplayFmt", label));
    }

    private void ViewScaleMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (_isUpdatingUi) return;
        if (sender is RadioMenuFlyoutItem { Tag: ScaleOption opt })
        {
            _targetCustomWidth = opt.TargetW;
            _targetCustomHeight = opt.TargetH;
            _targetScalePercent = opt.Percent > 0 ? opt.Percent : 100;

            UpdateSessionProfileOverride(p =>
            {
                p.TargetWidth = _targetCustomWidth;
                p.TargetHeight = _targetCustomHeight;
                p.ScalePercent = _targetScalePercent;
            });
            SendUpdatedVideoParams();
        }
    }

    private void FpsMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (_isUpdatingUi) return;
        if (sender is RadioMenuFlyoutItem { Tag: int fps })
        {
            _hasSessionFpsOverride = true;
            _fpsPreference = fps;
            if (UpdateEffectiveFps()) SendUpdatedVideoParams();
            UpdateSessionProfileOverride(p => p.Fps = _fpsPreference);
        }
    }

    private bool UpdateEffectiveFps()
    {
        int hostHz = _hostStatus.Displays?.FirstOrDefault(display =>
            display.Index == _hostStatus.ActiveDisplayIndex)?.RefreshRate ?? 0;
        int next = OsmiumSettings.ResolveStreamFps(_fpsPreference, hostHz);
        if (next == _currentFps) return false;
        _currentFps = next;
        RefreshTargetMouseSamplingHz();
        return true;
    }

    private void HdrMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (_isUpdatingUi) return;
        if (!_hostStatus.HostHdrEnabled)
        {
            _enableHdr = false;
            if (HdrMenuItem.IsChecked)
            {
                _isUpdatingUi = true;
                try
                {
                    HdrMenuItem.IsChecked = false;
                }
                finally
                {
                    _isUpdatingUi = false;
                }
            }

            ShowTopToast(LocalizationService.GetString("Session_HdrRequiresHostHint"));
            return;
        }

        _enableHdr = HdrMenuItem.IsChecked;
        UpdateSessionProfileOverride(p => p.EnableHdr = _enableHdr);
        SendUpdatedVideoParams();
    }

    private void Yuv444MenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (_isUpdatingUi) return;
        _enableYuv444 = Yuv444MenuItem.IsChecked;
        UpdateSessionProfileOverride(p => p.EnableYuv444 = _enableYuv444);
        SendUpdatedVideoParams();
    }

    private async void SessionBitrateMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (_isClosed || _remoteSessionEnded || _clientHandle == IntPtr.Zero ||
            RootSessionGrid.XamlRoot == null) return;

        int maxKbps = GetSessionBitrateLimitKbps();
        var autoBitrate = new CheckBox
        {
            Content = LocalizationService.GetString("Set_AutoBitrate"),
            IsChecked = _autoAdjustBitrate
        };
        var bitrateBox = new NumberBox
        {
            Header = "Mbps",
            Minimum = 0.5,
            Maximum = maxKbps / 1000.0,
            Value = Math.Min(_requestedBitrateKbps, maxKbps) / 1000.0,
            IsEnabled = !_autoAdjustBitrate
        };
        autoBitrate.Checked += (_, _) => bitrateBox.IsEnabled = false;
        autoBitrate.Unchecked += (_, _) => bitrateBox.IsEnabled = true;
        var content = new StackPanel { Spacing = 8 };
        content.Children.Add(autoBitrate);
        content.Children.Add(bitrateBox);
        var dialog = new ContentDialog
        {
            XamlRoot = RootSessionGrid.XamlRoot,
            RequestedTheme = RootSessionGrid.ActualTheme,
            Title = LocalizationService.GetString("Set_BitrateTitle"),
            Content = content,
            PrimaryButtonText = LocalizationService.GetString("Dialog_Ok"),
            CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
            DefaultButton = ContentDialogButton.Primary
        };

        _openFlyoutCount++;
        ReleaseCursorCapture(manualPause: false);
        ReleaseHeldRemoteInput(includeKeys: false);
        SyncKeyboardHookAndCursorCapture();
        try
        {
            if (await dialog.ShowAsync() != ContentDialogResult.Primary || _isClosed || _remoteSessionEnded) return;
            bool automatic = autoBitrate.IsChecked == true;
            if (!automatic)
            {
                if (!double.IsFinite(bitrateBox.Value)) return;
                _preferredBitrateKbps = Math.Clamp((int)Math.Round(bitrateBox.Value * 1000.0), 500, maxKbps);
            }

            _autoAdjustBitrate = automatic;
            UpdateSessionProfileOverride(p =>
            {
                p.AutoAdjustBitrate = _autoAdjustBitrate;
                p.BitrateKbps = automatic ? null : _preferredBitrateKbps;
            });
            SendUpdatedVideoParams();
        }
        catch (Exception ex)
        {
            App.Engine.Logging.Warn($"Could not show session bitrate settings: {ex.Message}");
        }
        finally
        {
            if (_openFlyoutCount > 0) _openFlyoutCount--;
            if (!_isClosed && !_remoteSessionEnded && _openFlyoutCount == 0)
            {
                VideoInputSurface.Focus(FocusState.Programmatic);
                SyncKeyboardHookAndCursorCapture();
            }
        }
    }

    private void VsyncMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (_isUpdatingUi || _clientHandle == IntPtr.Zero) return;
        _enableVsync = VsyncMenuItem.IsChecked;
        UpdateSessionProfileOverride(p => p.EnableVsync = _enableVsync);
        NativeMethods.Osmium_ClientSetVsync(_clientHandle, _enableVsync ? 1 : 0);
    }

    private void MouseModeMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (_clientHandle == IntPtr.Zero || sender is not RadioMenuFlyoutItem { Tag: string tagStr } ||
            !int.TryParse(tagStr, out int mode))
        {
            return;
        }

        _mouseMode = Math.Clamp(mode, 0, 2);
        if (!UsesLocalCursor) ClearRemoteCursorImage();
        _smartMouseStatus = null;
        _userPausedVirtualCapture = false;
        UpdateMouseModeStatusLabel();

        UpdateSessionProfileOverride(p => p.MouseMode = (RemoteMouseMode)_mouseMode);

        NativeMethods.Osmium_ClientSetMouseMode(_clientHandle, _mouseMode, _mouseMode != 1 ? 1 : 0);
        DispatcherQueue.TryEnqueue(() =>
        {
            if (!_isClosed)
            {
                VideoInputSurface.Focus(FocusState.Programmatic);
                SyncKeyboardHookAndCursorCapture();
            }
        });
    }

    private void ReleaseCursorLockItem_Click(object sender, RoutedEventArgs e)
    {
        ReleaseCursorCapture(manualPause: true);
    }

    private void UpdateMicMenuItem()
    {
        VirtualMicMenuItem.IsChecked = _micState == OsmiumMicState.Capturing;
        VirtualMicMenuItem.Text = LocalizationService.GetString(_micState == OsmiumMicState.Pending
            ? "Session_CancelVirtualMicRequest"
            : "Session_VirtualMic");
    }

    private void RequestVirtualAudio()
    {
        if (_micState != OsmiumMicState.Off) _micState = OsmiumMicState.Pending;
        NativeMethods.Osmium_ClientSetVirtualAudio(
            _clientHandle,
            _virtualSpeakerEnabled ? 1 : 0,
            _micState == OsmiumMicState.Pending ? 1 : 0,
            string.IsNullOrWhiteSpace(_selectedLocalMicId) ? null : _selectedLocalMicId);
        UpdateMicMenuItem();
    }

    private void SyncLocalMicState(bool showNotice = true)
    {
        if (_micState == OsmiumMicState.Off || _clientHandle == IntPtr.Zero) return;
        // A queued host status can describe an earlier request. Read current capture state instead.
        var state = NativeMethods.Osmium_ClientGetMicState(_clientHandle);
        if (state == _micState) return;
        _micState = state;
        if (state == OsmiumMicState.Off)
        {
            RequestVirtualAudio(); // Release any host attachment whose confirmation timed out.
            if (showNotice) ShowTopToast(LocalizationService.GetString("Session_NoticeVirtualMicOff"));
        }
        else UpdateMicMenuItem();
        UpdateSessionProfileOverride(p => p.VirtualMic = _micState == OsmiumMicState.Capturing);
    }

    private void VirtualAudioMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (_isUpdatingUi || _clientHandle == IntPtr.Zero) return;
        if (ReferenceEquals(sender, VirtualMicMenuItem))
            _micState = _micState == OsmiumMicState.Off ? OsmiumMicState.Pending : OsmiumMicState.Off;
        else
            SyncLocalMicState();
        _virtualSpeakerEnabled = VirtualSpeakerMenuItem.IsChecked;
        RequestVirtualAudio();
        UpdateSessionProfileOverride(p =>
        {
            p.VirtualSpeaker = _virtualSpeakerEnabled;
            p.VirtualMic = _micState == OsmiumMicState.Capturing;
        });
    }

    private void LocalMicMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (_isUpdatingUi) return;
        if (sender is RadioMenuFlyoutItem { Tag: string id })
        {
            _selectedLocalMicId = id;
            SyncLocalMicState();
            if (_micState != OsmiumMicState.Off && _clientHandle != IntPtr.Zero) RequestVirtualAudio();
            UpdateSessionProfileOverride(p => p.LocalMicDeviceId = _selectedLocalMicId);
        }
    }

    private void SyncPrivacyScreenMenu()
    {
        PrivacyScreenMenuItem.Visibility = _hostStatus.AllowPrivacyScreen ? Visibility.Visible : Visibility.Collapsed;
        PrivacyScreenMenuItem.IsEnabled = !_hostStatus.RequiresSecureDesktopInput || _hostStatus.PrivacyScreenActive;
        PrivacyScreenMenuItem.Text = LocalizationService.GetString(_hostStatus.PrivacyScreenActive
            ? "Session_DisablePrivacyScreen"
            : "Session_EnablePrivacyScreen");
    }

    private void PrivacyScreenMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (_clientHandle == IntPtr.Zero || !_hostStatus.AllowPrivacyScreen || !PrivacyScreenMenuItem.IsEnabled) return;
        _privacyScreenWanted = !_hostStatus.PrivacyScreenActive;
        UpdateSessionProfileOverride(p => p.PrivacyScreen = _privacyScreenWanted);
        NativeMethods.Osmium_ClientSendSystemAction(_clientHandle, _privacyScreenWanted ? 6 : 7);
    }

    private void SendCtrlAltDel_Click(object sender, RoutedEventArgs e)
    {
        if (_clientHandle != IntPtr.Zero)
        {
            NativeMethods.Osmium_ClientSendSystemAction(_clientHandle, 1);
        }
    }

    private void OpenTaskManager_Click(object sender, RoutedEventArgs e)
    {
        if (_clientHandle != IntPtr.Zero)
        {
            NativeMethods.Osmium_ClientSendSystemAction(_clientHandle, 2);
        }
    }

    private void RemoteInstallDrivers_Click(object sender, RoutedEventArgs e)
    {
        if (_clientHandle == IntPtr.Zero) return;
        NativeMethods.Osmium_ClientSendSystemAction(_clientHandle, 4);
        ShowTopToast(LocalizationService.GetString("Session_ToastDriverInstallSent"));
    }

    private void RemoteUninstallDrivers_Click(object sender, RoutedEventArgs e)
    {
        if (_clientHandle == IntPtr.Zero) return;
        NativeMethods.Osmium_ClientSendSystemAction(_clientHandle, 5);
        ShowTopToast(LocalizationService.GetString("Session_ToastDriverUninstallSent"));
    }

    private void OsdToggleMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (_isUpdatingUi) return;
        var s = App.Engine.SettingsService.Settings;
        s.ShowPerformanceOverlay = OsdToggleMenuItem.IsChecked;
        App.Engine.SettingsService.SaveSettings();
        ApplyOsdVisibilityAndDetailLayout();
    }

    private void OsdDetailMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (_isUpdatingUi) return;
        if (sender is RadioMenuFlyoutItem { Tag: string tagStr } &&
            int.TryParse(tagStr, out int level))
        {
            var detail = (OsdDetailLevel)Math.Clamp(level, 0, 2);
            App.Engine.SettingsService.Settings.OsdDetailLevel = detail;
            App.Engine.SettingsService.SaveSettings();
            ApplyOsdVisibilityAndDetailLayout();
        }
    }

    private static void AppendRelayDebugLine(StringBuilder text, string key, RelayConnectionInfo? relay)
    {
        if (relay == null) return;

        text.AppendLine(LocalizationService.Format(key, relay.Endpoint,
            string.IsNullOrEmpty(relay.NodeLabel) ? "—" : relay.NodeLabel,
            string.IsNullOrEmpty(relay.Location) ? "—" : relay.Location,
            string.IsNullOrEmpty(relay.Isp) ? "—" : relay.Isp));
    }

    private async void ViewDebugInfo_Click(object sender, RoutedEventArgs e)
    {
        if (_isClosed || _isDebugDialogOpen || RootSessionGrid.XamlRoot == null) return;
        _isDebugDialogOpen = true;
        _openFlyoutCount++;
        ReleaseCursorCapture(manualPause: false);
        ReleaseHeldRemoteInput(includeKeys: false);
        SyncKeyboardHookAndCursorCapture();
        try
        {
            var textBlock = new TextBlock
            {
                Text = BuildDebugSnapshotText(),
                FontFamily = new FontFamily("Consolas"),
                FontSize = 12,
                IsTextSelectionEnabled = true,
                TextWrapping = TextWrapping.Wrap
            };
            var scroll = new ScrollViewer
            {
                MaxHeight = 380,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                Content = textBlock
            };
            var dlg = new ContentDialog
            {
                XamlRoot = RootSessionGrid.XamlRoot,
                RequestedTheme = RootSessionGrid.ActualTheme,
                Title = LocalizationService.GetString("Session_DebugInfoTitle"),
                Content = scroll,
                PrimaryButtonText = LocalizationService.GetString("Session_CopyDebugInfo"),
                CloseButtonText = LocalizationService.GetString("Dialog_Ok"),
                DefaultButton = ContentDialogButton.Close
            };

            var result = await dlg.ShowAsync();
            if (result == ContentDialogResult.Primary)
            {
                CopyDebugInfo_Click(sender, e);
            }
        }
        catch
        {
        }
        finally
        {
            _isDebugDialogOpen = false;
            if (_openFlyoutCount > 0) _openFlyoutCount--;
            if (!_isClosed && _openFlyoutCount == 0)
            {
                VideoInputSurface.Focus(FocusState.Programmatic);
                SyncKeyboardHookAndCursorCapture();
            }
        }
    }

    private void CopyDebugInfo_Click(object sender, RoutedEventArgs e)
    {
        var dp = new DataPackage();
        dp.SetText(BuildDebugSnapshotText());
        Clipboard.SetContent(dp);
        ShowTopToast(LocalizationService.GetString("Session_ToastDebugCopied"));
    }

    private void FullscreenBtn_Click(object sender, RoutedEventArgs e)
    {
        SetFullscreenState(!_isFullscreen);
    }

    private void SetFullscreenState(bool fullscreen)
    {
        if (_appWindow == null || _isFullscreen == fullscreen || (_isImmersiveFullscreen && !fullscreen)) return;
        FullscreenMenuItem.Text =
            LocalizationService.GetString(fullscreen ? "Session_FullscreenExit" : "Session_FullscreenEnter");

        if (fullscreen)
        {
            CaptureWindowPlacement();
            _isFullscreen = true;
            if (ExtendsContentIntoTitleBar)
                SetTitleBar(null);
            _appWindow.SetPresenter(AppWindowPresenterKind.FullScreen);
            TopBarRow.Height = new GridLength(0);
            ClipboardStatus.Margin = new Thickness(12, 53, 14, 0);
            Grid.SetRow(AppTitleBar, 1);
            AppTitleBar.VerticalAlignment = VerticalAlignment.Top;
            AppTitleBar.Padding = new Thickness(12, 0, 12, 0);
            FullscreenBarCollapseButton.Visibility = _isImmersiveFullscreen ? Visibility.Collapsed : Visibility.Visible;
            FullscreenBarCornerMenu.Visibility = FullscreenBarCollapseButton.Visibility;
            UpdateFullscreenBarCorner();
            CollapseFullscreenBar();
        }
        else
        {
            FullscreenBarRevealButton.Visibility = Visibility.Collapsed;
            FullscreenBarCollapseButton.Visibility = Visibility.Collapsed;
            FullscreenBarCornerMenu.Visibility = Visibility.Collapsed;
            _fullscreenBarHideTimer.Stop();
            _appWindow.SetPresenter(AppWindowPresenterKind.Overlapped);
            if (_lastWindowPlacement is { IsMaximized: false } placement)
                RestoreRememberedWindowSize(placement, recenter: false);
            else if (_appWindow.Presenter is OverlappedPresenter presenter)
                presenter.Maximize();
            _isFullscreen = false;
            TopBarRow.Height = new GridLength(46);
            ClipboardStatus.Margin = new Thickness(12, 12, 14, 0);
            Grid.SetRow(AppTitleBar, 0);
            AppTitleBar.VerticalAlignment = VerticalAlignment.Stretch;
            AppTitleBar.Visibility = Visibility.Visible;
            ImmersiveWindowHelper.SetCustomTitleBar(this, AppTitleBar);
        }

        ApplyTitleBarChromeTheme();
        UpdateTitleBarCaptionMetrics();
        SyncKeyboardHookAndCursorCapture();
        DispatcherQueue.TryEnqueue(() =>
        {
            UpdateTitleBarCaptionMetrics();
            UpdateTitleBarPassthroughRegions();
            UpdateCachedVideoSurfaceBounds();
        });
    }

    private void FullscreenBarRevealButton_Click(object sender, RoutedEventArgs e)
    {
        if (!_isFullscreen || _isImmersiveFullscreen) return;
        _pointerInTopBar = true;
        _fullscreenBarHideTimer.Stop();
        AppTitleBar.Visibility = Visibility.Visible;
        FullscreenBarRevealButton.Visibility = Visibility.Collapsed;
        SessionMenuButton.Focus(FocusState.Programmatic);
        UpdateTitleBarPassthroughRegions();
    }

    private void FullscreenBarCollapseButton_Click(object sender, RoutedEventArgs e) => CollapseFullscreenBar();

    private void FullscreenBarCorner_Click(object sender, RoutedEventArgs e)
    {
        var settings = App.Engine.SettingsService;
        settings.Settings.FullscreenBarOnLeft = ReferenceEquals(sender, FullscreenBarLeftItem);
        settings.SaveSettings();
        UpdateFullscreenBarCorner();
        CollapseFullscreenBar();
    }

    private void UpdateFullscreenBarCorner()
    {
        bool left = App.Engine.SettingsService.Settings.FullscreenBarOnLeft;
        FullscreenBarRevealButton.HorizontalAlignment = left ? HorizontalAlignment.Left : HorizontalAlignment.Right;
        FullscreenBarLeftItem.IsChecked = left;
        FullscreenBarRightItem.IsChecked = !left;
    }

    private void CollapseFullscreenBar()
    {
        if (!_isFullscreen) return;
        _fullscreenBarHideTimer.Stop();
        _pointerInTopBar = false;
        AppTitleBar.Visibility = Visibility.Collapsed;
        FullscreenBarRevealButton.Visibility = _isImmersiveFullscreen ? Visibility.Collapsed : Visibility.Visible;
        VideoInputSurface.Focus(FocusState.Programmatic);
        UpdateTitleBarPassthroughRegions();
        SyncKeyboardHookAndCursorCapture();
    }

    private void AppTitleBar_PointerEntered(object sender, PointerRoutedEventArgs e)
    {
        _pointerInTopBar = true;
        _fullscreenBarHideTimer.Stop();
    }

    private void AppTitleBar_PointerExited(object sender, PointerRoutedEventArgs e)
    {
        _pointerInTopBar = false;
        if (_isFullscreen && !_isImmersiveFullscreen && _openFlyoutCount == 0)
        {
            _fullscreenBarHideTimer.Stop();
            _fullscreenBarHideTimer.Start();
        }
    }

    private void SettingsFlyout_Opened(object? sender, object e)
    {
        _openFlyoutCount++;
        ReleaseCursorCapture(manualPause: false);
        ReleaseHeldRemoteInput(includeKeys: false);
        SyncKeyboardHookAndCursorCapture();
    }

    private void SessionMenuFlyout_Opened(object? sender, object e)
    {
        UpdateNetworkOsdMenu();
        UpdateRelayMenuItems();
        RefreshNetworkAdapterMenu();
        ShellAssistanceMenuItem.IsEnabled = ShellMapping != null;
        CtrlAltDelMenuItem.Text = LocalizationService.GetString("Session_CtrlAltDel");
        SyncSignOutMenu();
        ShellAssistanceMenuItem.Text = LocalizationService.GetString("Shell_MenuAction");
        SettingsFlyout_Opened(sender, e);
        RefreshLocalMicList();
        UpdateOutputVolumeMenuState();
        UpdateDisplayMenuSelection();
        UpdateTransferStatusHintUi();
    }

    private void SettingsFlyout_Closed(object? sender, object e)
    {
        if (_openFlyoutCount > 0) _openFlyoutCount--;
        if (_openFlyoutCount == 0)
        {
            if (IsSessionWindowForeground(out IntPtr fg) && fg == _hwnd)
            {
                _isWindowFocused = true;
            }
            else if (IsWindowMinimizedOrHidden())
            {
                _isWindowFocused = false;
            }

            if (_isFullscreen && !_isImmersiveFullscreen && !_pointerInTopBar)
            {
                _fullscreenBarHideTimer.Start();
            }

            if (_isWindowFocused && !IsWindowMinimizedOrHidden())
            {
                VideoInputSurface.Focus(FocusState.Programmatic);
            }

            SyncKeyboardHookAndCursorCapture();
        }
    }

    private void DisconnectBtn_Click(object sender, RoutedEventArgs e)
    {
        AppWindow.Closing -= RemoteSessionWindow_Closing;
        Close();
    }
}
