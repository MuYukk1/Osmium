using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.Marshalling;

namespace Osmium.Core.Interop;

[StructLayout(LayoutKind.Sequential, Pack = 8, CharSet = CharSet.Ansi)]
public struct OsmiumCapabilities
{
    public int HasHardwareDecoder;
    public int HasHardwareEncoder;
    public int DecoderSupportsH264;
    public int DecoderSupportsHevc;
    public int DecoderSupportsAv1;
    public int EncoderSupportsH264;
    public int EncoderSupportsHevc;
    public int EncoderSupportsAv1;
    public int SupportsHdr;
    public int MaxWidth;
    public int MaxHeight;

    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)]
    public string PreferredDecoderName;

    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)]
    public string PreferredEncoderName;
}

internal static unsafe class Utf8FixedHelper
{
    public static string Decode(byte* ptr, int maxBytes)
    {
        if (ptr == null || maxBytes <= 0) return string.Empty;
        int len = 0;
        while (len < maxBytes && ptr[len] != 0) len++;
        return len == 0 ? string.Empty : System.Text.Encoding.UTF8.GetString(ptr, len);
    }
}

[StructLayout(LayoutKind.Sequential)]
public struct OsmiumDesktopPairView
{
    public float SourceX;
    public float SourceY;
    public float SourceWidth;
    public float SourceHeight;
    public float DestinationX;
    public float DestinationY;
    public float DestinationWidth;
    public float DestinationHeight;
}

[StructLayout(LayoutKind.Sequential, Pack = 8)]
public unsafe struct OsmiumDisplayInfo
{
    public int Index;
    public int Width;
    public int Height;
    public int RefreshRate;
    public int Left;
    public int Top;
    public int IsPrimary;
    private fixed byte _name[128];
    private fixed byte _deviceName[128];

    public string Name
    {
        get
        {
            fixed (byte* p = _name)
                return Utf8FixedHelper.Decode(p, 128);
        }
    }

    public string DeviceName
    {
        get
        {
            fixed (byte* p = _deviceName)
                return Utf8FixedHelper.Decode(p, 128);
        }
    }
}

[StructLayout(LayoutKind.Sequential, Pack = 8)]
public unsafe struct OsmiumVirtualDisplayInfo
{
    public uint SlotId;
    public int DisplayIndex;
    public int Width;
    public int Height;
    public int RefreshRate;
    public int Left;
    public int Top;
    private fixed byte _deviceName[128];

    public string DeviceName
    {
        get
        {
            fixed (byte* p = _deviceName)
                return Utf8FixedHelper.Decode(p, 128);
        }
    }
}

[StructLayout(LayoutKind.Sequential, Pack = 8)]
public readonly record struct OsmiumVirtualDisplayPlacement(int Left, int Top, int Width, int Height);

[StructLayout(LayoutKind.Sequential, Pack = 8)]
public unsafe struct OsmiumAudioDeviceInfo
{
    public int Index;
    public int IsDefault;
    private fixed byte _id[256];
    private fixed byte _name[256];

    public string Id
    {
        get
        {
            fixed (byte* p = _id)
                return Utf8FixedHelper.Decode(p, 256);
        }
    }

    public string Name
    {
        get
        {
            fixed (byte* p = _name)
                return Utf8FixedHelper.Decode(p, 256);
        }
    }
}

[StructLayout(LayoutKind.Sequential, Pack = 8)]
public unsafe struct OsmiumGpuInfo
{
    public int AdapterIndex;
    public uint VendorId;
    public uint DeviceId;
    public uint SubSysId;
    public uint Revision;
    public uint LuidLow;
    public int LuidHigh;
    public uint DedicatedVideoMemoryMb;
    public int SupportsHardwareDecode;
    public int SupportsHardwareEncode;
    public int IsDefault;
    private fixed byte _id[96];
    private fixed byte _name[128];

    public string Id
    {
        get
        {
            fixed (byte* p = _id)
                return Utf8FixedHelper.Decode(p, 96);
        }
    }

    public string Name
    {
        get
        {
            fixed (byte* p = _name)
                return Utf8FixedHelper.Decode(p, 128);
        }
    }
}

[StructLayout(LayoutKind.Sequential, Pack = 8, CharSet = CharSet.Ansi)]
public struct OsmiumGamepadInfo
{
    public int JoystickIndex;
    public int InstanceId;
    public int IsGameController;
    public int ButtonCount;
    public int AxisCount;
    public int HatCount;

    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
    public string Name;

    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)]
    public string Guid;
}

[StructLayout(LayoutKind.Sequential, Pack = 8)]
public unsafe struct OsmiumGamepadLiveState
{
    public int Connected;
    public int ButtonsMask;
    public fixed short Axes[8];
    public fixed byte Hats[4];
    public int LastPressedButton;
    public int LastMovedAxis;
    public int LastMovedAxisDirection;
}

[StructLayout(LayoutKind.Sequential, Pack = 8)]
public unsafe struct OsmiumClientStats
{
    public uint ReceivedFrames;
    public uint DecodedFrames;
    public uint RenderedFrames;
    public uint DroppedFrames;
    public double Fps;
    public double BitrateMbps;
    public double DecodeLatencyMs;
    public uint RttMs;
    public int VideoWidth;
    public int VideoHeight;
    public int NativeWidth;
    public int NativeHeight;
    public int TransportRoute;
    public int LocalPort;
    public double PacketLossPercent;
    public ulong ReceivedPackets;
    public ulong LostPackets;
    public int ActiveDisplayIndex;
    public int MouseMode;
    public int VirtualMouseEngaged;
    public int EnableHdr;
    public int EnableYuv444;
    private fixed byte _codecName[32];
    private fixed byte _decoderName[64];
    private fixed byte _peerEndpoint[64];
    private fixed byte _localEndpoint[64];
    public int LinkSilentMs;

    public string CodecName
    {
        get
        {
            fixed (byte* p = _codecName)
                return Utf8FixedHelper.Decode(p, 32);
        }
    }

    public string DecoderName
    {
        get
        {
            fixed (byte* p = _decoderName)
                return Utf8FixedHelper.Decode(p, 64);
        }
    }

    public string PeerEndpoint
    {
        get
        {
            fixed (byte* p = _peerEndpoint)
                return Utf8FixedHelper.Decode(p, 64);
        }
    }

    public string LocalEndpoint
    {
        get
        {
            fixed (byte* p = _localEndpoint)
                return Utf8FixedHelper.Decode(p, 64);
        }
    }
}

[StructLayout(LayoutKind.Sequential, Pack = 8, CharSet = CharSet.Ansi)]
public struct OsmiumHostStats
{
    public uint EncodedFrames;
    public uint DroppedFrames;
    public double Fps;
    public double BitrateMbps;
    public double EncodeLatencyMs;
    public uint RttMs;
    public int CaptureWidth;
    public int CaptureHeight;
    public int TransportRoute;

    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
    public string CodecName;

    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)]
    public string EncoderName;

    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)]
    public string PeerEndpoint;
}

public enum OsmiumMicState
{
    Off,
    Pending,
    Capturing
}

internal enum OsmiumHostAudioMode
{
    Disabled = 0,
    Mixed = 1,
    Music = 2
}

[StructLayout(LayoutKind.Sequential, Pack = 8)]
public struct OsmiumHostConfig
{
    public int DisplayIndex;
    public int MaxWidth;
    public int MaxHeight;
    public int MaxFps;
    public int MaxBitrateKbps;
    public int CodecPreference;
    public int EncoderPreference;
    public int CaptureAudio;
    public int AllowInputControl;
    public int CaptureCursor;
    public int AllowRemoteDriverMgmt;
    public int RequireLocalDriverConfirm;
    [MarshalAs(UnmanagedType.LPUTF8Str)] public string? PreferredEncoderGpuId;
    [MarshalAs(UnmanagedType.LPUTF8Str)] public string? TargetDisplayDeviceName;
    public int IsExtendedDisplay;
    public int RelayMaxBitrateKbps;
    public int WakeDisplayOnConnect;
}

[StructLayout(LayoutKind.Sequential, Pack = 8)]
public struct OsmiumClientConfig
{
    [MarshalAs(UnmanagedType.LPUTF8Str)] public string? WindowTitle;
    public int TargetWidth;
    public int TargetHeight;
    public int Fps;
    public int BitrateKbps;
    public int WindowMode;
    public int CodecPreference;
    public int DecoderPreference;
    public int CaptureSysKeysMode;
    public int EnableVsync;
    public int EnableHdr;
    public int EnableYuv444;
    public int ShowPerformanceOverlay;
    public int AbsoluteMouseMode;
    public int MouseMode;
    public int AbsoluteTouchMode;
    public int SwapMouseButtons;
    public int ReverseScrollDirection;
    public int MultiController;
    public int SwapFaceButtons;
    public int GamepadMouse;
    public int BackgroundGamepad;
    public int MuteOnFocusLoss;
    public int KeepAwake;
    public int EnableVirtualSpeaker;
    public int EnableVirtualMic;
    [MarshalAs(UnmanagedType.LPUTF8Str)] public string? LocalMicDeviceId;
    [MarshalAs(UnmanagedType.LPUTF8Str)] public string? PreferredDecoderGpuId;
}

[UnmanagedFunctionPointer(CallingConvention.Cdecl)]
public delegate void OsmiumLogDelegate([MarshalAs(UnmanagedType.LPUTF8Str)] string message);

[UnmanagedFunctionPointer(CallingConvention.Cdecl)]
public delegate void OsmiumClientStartedDelegate(
    int width,
    int height,
    [MarshalAs(UnmanagedType.LPUTF8Str)] string codecName,
    [MarshalAs(UnmanagedType.LPUTF8Str)] string decoderName);

[UnmanagedFunctionPointer(CallingConvention.Cdecl)]
public delegate void OsmiumClientStatsDelegate(in OsmiumClientStats stats);

[UnmanagedFunctionPointer(CallingConvention.Cdecl)]
public delegate void OsmiumClientEndedDelegate(int reasonCode,
    [MarshalAs(UnmanagedType.LPUTF8Str)] string reasonMessage);

[UnmanagedFunctionPointer(CallingConvention.Cdecl)]
public delegate void OsmiumClientStatusJsonDelegate([MarshalAs(UnmanagedType.LPUTF8Str)] string statusJson);

[UnmanagedFunctionPointer(CallingConvention.Cdecl)]
public delegate void OsmiumClientCursorShapeDelegate(int shapeId);

[UnmanagedFunctionPointer(CallingConvention.Cdecl)]
public delegate void OsmiumClientCursorImageDelegate(int shapeId, int width, int height, int hotX, int hotY,
    int hasColor, IntPtr pixels, int length);

[UnmanagedFunctionPointer(CallingConvention.Cdecl)]
public delegate void OsmiumHostStatsDelegate(in OsmiumHostStats stats);

[UnmanagedFunctionPointer(CallingConvention.Cdecl)]
public delegate void OsmiumHostEndedDelegate(int reasonCode, [MarshalAs(UnmanagedType.LPUTF8Str)] string reasonMessage);

[UnmanagedFunctionPointer(CallingConvention.Cdecl)]
public delegate int OsmiumHostDriverConfirmDelegate(int actionType);

[UnmanagedFunctionPointer(CallingConvention.Cdecl)]
public delegate void OsmiumAuxDataDelegate(IntPtr data, int length);

[UnmanagedFunctionPointer(CallingConvention.Cdecl)]
public delegate int OsmiumHostVideoFrameDelegate(IntPtr data, int length, int codecId, int isKeyFrame,
    int width, int height, int colorFlags, ulong captureTimeUs);

[UnmanagedFunctionPointer(CallingConvention.Cdecl)]
public delegate int OsmiumRelaySendDelegate(IntPtr data, int length, int isDroppable);

[StructLayout(LayoutKind.Sequential, Pack = 8)]
public struct OsmiumClientCallbacks
{
    public IntPtr OnStarted;
    public IntPtr OnStatsUpdated;
    public IntPtr OnEnded;
    public IntPtr OnLog;
    public IntPtr OnStatusJson;
    public IntPtr OnAuxData;
}

[StructLayout(LayoutKind.Sequential, Pack = 8)]
public struct OsmiumHostCallbacks
{
    public IntPtr OnStatsUpdated;
    public IntPtr OnEnded;
    public IntPtr OnLog;
    public IntPtr OnConfirmDriverAction;
    public IntPtr OnAuxData;
    public IntPtr OnVideoFrame;
}

[StructLayout(LayoutKind.Sequential, Pack = 8)]
public struct OsmiumAdvancedTuning
{
    public int KcpIntervalMs;
    public int KcpMinRtoMs;
    public int KcpWndSize;
    public int SwapChainBufferCount;
    public int PresentSyncMode;
    public int SwDecodeThreads;
    public int HostGpuZeroCopyEncode;
    public int HostFecMode;
    public int HostCaptureMode;
}

public static partial class NativeMethods
{
    private const string DllName = "OsmiumEngine.dll";

    public static int Osmium_Init(
        string? gameControllerDbPath,
        OsmiumLogDelegate? logCallback) =>
        InitBinding.Value(gameControllerDbPath, logCallback);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_Shutdown();

    public static int Osmium_ProbeCapabilities(out OsmiumCapabilities outCaps) =>
        ProbeCapabilitiesBinding.Value(out outCaps);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_EnumDisplays([Out, MarshalUsing(CountElementName = nameof(maxCount))] OsmiumDisplayInfo[] outDisplays, int maxCount);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_EnumMicDevices([Out, MarshalUsing(CountElementName = nameof(maxCount))] OsmiumAudioDeviceInfo[] outDevices, int maxCount);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_EnumGpus([Out, MarshalUsing(CountElementName = nameof(maxCount))] OsmiumGpuInfo[] outGpus, int maxCount);

    [LibraryImport(DllName, StringMarshalling = StringMarshalling.Utf8)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    internal static partial IntPtr Osmium_AcquireVideoWarmup(string? preferredGpuId);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_GetDriverStatus(
        out int outHasUsbIp,
        out int outIsElevated,
        out int outIsSystem);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_InstallUsbIpDriver();

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_UninstallUsbIpDriver();

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_InstallVirtualDrivers();

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_UninstallVirtualDrivers();

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_GetVirtualDisplayDriverStatus(
        out int outInstalled,
        out int outReady,
        out int outActiveCount);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_InstallVirtualDisplayDriver();

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_UninstallVirtualDisplayDriver();

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_PlugVirtualDisplay(
        int width,
        int height,
        int refreshHz,
        int physicalWidthMm,
        int physicalHeightMm,
        out OsmiumVirtualDisplayInfo outInfo);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_UnplugVirtualDisplay(uint slotId);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_UnplugAllVirtualDisplays();

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_GetVirtualDisplayPlacement(uint slotId, out OsmiumVirtualDisplayPlacement placement);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_RestoreVirtualDisplayPlacement(uint slotId, in OsmiumVirtualDisplayPlacement placement);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_BeginHostDisplayBehavior(
        int behavior, int width, int height, int refreshHz, out OsmiumVirtualDisplayInfo outInfo);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_EndHostDisplayBehavior(uint slotId);

    [LibraryImport(DllName)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.AssemblyDirectory | DllImportSearchPath.System32)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_RunDisplayRecovery(nuint pipe, nuint ready, nuint owner);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_RunSystemService();

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_RunOneShotSasService();

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_RunInputAgent();

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_InstallSystemService();

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_UninstallSystemService();

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_IsSystemServiceRunning();

    public static int Osmium_GetConnectedGamepads(OsmiumGamepadInfo[] outGamepads, int maxCount) =>
        GetConnectedGamepadsBinding.Value(outGamepads, maxCount);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_PollGamepadState(int joystickIndex, out OsmiumGamepadLiveState outState);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_PollGamepadForId(int instanceId, out OsmiumGamepadLiveState raw,
        out OsmiumGamepadLiveState mapped);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static unsafe partial int Osmium_GetGamepadMappingForId(int instanceId, byte* output, int capacity);

    [LibraryImport(DllName, StringMarshalling = StringMarshalling.Utf8)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_AddGamepadMapping(
        string mappingString);

    public static int Osmium_CreateSessionTransport(
        string? stunHost, ushort stunPort, bool interfaceOnly, bool enableIPv6Direct, bool bypassLocalProxy,
        out IntPtr outTransport, System.Text.StringBuilder outLocalCandidatesJson, int jsonBufLen)
    {
        if (CreateTransportWithPolicyBinding.Value is { } create)
            return create(stunHost, stunPort, interfaceOnly ? 1 : 0, enableIPv6Direct ? 1 : 0,
                bypassLocalProxy ? 1 : 0, out outTransport, outLocalCandidatesJson, jsonBufLen);
        return CreateSessionTransportBinding.Value(stunHost, stunPort, interfaceOnly ? 1 : 0, enableIPv6Direct ? 1 : 0,
            out outTransport, outLocalCandidatesJson, jsonBufLen);
    }

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    internal static partial int Osmium_CreateLanTransport(uint localAddress, out IntPtr transport, out ushort port);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    internal static partial int Osmium_ConnectLanTransport(IntPtr transport, uint peerAddress, ushort peerPort,
        int localRole, byte[] key32, int isVirtualLan);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    internal static partial int Osmium_ResolveRelayProbeIpv4Route(
        uint destination, out uint interfaceIndex, out uint source);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_SetNatPunchConservative(int enabled);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_SetAdvancedTuning(in OsmiumAdvancedTuning tuning);

    [LibraryImport(DllName, StringMarshalling = StringMarshalling.Utf8)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_SetNetworkPreferences(
        int packetSizeOverride,
        int adapterPolicy,
        string? preferredAdapterId);

    [LibraryImport(DllName, StringMarshalling = StringMarshalling.Utf8)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_SetDataDirectory(string? dataDirectoryUtf8);

    [LibraryImport(DllName, StringMarshalling = StringMarshalling.Custom, StringMarshallingCustomType = typeof(AnsiStringMarshaller))]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ConfigureTransportP2pUpgrade(
        IntPtr transport,
        int enabled,
        string? stunHost,
        ushort stunPort,
        int initialDelayMs,
        int intervalMs);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_GetTransportRoute(IntPtr transport);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    internal static partial int Osmium_GetTransportLossSample(IntPtr transport);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_EnableVideoRecovery(IntPtr transport);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    internal static partial void Osmium_ConfigureMainlandP2p(IntPtr transport, int hint);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    internal static partial void Osmium_SetAutomaticRelayFallback(IntPtr transport, int enabled);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_SetTransportRelayPreference(IntPtr transport, int enabled);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_GetDirectRecoveryState(IntPtr transport);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_SetTransportPunchHint(IntPtr transport, int punchDelayMs, int samePublicNetwork);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    internal static partial void Osmium_CancelDirectProbe(IntPtr transport);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_CloseTransport(IntPtr transport);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_DestroyTransport(IntPtr transport);

    public static int Osmium_ConnectPeerP2P(
        IntPtr transport,
        byte[] sessionToken16,
        int localRole,
        string peerCandidatesJson,
        int punchTimeoutMs,
        out int outTransportRoute,
        System.Text.StringBuilder outActiveEndpoint,
        int endpointBufLen) =>
        ConnectPeerP2PBinding.Value(transport, sessionToken16, localRole, peerCandidatesJson, punchTimeoutMs, out outTransportRoute, outActiveEndpoint, endpointBufLen);

    public static int Osmium_EnableTransportRelay(
        IntPtr transport,
        byte[] sessionToken16,
        int localRole,
        OsmiumRelaySendDelegate onSendRelay,
        string? relayEndpointLabel) =>
        EnableTransportRelayBinding.Value(transport, sessionToken16, localRole, onSendRelay, relayEndpointLabel);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_PushTransportRelayPacket(
        IntPtr transport,
        byte[] data,
        int length);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_PushTransportRelayBatch(
        IntPtr transport,
        byte[] batchData,
        int batchLength);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_SetTransportKey(IntPtr transport, byte[] aesKey32);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_SetTransportEncryption(IntPtr transport, int enableEncryption);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_SetTransportKcpEnabled(IntPtr transport, int enableKcp);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_TransportGetKcpWaitSnd(IntPtr transport);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_TransportSendPacket(
        IntPtr transport,
        byte packetType,
        byte[]? payload,
        int payloadLen);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_TransportReceivePacket(
        IntPtr transport,
        out byte outPacketType,
        [Out, MarshalUsing(CountElementName = nameof(maxPayloadLen))] byte[] outPayload,
        int maxPayloadLen,
        int timeoutMs,
        out int outPayloadLen);

    public static int Osmium_AuthenticateClient(
        IntPtr transport,
        byte[] authTag32,
        in OsmiumClientConfig requestedProfile,
        int timeoutMs) =>
        AuthenticateClientBinding.Value(transport, authTag32, in requestedProfile, timeoutMs);

    public static int Osmium_WaitClientAuthHost(
        IntPtr transport,
        byte[] expectedTempTag32,
        byte[] expectedFixedTag32,
        int hasFixedCode,
        int timeoutMs,
        out OsmiumClientConfig outNegotiatedProfile) =>
        WaitClientAuthHostBinding.Value(transport, expectedTempTag32, expectedFixedTag32, hasFixedCode, timeoutMs, out outNegotiatedProfile);

    public static int Osmium_StartHostSession(
        IntPtr transport,
        in OsmiumHostConfig config,
        in OsmiumClientConfig negotiatedClientProfile,
        in OsmiumHostCallbacks callbacks,
        out IntPtr outHostHandle,
        bool fixedFrameRate = false,
        bool mirrorPhysicalDisplay = false)
    {
        var start = mirrorPhysicalDisplay ? StartMirroredHostSessionBinding.Value : StartHostSessionBinding.Value;
        int result = start(transport, in config, in negotiatedClientProfile, in callbacks, out outHostHandle);
        if (result != 0 && outHostHandle != IntPtr.Zero && fixedFrameRate)
        {
            try { Osmium_HostSetFixedFrameRate(outHostHandle, 1); }
            catch (EntryPointNotFoundException) { }
        }
        return result;
    }

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_StopHostSession(IntPtr hostHandle);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    internal static partial void Osmium_StopStalledHostSession(IntPtr hostHandle);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    private static partial void Osmium_HostSetFixedFrameRate(IntPtr hostHandle, int enabled);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_AttachHostAudioTransport(IntPtr hostHandle, IntPtr audioTransport);

    [LibraryImport(DllName, StringMarshalling = StringMarshalling.Utf16)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_HostAllowPrivacyScreen(IntPtr hostHandle, string? wallpaperPath);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_HostSetVirtualKeyboardPermission(IntPtr hostHandle, int allowed);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    internal static partial void Osmium_HostConfigureInputDrivers(IntPtr hostHandle, IntPtr callback);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_LocalConsent(int begin);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_HostSendAuxData(IntPtr hostHandle, byte[] data, int length);

    public static int Osmium_StartClientEmbedded(
        IntPtr transport,
        IntPtr swapChainPanelIUnknown,
        int initialWidth,
        int initialHeight,
        float dpiScale,
        in OsmiumClientConfig config,
        in OsmiumClientCallbacks callbacks,
        out IntPtr outClientHandle,
        bool viewOnly = false)
    {
        var start = viewOnly ? StartViewerEmbeddedBinding.Value : StartClientEmbeddedBinding.Value;
        outClientHandle = IntPtr.Zero;
        if (start == null) return 0;
        return start(transport, swapChainPanelIUnknown, initialWidth, initialHeight, dpiScale,
            in config, in callbacks, out outClientHandle);
    }

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_StopClientEmbedded(IntPtr clientHandle);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_AttachClientAudioTransport(IntPtr clientHandle, IntPtr audioTransport);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientResize(IntPtr clientHandle, int width, int height, float dpiScale);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientSetDisplayMode(IntPtr clientHandle, int mode);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientSetViewPan(IntPtr clientHandle, float panX, float panY);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientSetViewRotation(IntPtr clientHandle, int quarterTurns);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial uint Osmium_ClientPresentedFrameId(IntPtr clientHandle);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientSwitchDisplay(IntPtr clientHandle, int displayIndex);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientRequestDesktopPair(IntPtr clientHandle, uint requestId, int enabled);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientSetDesktopPairViews(IntPtr clientHandle, int enabled,
        in OsmiumDesktopPairView first, in OsmiumDesktopPairView second);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_ClientIsDesktopPairDisplayed(IntPtr clientHandle);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientSetSessionVirtualDisplay(
        IntPtr clientHandle, uint requestId, int width, int height, int refreshRate);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_ClientSetSuperScreen(
        IntPtr clientHandle, uint requestId, int width, int height, int refreshRate);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_HostSetSessionVirtualDisplayPermission(IntPtr hostHandle, int allowed);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientSetHostDisplaySetting(IntPtr clientHandle, uint displayToken,
        int displayIndex, int setting, int value);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientUpdateVideoParams(
        IntPtr clientHandle,
        int targetWidth,
        int targetHeight,
        int fps,
        int bitrateKbps,
        int enableHdr,
        int enableYuv444);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientSetMouseMode(IntPtr clientHandle, int mouseMode, int hideHostCursor);

    public static void Osmium_ClientSetCursorShapeCallback(IntPtr clientHandle,
        OsmiumClientCursorShapeDelegate? callback) =>
        ClientSetCursorShapeCallbackBinding.Value(clientHandle, callback);

    public static void Osmium_ClientSetCursorImageCallback(IntPtr clientHandle,
        OsmiumClientCursorImageDelegate? callback) =>
        ClientSetCursorImageCallbackBinding.Value?.Invoke(clientHandle, callback);

    [LibraryImport(DllName, StringMarshalling = StringMarshalling.Utf8)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientSetVirtualAudio(
        IntPtr clientHandle,
        int virtualSpeaker,
        int virtualMic,
        string? localMicDeviceId);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial OsmiumMicState Osmium_ClientGetMicState(IntPtr clientHandle);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientSendSystemAction(IntPtr clientHandle, int action);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_ClientSendLockPin(IntPtr clientHandle, ulong readyAtMs, [In] byte[] digits, int length);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientSendKey(IntPtr clientHandle, ushort vkCode, ushort scanCode, int isDown,
        int isExtended);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientSendKeyboardKey(
        IntPtr clientHandle, ushort scanCode, ushort vkCode, int edge, int mapping);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientResetKeyboard(IntPtr clientHandle);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientPreferVirtualKeyboard(IntPtr clientHandle, int preferred);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientSetInputBackend(IntPtr clientHandle, int useDriver);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientSelectInputBackend(IntPtr clientHandle, int backend);

    private static readonly Lazy<IntPtr> EngineModule = new(() =>
        NativeLibrary.Load(DllName, typeof(NativeMethods).Assembly, null));

    public static bool SupportsHidMaestroSelection => HidMaestroSelectionAvailable.Value;

    private static readonly Lazy<bool> HidMaestroSelectionAvailable =
        new(() => NativeLibrary.TryGetExport(EngineModule.Value, nameof(Osmium_ClientSelectInputBackend), out _));

    public static bool SupportsInputBackendSelection => InputBackendAvailable.Value;

    private static readonly Lazy<bool> InputBackendAvailable =
        new(() => NativeLibrary.TryGetExport(EngineModule.Value, nameof(Osmium_ClientSetInputBackend), out _));

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientSendUnicodeText(
        IntPtr clientHandle, [MarshalUsing(CountElementName = nameof(length))] byte[] text, int length);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientSendMouseMove(IntPtr clientHandle, int isAbsolute, float xOrDeltaX,
        float yOrDeltaY);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientSetMouseMotionMode(IntPtr clientHandle, int isAbsolute);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientSendMouseButton(IntPtr clientHandle, byte button, int isDown);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientReleaseHeldInput(IntPtr clientHandle, int includeKeys);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientSendMouseWheel(IntPtr clientHandle, short deltaX, short deltaY);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientPollInput(IntPtr clientHandle, int windowFocused);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientSetOverlayVisible(IntPtr clientHandle, int visible);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientSetVsync(IntPtr clientHandle, int enableVsync);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientSetMute(IntPtr clientHandle, int muted);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientMarkInterrupted(IntPtr clientHandle);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_ClientPollRecovery(IntPtr clientHandle, int visible);

    /// <summary>
    /// Local playback volume in [0, 1]. Applied on this machine only; the host
    /// keeps capturing and sending audio unchanged.
    /// </summary>
    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ClientSetOutputVolume(IntPtr clientHandle, float volume);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial int Osmium_ClientSendAuxData(IntPtr clientHandle, byte[] data, int length);

    public static int Osmium_RunClientSession(
        IntPtr transport,
        in OsmiumClientConfig config,
        in OsmiumClientCallbacks callbacks) =>
        RunClientSessionBinding.Value(transport, in config, in callbacks);

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_StopClientSession();

    [LibraryImport(DllName)]
    [UnmanagedCallConv(CallConvs = [typeof(CallConvCdecl)])]
    public static partial void Osmium_ToggleClientOverlay();

    // These exports use the runtime marshaler for legacy structs, callbacks, or writable strings.
    private static T GetEngineExport<T>(string name) where T : Delegate =>
        Marshal.GetDelegateForFunctionPointer<T>(NativeLibrary.GetExport(EngineModule.Value, name));

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate int InitExport(
        [MarshalAs(UnmanagedType.LPUTF8Str)] string? gameControllerDbPath,
        OsmiumLogDelegate? logCallback);

    private static readonly Lazy<InitExport> InitBinding =
        new(() => GetEngineExport<InitExport>(nameof(Osmium_Init)));

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate int ProbeCapabilitiesExport(out OsmiumCapabilities outCaps);

    private static readonly Lazy<ProbeCapabilitiesExport> ProbeCapabilitiesBinding =
        new(() => GetEngineExport<ProbeCapabilitiesExport>(nameof(Osmium_ProbeCapabilities)));

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate int GetConnectedGamepadsExport([Out] OsmiumGamepadInfo[] outGamepads, int maxCount);

    private static readonly Lazy<GetConnectedGamepadsExport> GetConnectedGamepadsBinding =
        new(() => GetEngineExport<GetConnectedGamepadsExport>(nameof(Osmium_GetConnectedGamepads)));

    [UnmanagedFunctionPointer(CallingConvention.Cdecl, CharSet = CharSet.Ansi)]
    private delegate int CreateSessionTransportExport(
        string? stunHost, ushort stunPort, int interfaceOnly, int enableIPv6Direct,
        out IntPtr outTransport, System.Text.StringBuilder outLocalCandidatesJson, int jsonBufLen);

    private static readonly Lazy<CreateSessionTransportExport> CreateSessionTransportBinding =
        new(() => GetEngineExport<CreateSessionTransportExport>(nameof(Osmium_CreateSessionTransport)));

    [UnmanagedFunctionPointer(CallingConvention.Cdecl, CharSet = CharSet.Ansi)]
    private delegate int CreateTransportWithPolicyExport(
        string? stunHost, ushort stunPort, int interfaceOnly, int enableIPv6Direct, int bypassLocalProxy,
        out IntPtr outTransport, System.Text.StringBuilder outLocalCandidatesJson, int jsonBufLen);

    private static readonly Lazy<CreateTransportWithPolicyExport?> CreateTransportWithPolicyBinding =
        new(() => NativeLibrary.TryGetExport(EngineModule.Value, "Osmium_CreateSessionTransportWithPolicy", out var address)
            ? Marshal.GetDelegateForFunctionPointer<CreateTransportWithPolicyExport>(address) : null);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl, CharSet = CharSet.Ansi)]
    private delegate int ConnectPeerP2PExport(
        IntPtr transport,
        byte[] sessionToken16,
        int localRole,
        string peerCandidatesJson,
        int punchTimeoutMs,
        out int outTransportRoute,
        System.Text.StringBuilder outActiveEndpoint,
        int endpointBufLen);

    private static readonly Lazy<ConnectPeerP2PExport> ConnectPeerP2PBinding =
        new(() => GetEngineExport<ConnectPeerP2PExport>(nameof(Osmium_ConnectPeerP2P)));

    [UnmanagedFunctionPointer(CallingConvention.Cdecl, CharSet = CharSet.Ansi)]
    private delegate int EnableTransportRelayExport(
        IntPtr transport,
        byte[] sessionToken16,
        int localRole,
        OsmiumRelaySendDelegate onSendRelay,
        string? relayEndpointLabel);

    private static readonly Lazy<EnableTransportRelayExport> EnableTransportRelayBinding =
        new(() => GetEngineExport<EnableTransportRelayExport>(nameof(Osmium_EnableTransportRelay)));

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate int AuthenticateClientExport(
        IntPtr transport,
        byte[] authTag32,
        in OsmiumClientConfig requestedProfile,
        int timeoutMs);

    private static readonly Lazy<AuthenticateClientExport> AuthenticateClientBinding =
        new(() => GetEngineExport<AuthenticateClientExport>(nameof(Osmium_AuthenticateClient)));

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate int WaitClientAuthHostExport(
        IntPtr transport,
        byte[] expectedTempTag32,
        byte[] expectedFixedTag32,
        int hasFixedCode,
        int timeoutMs,
        out OsmiumClientConfig outNegotiatedProfile);

    private static readonly Lazy<WaitClientAuthHostExport> WaitClientAuthHostBinding =
        new(() => GetEngineExport<WaitClientAuthHostExport>(nameof(Osmium_WaitClientAuthHost)));

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate int StartHostSessionExport(
        IntPtr transport,
        in OsmiumHostConfig config,
        in OsmiumClientConfig negotiatedClientProfile,
        in OsmiumHostCallbacks callbacks,
        out IntPtr outHostHandle);

    private static readonly Lazy<StartHostSessionExport> StartHostSessionBinding =
        new(() => GetEngineExport<StartHostSessionExport>(nameof(Osmium_StartHostSession)));

    private static readonly Lazy<StartHostSessionExport> StartMirroredHostSessionBinding =
        new(() => NativeLibrary.TryGetExport(EngineModule.Value, "Osmium_StartMirroredHostSession", out var address)
            ? Marshal.GetDelegateForFunctionPointer<StartHostSessionExport>(address)
            : StartHostSessionBinding.Value);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate int StartClientEmbeddedExport(
        IntPtr transport,
        IntPtr swapChainPanelIUnknown,
        int initialWidth,
        int initialHeight,
        float dpiScale,
        in OsmiumClientConfig config,
        in OsmiumClientCallbacks callbacks,
        out IntPtr outClientHandle);

    private static readonly Lazy<StartClientEmbeddedExport> StartClientEmbeddedBinding =
        new(() => GetEngineExport<StartClientEmbeddedExport>(nameof(Osmium_StartClientEmbedded)));

    private static readonly Lazy<StartClientEmbeddedExport?> StartViewerEmbeddedBinding =
        new(() => NativeLibrary.TryGetExport(EngineModule.Value, "Osmium_StartViewerEmbedded", out var address)
            ? Marshal.GetDelegateForFunctionPointer<StartClientEmbeddedExport>(address) : null);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void ClientSetCursorShapeCallbackExport(IntPtr clientHandle,
        OsmiumClientCursorShapeDelegate? callback);

    private static readonly Lazy<ClientSetCursorShapeCallbackExport> ClientSetCursorShapeCallbackBinding =
        new(() => GetEngineExport<ClientSetCursorShapeCallbackExport>(nameof(Osmium_ClientSetCursorShapeCallback)));

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void ClientSetCursorImageCallbackExport(IntPtr clientHandle,
        OsmiumClientCursorImageDelegate? callback);

    private static readonly Lazy<ClientSetCursorImageCallbackExport?> ClientSetCursorImageCallbackBinding =
        new(() => NativeLibrary.TryGetExport(EngineModule.Value, nameof(Osmium_ClientSetCursorImageCallback), out var address)
            ? Marshal.GetDelegateForFunctionPointer<ClientSetCursorImageCallbackExport>(address)
            : null);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate int RunClientSessionExport(
        IntPtr transport,
        in OsmiumClientConfig config,
        in OsmiumClientCallbacks callbacks);

    private static readonly Lazy<RunClientSessionExport> RunClientSessionBinding =
        new(() => GetEngineExport<RunClientSessionExport>(nameof(Osmium_RunClientSession)));
}
