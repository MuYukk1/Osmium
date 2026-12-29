using System.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Osmium.App.Services;
using Osmium.Core.Interop;
using Osmium.Core.Models;
using Windows.System;
using Windows.Win32;
using Windows.Win32.UI.Input.KeyboardAndMouse;

namespace Osmium.App.Views;

public sealed partial class RemoteSessionWindow
{
    private const ushort PrintScreenVirtualKey = 0x2C;
    private const ushort NumLockVirtualKey = (ushort)VirtualKey.NumberKeyLock;

    private readonly record struct PressedKey(ushort Scan, ushort Vk);

    private readonly Dictionary<ushort, PressedKey> _pressedKeyboardKeys = new();
    private readonly HashSet<ushort> _fallbackShortcutKeys = new();
    private SessionKeyboardHook? _keyboardHook;
    private long _nextKeyboardHookAttempt;
    private RemoteKeyboardMapping _keyboardMapping;
    private bool _preferVirtualKeyboard;
    private bool? _sentVirtualKeyboardPreference;
    private bool _keyboardTouched;

    private bool HasPhysicalKeyboardProtocol => _hostStatus.Keyboard is { Protocol: 1 };
    private bool HasInputBackendMenu => !IsViewOnly && _hostStatus.Keyboard is { Protocol: 1, InputBackend: not null } &&
        NativeMethods.SupportsInputBackendSelection;
    private bool DriverInputSelected => _hostStatus.Keyboard?.InputBackend is 2 or 3;
    private RemoteKeyboardMapping EffectiveKeyboardMapping =>
        DriverInputSelected ? RemoteKeyboardMapping.Physical : _keyboardMapping;
    private bool CanUseLocalKeyboardShortcuts => _sessionUiStarted && !_isClosed && !_hiddenByBossKey &&
        IsKeyboardWindowForeground(_hwnd) && !IsTextInputFocused();

    private bool IsRemoteKeyboardInputEnabled => !_inkDrawing && !IsViewOnly && _clientHandle != IntPtr.Zero && !_remoteSessionEnded && !_linkInterrupted &&
        _openFlyoutCount == 0 && _hostStatus.Keyboard?.InputAllowed != false;

    private bool CanForwardKeyboard => IsRemoteKeyboardInputEnabled && CanUseLocalKeyboardShortcuts;

    private static bool IsKeyboardWindowForeground(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero) return false;
        IntPtr foreground = GetForegroundWindow();
        return foreground != IntPtr.Zero && (foreground == hwnd || GetAncestor(foreground, GaRoot) == hwnd) &&
            !IsIconic(hwnd) && IsWindowVisible(hwnd);
    }

    private static ushort GetKeyboardKeyId(ushort scan, ushort vk) => scan == 0 ? (ushort)(0x300 + vk) : scan;

    private static bool UsesNumLockState(ushort scan, ushort vk) =>
        vk == NumLockVirtualKey || scan is >= 0x47 and <= 0x49 or >= 0x4B and <= 0x4D or >= 0x4F and <= 0x53;

    private static ushort NormalizeKeyboardScan(ushort vk, ushort scan) => (VirtualKey)vk switch
    {
        VirtualKey.Pause => 0xE145,
        VirtualKey.Snapshot => 0xE037,
        VirtualKey.NumberKeyLock => 0xE045,
        VirtualKey.LeftWindows or VirtualKey.RightWindows or >= VirtualKey.LeftShift and <= VirtualKey.RightMenu
            when PInvoke.MapVirtualKeyW(vk, MAP_VIRTUAL_KEY_TYPE.MAPVK_VK_TO_VSC_EX) is var mapped && mapped != 0 => (ushort)mapped,
        _ => (scan & 0xff) == 0 ? (ushort)0 : scan
    };

    private void SendKeyboardEdge(PressedKey key, int edge)
    {
        IntPtr handle = _clientHandle;
        if (handle == IntPtr.Zero || _remoteSessionEnded) return;
        _keyboardTouched = true;
        if (HasPhysicalKeyboardProtocol)
            NativeMethods.Osmium_ClientSendKeyboardKey(handle, key.Scan, key.Vk, edge, (int)EffectiveKeyboardMapping);
        else
            NativeMethods.Osmium_ClientSendKey(handle, key.Vk, (ushort)(key.Scan & 0xff), edge == 2 ? 0 : 1,
                key.Scan >> 8 == 0xE0 ? 1 : 0);
    }

    private void ForwardKeyboardEdge(ushort scan, ushort vk, bool down)
    {
        if (vk is 0 or >= 255) return;
        ushort id = GetKeyboardKeyId(scan, vk);
        if (!down)
        {
            if (_pressedKeyboardKeys.Remove(id, out var released)) SendKeyboardEdge(released, 2);
            return;
        }
        if (!CanForwardKeyboard) return;
        CancelPendingLockPin();

        if (_pressedKeyboardKeys.TryGetValue(id, out var held))
        {
            if (held.Vk is not (>= 0xA0 and <= 0xA5 or 0x5B or 0x5C or 0x14 or NumLockVirtualKey or 0x91))
                SendKeyboardEdge(held, 3);
            return;
        }

        var key = new PressedKey(scan, vk);
        SendKeyboardEdge(key, 1);
        if (vk == 0x13) SendKeyboardEdge(key, 2);
        else _pressedKeyboardKeys.Add(id, key);
    }

    private void ReleaseSessionKeyboard()
    {
        _pressedKeyboardKeys.Clear();
        if (!_keyboardTouched) return;
        _keyboardTouched = false;
        if (_clientHandle != IntPtr.Zero && !_remoteSessionEnded)
            NativeMethods.Osmium_ClientResetKeyboard(_clientHandle);
    }

    private void SyncSessionKeyboardCapture()
    {
        if (IsViewOnly) return;
        if (!CanUseLocalKeyboardShortcuts)
        {
            StopSessionKeyboardCapture();
            return;
        }

        bool forward = IsRemoteKeyboardInputEnabled;
        if (!forward) ReleaseSessionKeyboard();
        if (_keyboardHook == null && Environment.TickCount64 >= _nextKeyboardHookAttempt)
        {
            _nextKeyboardHookAttempt = Environment.TickCount64 + 5000;
            try
            {
                _keyboardHook = new SessionKeyboardHook(this, _hwnd, DispatcherQueue);
            }
            catch (Exception ex)
            {
                App.Engine.Logging.Warn($"Could not start the remote keyboard hook thread ({ex.GetType().Name})");
            }
        }
        _keyboardHook?.SetCapture(acceptShortcuts: true, forward: forward);
    }

    private void StopSessionKeyboardCapture()
    {
        _keyboardHook?.SetCapture(acceptShortcuts: false, forward: false);
        _fallbackShortcutKeys.Clear();
        ReleaseSessionKeyboard();
    }

    private static bool IsLocalSessionShortcut(ushort vk, uint modifiers) => modifiers == 7 &&
        (VirtualKey)vk is VirtualKey.M or VirtualKey.Q or VirtualKey.F or VirtualKey.O or VirtualKey.I;

    private static uint ReadWindowShortcutModifiers() =>
        (PInvoke.GetKeyState(0x12) < 0 ? 1u : 0) |
        (PInvoke.GetKeyState(0x11) < 0 ? 2u : 0) |
        (PInvoke.GetKeyState(0x10) < 0 ? 4u : 0) |
        (PInvoke.GetKeyState(0x5B) < 0 || PInvoke.GetKeyState(0x5C) < 0 ? 8u : 0);

    private void RunKeyboardShortcut(ushort vk)
    {
        if ((VirtualKey)vk != VirtualKey.M) ReleaseSessionKeyboard();
        ExecuteSessionShortcut((VirtualKey)vk);
    }

    private bool RouteWindowKeyboardEvent(ushort vk, ushort code, bool extended, bool down)
    {
        if (vk is 0 or 0xE5 or 0xE7 or >= 255 || !CanUseLocalKeyboardShortcuts) return false;
        vk = ResolveExactVk(vk, code, extended);
        ushort scan = NormalizeKeyboardScan(vk, (ushort)(code | (extended ? 0xE000 : 0)));
        if (scan is 0xE02A or 0xE036 ||
            _keyboardHook?.WasInjected(vk, down, unchecked((uint)PInvoke.GetMessageTime())) == true) return false;

        ushort id = GetKeyboardKeyId(scan, vk);
        if (down ? _fallbackShortcutKeys.Contains(id) : _fallbackShortcutKeys.Remove(id)) return true;
        if (down && !_pressedKeyboardKeys.ContainsKey(id) && IsLocalSessionShortcut(vk, ReadWindowShortcutModifiers()))
        {
            RunKeyboardShortcut(vk);
            _fallbackShortcutKeys.Add(id);
            return true;
        }

        if (!IsRemoteKeyboardInputEnabled) return false;
        if (down && !UsesNumLockState(scan, vk)) _keyboardHook?.Recover();
        if (!down && vk == PrintScreenVirtualKey && !_pressedKeyboardKeys.ContainsKey(id))
            ForwardKeyboardEdge(scan, vk, down: true);
        ForwardKeyboardEdge(scan, vk, down);
        return true;
    }

    private void ApplyKeyboardMenuText()
    {
        FullscreenMenuItem.KeyboardAcceleratorTextOverride = LocalizationService.GetString("Session_FullscreenShortcut");
        ImmersiveFullscreenMenuItem.Text = LocalizationService.GetString("Session_ImmersiveFullscreen");
        ImmersiveFullscreenMenuItem.KeyboardAcceleratorTextOverride =
            LocalizationService.GetString("Session_ImmersiveFullscreenShortcut");
        MenuSubKeyboard.Text = LocalizationService.GetString("Session_MenuKeyboard");
        MenuSubInputBackend.Text = LocalizationService.GetString("Session_InputBackend");
        InputSystemMenuItem.Text = LocalizationService.GetString("Session_InputSystem");
        KeyboardPhysicalMenuItem.Text = LocalizationService.GetString("Session_KeyboardPhysical");
        KeyboardLayoutMenuItem.Text = LocalizationService.GetString("Session_KeyboardLayout");
        SendKeyboardTextMenuItem.Text = LocalizationService.GetString("Session_KeyboardSendText");
        UpdateKeyboardMenu();
    }

    private void UpdateKeyboardMenu()
    {
        KeyboardPhysicalMenuItem.IsChecked = EffectiveKeyboardMapping == RemoteKeyboardMapping.Physical;
        KeyboardLayoutMenuItem.IsChecked = EffectiveKeyboardMapping == RemoteKeyboardMapping.Layout;
        KeyboardPhysicalMenuItem.IsEnabled = HasPhysicalKeyboardProtocol;
        KeyboardLayoutMenuItem.IsEnabled = HasPhysicalKeyboardProtocol && !DriverInputSelected;
        SendKeyboardTextMenuItem.IsEnabled = _hostStatus.Keyboard?.InputAllowed != false;
        MenuSubInputBackend.Visibility = HasInputBackendMenu ? Visibility.Visible : Visibility.Collapsed;
        VirtualKeyboardMenuItem.Visibility = HasInputBackendMenu ? Visibility.Collapsed : Visibility.Visible;
        if (HasInputBackendMenu)
        {
            var keyboard = _hostStatus.Keyboard!;
            MenuSubInputBackend.IsEnabled = keyboard.InputAllowed;
            InputSystemMenuItem.IsChecked = !DriverInputSelected;
            InputDriverMenuItem.IsChecked = keyboard.InputBackend == 2;
            InputHidMaestroMenuItem.IsChecked = keyboard.InputBackend == 3;
            InputHidMaestroMenuItem.Visibility = keyboard.HidMaestroAvailable.HasValue &&
                NativeMethods.SupportsHidMaestroSelection ? Visibility.Visible : Visibility.Collapsed;
            var restricted = _hostStatus.RequiresSecureDesktopInput || _hostStatus.DesktopPair?.Active == true;
            void ConfigureDriver(RadioMenuFlyoutItem item, int backend, string name, bool available)
            {
                item.IsEnabled = keyboard.VirtualAllowed && available && !restricted;
                var key = keyboard switch
                {
                    { VirtualAllowed: false } => "Session_InputDriverNotAllowed",
                    _ when restricted => "Session_InputDriverRestricted",
                    _ when !available => backend == 3 ? "Session_HidMaestroDisabled" : "Session_InputDriverMissing",
                    { VirtualStatus: 1 } when keyboard.InputBackend == backend => "Session_InputDriverPreparing",
                    _ when (keyboard.FailedBackend ?? (keyboard.VirtualStatus == 3 ? 2 : 0)) == backend =>
                        "Session_InputDriverUnavailable",
                    _ => null
                };
                var driver = LocalizationService.GetString(name);
                item.Text = key == null ? driver : LocalizationService.Format(key, driver);
            }
            ConfigureDriver(InputHidMaestroMenuItem, 3, "Session_HidMaestro", keyboard.HidMaestroAvailable == true);
            ConfigureDriver(InputDriverMenuItem, 2, "Session_UsbIp", _hostStatus.HasUsbIpDriver);
            return;
        }
        VirtualKeyboardMenuItem.IsChecked = _preferVirtualKeyboard;
        VirtualKeyboardMenuItem.IsEnabled = CanRequestVirtualKeyboard;
        VirtualKeyboardMenuItem.Text = LocalizationService.GetString(_hostStatus.Keyboard?.VirtualStatus switch
        {
            1 => "Session_VirtualKeyboardPreparing",
            2 => "Session_VirtualKeyboardActive",
            3 => "Session_VirtualKeyboardUnavailable",
            _ => "Session_VirtualKeyboard"
        });
    }

    private void UpdateKeyboardStatus()
    {
        if (IsViewOnly) return;
        UpdateKeyboardMenu();
        if (_clientHandle == IntPtr.Zero || !HasPhysicalKeyboardProtocol || HasInputBackendMenu) return;
        bool requested = _preferVirtualKeyboard && CanRequestVirtualKeyboard;
        if (_sentVirtualKeyboardPreference == requested) return;
        ReleaseSessionKeyboard();
        _sentVirtualKeyboardPreference = requested;
        NativeMethods.Osmium_ClientPreferVirtualKeyboard(_clientHandle, requested ? 1 : 0);
    }

    private bool CanRequestVirtualKeyboard => HasPhysicalKeyboardProtocol &&
        _keyboardMapping == RemoteKeyboardMapping.Physical && _hostStatus.Keyboard?.VirtualAllowed == true;

    private void InputBackendMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (!HasInputBackendMenu || _clientHandle == IntPtr.Zero || _remoteSessionEnded || _linkInterrupted ||
            _hostStatus.Keyboard?.InputAllowed != true) return;
        if (sender is not RadioMenuFlyoutItem { IsEnabled: true } item) return;
        int backend = item == InputHidMaestroMenuItem ? 3 : item == InputDriverMenuItem ? 2 : 0;
        if (backend == 3 && (_hostStatus.Keyboard.HidMaestroAvailable != true || !NativeMethods.SupportsHidMaestroSelection)) return;
        ReleaseHeldRemoteInput(includeKeys: true);
        if (NativeMethods.SupportsHidMaestroSelection)
            NativeMethods.Osmium_ClientSelectInputBackend(_clientHandle, backend);
        else
            NativeMethods.Osmium_ClientSetInputBackend(_clientHandle, backend == 2 ? 1 : 0);
    }

    private void KeyboardMappingMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not RadioMenuFlyoutItem { Tag: string tag } || !int.TryParse(tag, out int value) ||
            !Enum.IsDefined((RemoteKeyboardMapping)value)) return;
        ReleaseSessionKeyboard();
        _keyboardMapping = (RemoteKeyboardMapping)value;
        UpdateSessionProfileOverride(p => p.KeyboardMapping = _keyboardMapping);
        UpdateKeyboardStatus();
    }

    private void VirtualKeyboardMenuItem_Click(object sender, RoutedEventArgs e)
    {
        _preferVirtualKeyboard = VirtualKeyboardMenuItem.IsChecked;
        UpdateSessionProfileOverride(p => p.PreferVirtualKeyboard = _preferVirtualKeyboard);
        UpdateKeyboardStatus();
    }

    private async void SendKeyboardTextMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (_clientHandle == IntPtr.Zero || _remoteSessionEnded || _hostStatus.Keyboard?.InputAllowed == false) return;
        var text = new TextBox { AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MaxLength = 1024, MinHeight = 96 };
        var dialog = new ContentDialog
        {
            XamlRoot = RootSessionGrid.XamlRoot,
            RequestedTheme = RootSessionGrid.ActualTheme,
            Title = LocalizationService.GetString("Session_KeyboardSendText"),
            PrimaryButtonText = LocalizationService.GetString("Session_KeyboardSend"),
            CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
            DefaultButton = ContentDialogButton.Primary,
            Content = text
        };

        _openFlyoutCount++;
        SyncKeyboardHookAndCursorCapture();
        try
        {
            if (await dialog.ShowAsync() != ContentDialogResult.Primary || _clientHandle == IntPtr.Zero ||
                _remoteSessionEnded || _linkInterrupted || _hostStatus.Keyboard?.InputAllowed == false) return;
            byte[] utf8 = Encoding.UTF8.GetBytes(text.Text);
            if (utf8.Length != 0)
            {
                CancelPendingLockPin();
                NativeMethods.Osmium_ClientSendUnicodeText(_clientHandle, utf8, utf8.Length);
            }
        }
        finally
        {
            _openFlyoutCount--;
            if (!_isClosed && !_remoteSessionEnded)
            {
                VideoInputSurface.Focus(FocusState.Programmatic);
                SyncKeyboardHookAndCursorCapture();
            }
        }
    }
}
