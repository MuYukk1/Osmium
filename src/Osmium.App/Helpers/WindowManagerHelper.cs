using System.Runtime.InteropServices;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Osmium.Core.Services;
using Windows.Graphics;
using WinRT.Interop;
using Windows.Win32;
using Windows.Win32.Foundation;

namespace Osmium.App.Helpers;

public static class WindowManagerHelper
{
    private static uint GetDpiForWindow(IntPtr hwnd) => PInvoke.GetDpiForWindow((HWND)hwnd);

    internal static bool IsMissingResource(Exception error)
    {
        int depth = 0;
        for (Exception? current = error; current != null && depth++ < 5; current = current.InnerException)
        {
            if (current is FileNotFoundException or DirectoryNotFoundException ||
                (uint)current.HResult is 0x80070002 or 0x80070003) return true;
        }
        return false;
    }

    internal static void ReportResourceFailure(Type view, Exception error)
    {
        CrashReports.TrackView(view, CrashUiAction.ResourceUnavailable);
        CrashReports.Capture("WinUI.Resource", error, startup: false);
    }

    internal static void TrySetAppIcon(Window owner)
    {
        string icon = Path.Combine(AppContext.BaseDirectory, "Assets", "osmium.ico");
        if (!File.Exists(icon)) return;
        try
        {
            owner.AppWindow.SetIcon(icon);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or COMException)
        {
            CrashReports.TrackView(owner.GetType(), CrashUiAction.LoadingIcon);
            ReportResourceFailure(owner.GetType(), error);
        }
    }

    public static void ResizeWithDpi(AppWindow appWindow, Window window, int logicalWidth, int logicalHeight)
    {
        try
        {
            var hwnd = WindowNative.GetWindowHandle(window);
            var dpi = hwnd != IntPtr.Zero ? GetDpiForWindow(hwnd) : 96u;
            double scale = dpi > 0 ? dpi / 96.0 : 1.0;
            int physicalWidth = (int)Math.Round(logicalWidth * scale);
            int physicalHeight = (int)Math.Round(logicalHeight * scale);
            appWindow.Resize(new SizeInt32(physicalWidth, physicalHeight));
        }
        catch
        {
        }
    }

    public static void CenterWindowOnScreen(AppWindow appWindow, int fallbackWidth = 1360, int fallbackHeight = 768)
    {
        try
        {
            var displayArea = DisplayArea.GetFromWindowId(appWindow.Id, DisplayAreaFallback.Primary);
            if (displayArea == null) return;

            var workArea = displayArea.WorkArea;
            var size = appWindow.Size;
            if (size.Width <= 0 || size.Height <= 0)
            {
                size = new SizeInt32(fallbackWidth, fallbackHeight);
            }

            int x = workArea.X + Math.Max(0, (workArea.Width - size.Width) / 2);
            int y = workArea.Y + Math.Max(0, (workArea.Height - size.Height) / 2);
            appWindow.Move(new PointInt32(x, y));
        }
        catch
        {
        }
    }
}
