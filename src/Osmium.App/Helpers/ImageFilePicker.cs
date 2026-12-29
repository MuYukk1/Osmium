using Microsoft.UI.Xaml;
using Osmium.App.Services;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.UI.Controls.Dialogs;

namespace Osmium.App.Helpers;

internal static class ImageFilePicker
{
    internal const string Wallpaper = "*.jpg;*.jpeg;*.png;*.bmp";
    internal const string Avatar = Wallpaper + ";*.webp";
    internal const string Background = Avatar + ";*.gif";

    public static Task<string?> PickAsync(Window owner, string patterns)
    {
        nint hwnd = WinRT.Interop.WindowNative.GetWindowHandle(owner);
        string filter = LocalizationService.GetString("ImagePicker_FileType") + "\0" + patterns + "\0\0";
        var completion = new TaskCompletionSource<string?>(TaskCreationOptions.RunContinuationsAsynchronously);
        var thread = new Thread(() =>
        {
            try
            {
                completion.TrySetResult(Show(hwnd, filter));
            }
            catch (Exception error)
            {
                completion.TrySetException(error);
            }
        }) { IsBackground = true, Name = "Osmium image picker" };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        return completion.Task;
    }

    private static unsafe string? Show(nint hwnd, string filter)
    {
        var path = new char[32768];
        fixed (char* filterPointer = filter)
        fixed (char* pathPointer = path)
        {
            var dialog = new OPENFILENAMEW
            {
                lStructSize = (uint)sizeof(OPENFILENAMEW),
                hwndOwner = (HWND)hwnd,
                lpstrFilter = new PCWSTR(filterPointer),
                nFilterIndex = 1,
                lpstrFile = new PWSTR(pathPointer),
                nMaxFile = (uint)path.Length,
                Flags = OPEN_FILENAME_FLAGS.OFN_EXPLORER | OPEN_FILENAME_FLAGS.OFN_FILEMUSTEXIST |
                        OPEN_FILENAME_FLAGS.OFN_PATHMUSTEXIST | OPEN_FILENAME_FLAGS.OFN_NOCHANGEDIR |
                        OPEN_FILENAME_FLAGS.OFN_DONTADDTORECENT | OPEN_FILENAME_FLAGS.OFN_HIDEREADONLY
            };
            if (PInvoke.GetOpenFileNameW(&dialog)) return new string(pathPointer);
            uint error = (uint)PInvoke.CommDlgExtendedError();
            if (error != 0) throw new IOException($"GetOpenFileNameW failed (0x{error:X})");
            return null;
        }
    }
}
