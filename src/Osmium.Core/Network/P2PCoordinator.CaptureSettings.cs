using System.Runtime.InteropServices;
using Osmium.Core.Interop;
using Osmium.Core.Models;

namespace Osmium.Core.Network;

public sealed partial class P2PCoordinator
{
    private static int _videoWarmupActive;

    private void PrepareVideoAdapter(string? preferredGpuId)
    {
        if (Interlocked.Exchange(ref _videoWarmupActive, 1) != 0) return;
        _ = Task.Run(async () =>
        {
            try
            {
                var device = NativeMethods.Osmium_AcquireVideoWarmup(preferredGpuId);
                if (device == IntPtr.Zero) return;
                try
                {
                    await Task.Delay(TimeSpan.FromSeconds(2)).ConfigureAwait(false);
                }
                finally
                {
                    Marshal.Release(device);
                }
            }
            catch (EntryPointNotFoundException) { }
            catch (Exception ex)
            {
                _log.Warn($"Video warm-up unavailable: {ex.Message}");
            }
            finally
            {
                Volatile.Write(ref _videoWarmupActive, 0);
            }
        });
    }

    public static int PreferredHostDisplay(OsmiumSettings settings, IReadOnlyList<OsmiumDisplayInfo> displays)
    {
        var name = settings.HostDisplayName;
        int primary = -1, preferred = -1, matches = 0;
        foreach (var display in displays)
        {
            if (display.Width <= 0 || display.Height <= 0) continue;
            if (display.IsPrimary != 0 || primary < 0) primary = display.Index;
            bool sameSlot = display.Index == settings.HostDisplayIndex;
            if (string.IsNullOrEmpty(name) ? sameSlot : display.DeviceName == name)
            {
                if (sameSlot) return display.Index;
                preferred = display.Index;
                matches++;
            }
        }
        // A friendly name alone is ambiguous when multiple identical panels remain.
        return matches == 1 ? preferred : primary;
    }

    private static int StartingDisplay(OsmiumSettings settings)
    {
        if (string.IsNullOrEmpty(settings.HostDisplayName)) return settings.HostDisplayIndex;
        var displays = new OsmiumDisplayInfo[16];
        int count = NativeMethods.Osmium_EnumDisplays(displays, displays.Length);
        return PreferredHostDisplay(settings, new ArraySegment<OsmiumDisplayInfo>(displays, 0, count));
    }

    private OsmiumHostConfig CreateHostCaptureConfig(OsmiumSettings settings, bool viewOnly, bool isWebClient)
    {
        bool allowInput = !viewOnly && settings.HostAllowInputControl && EffectiveAllowRemoteControl;
        var audioMode = isWebClient ? OsmiumHostAudioMode.Mixed : OsmiumHostAudioMode.Music;
        return new OsmiumHostConfig
        {
            DisplayIndex = StartingDisplay(settings),
            MaxWidth = settings.HostMaxWidth,
            MaxHeight = settings.HostMaxHeight,
            MaxFps = settings.HostLimitVideoRates ? settings.HostMaxFps : 0,
            MaxBitrateKbps = settings.HostLimitVideoRates ? settings.HostMaxBitrateKbps : 0,
            RelayMaxBitrateKbps = GetEffectiveRelayMaxBitrateKbps(),
            CodecPreference = (int)settings.HostCodec,
            EncoderPreference = (int)settings.HostEncoderMode,
            CaptureAudio = (int)(settings.HostCaptureAudio ? audioMode : OsmiumHostAudioMode.Disabled),
            AllowInputControl = allowInput ? 1 : 0,
            CaptureCursor = settings.HostCaptureCursor ? 1 : 0,
            AllowRemoteDriverMgmt = allowInput && settings.HostAllowRemoteDriverMgmt ? 1 : 0,
            RequireLocalDriverConfirm = settings.HostRequireDriverConfirm ? 1 : 0,
            WakeDisplayOnConnect = settings.HostWakeDisplayOnConnect ? 1 : 0,
            PreferredEncoderGpuId = string.IsNullOrWhiteSpace(settings.PreferredEncoderGpuId)
                ? null
                : settings.PreferredEncoderGpuId.Trim()
        };
    }

    private OsmiumClientConfig CreateClientConfig(string target, string title)
    {
        var settings = _settings.Settings;
        var profile = _settings.GetSessionProfile(target);
        int fpsPreference = profile?.Fps is int pf && pf != 0 ? pf : settings.Fps;
        int fps = OsmiumSettings.ResolveStreamFps(fpsPreference);
        int targetWidth = profile?.TargetWidth ?? settings.TargetWidth;
        int targetHeight = profile?.TargetHeight ?? settings.TargetHeight;
        bool enableYuv444 = profile?.EnableYuv444 ?? settings.EnableYuv444;
        bool autoBitrate = profile?.AutoAdjustBitrate ?? settings.AutoAdjustBitrate;
        int bitrateKbps = autoBitrate
            ? Math.Min(OsmiumSettings.GetDefaultBitrateKbps(targetWidth, targetHeight, fps, enableYuv444),
                settings.UnlockBitrate ? 500000 : 150000)
            : (profile?.BitrateKbps is int pb && pb > 0 ? pb : settings.BitrateKbps);
        string micId = profile?.LocalMicDeviceId ?? settings.PreferredLocalMicDeviceId;
        return new OsmiumClientConfig
        {
            WindowTitle = title,
            TargetWidth = targetWidth,
            TargetHeight = targetHeight,
            Fps = fps,
            BitrateKbps = bitrateKbps,
            WindowMode = (int)settings.WindowMode,
            CodecPreference = (int)settings.VideoCodec,
            DecoderPreference = (int)settings.VideoDecoderMode,
            CaptureSysKeysMode = (int)settings.CaptureSysKeys,
            EnableVsync = (profile?.EnableVsync ?? settings.EnableVsync) ? 1 : 0,
            EnableHdr = (profile?.EnableHdr ?? settings.EnableHdr) ? 1 : 0,
            EnableYuv444 = enableYuv444 ? 1 : 0,
            AbsoluteMouseMode = settings.AbsoluteMouseMode ? 1 : 0,
            MouseMode = (int)(profile?.MouseMode ?? settings.PreferredMouseMode),
            AbsoluteTouchMode = settings.AbsoluteTouchMode ? 1 : 0,
            SwapMouseButtons = settings.SwapMouseButtons ? 1 : 0,
            ReverseScrollDirection = settings.ReverseScrollDirection ? 1 : 0,
            MultiController = settings.MultiController ? 1 : 0,
            SwapFaceButtons = settings.SwapFaceButtons ? 1 : 0,
            GamepadMouse = settings.GamepadMouse ? 1 : 0,
            BackgroundGamepad = settings.BackgroundGamepad ? 1 : 0,
            MuteOnFocusLoss = settings.MuteOnFocusLoss ? 1 : 0,
            KeepAwake = settings.KeepAwake ? 1 : 0,
            EnableVirtualSpeaker = (profile?.VirtualSpeaker ?? settings.MuteHostSpeakers) ? 1 : 0,
            EnableVirtualMic = profile?.VirtualMic == true ? 1 : 0,
            LocalMicDeviceId = string.IsNullOrWhiteSpace(micId) ? null : micId,
            PreferredDecoderGpuId = string.IsNullOrWhiteSpace(settings.PreferredDecoderGpuId)
                ? null
                : settings.PreferredDecoderGpuId.Trim()
        };
    }
}
