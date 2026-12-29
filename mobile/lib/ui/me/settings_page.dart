import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:osmium_mobile/ui/quick_launch/steam_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:osmium_network/crash_reports.dart';

import 'package:osmium_mobile/core/constants/osmium_constants.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/mobile_platform.dart';
import 'package:osmium_mobile/core/models/osmium_settings.dart';
import 'package:osmium_mobile/core/models/stream_display_options.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/ui/shared/app_background.dart';
import 'package:osmium_mobile/services/engine/platform_bridge.dart';
import 'package:osmium_mobile/services/signaling/signaling_client.dart';
import 'package:osmium_mobile/state/app_background.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/auth/login_page.dart';
import 'package:osmium_mobile/ui/me/about_page.dart';
import 'package:osmium_mobile/ui/me/background_settings_card.dart';
import 'package:osmium_mobile/ui/me/session_debug_logs_page.dart';
import 'package:osmium_mobile/ui/me/theme_color_picker.dart';
import 'package:osmium_mobile/ui/shared/home_widgets.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';

/// Main Settings page matching Image 1:
/// flat top bar ("设置"), standalone white switch card with explanatory helper
/// text + inline blue action link, second grouped white card with toggle and
/// arrow rows, and pinned full-width white bottom card button ("退出登录").
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  void _update(OsmiumSettings next) {
    OsmiumHaptics.selection();
    ref.read(appControllerProvider).updateSettings(next);
  }

  Future<void> _editServerAddress(String currentOverride) async {
    final saved = await showMiuixInputDialog(
      context: context,
      title: context.l10n.serverAddress,
      summary: context.l10n.serverAddressHint(
        OsmiumConstants.defaultSignalingUrl,
      ),
      initialValue: currentOverride,
      hintText: OsmiumConstants.defaultSignalingUrl,
      keyboardType: TextInputType.url,
      extraActionLabel: currentOverride.isNotEmpty
          ? context.l10n.restoreTheDefaultServer
          : null,
      extraActionResult: '',
      validator: (raw) => SignalingClient.isValidServerOverride(raw)
          ? null
          : context.l10n.enterAValidServerAddressOrLeaveItEmptyForTheOffi,
    );
    if (saved != null && mounted) {
      OsmiumHaptics.confirm();
      final app = ref.read(appControllerProvider);
      await app.updateSettings(
        app.settings.copyWith(
          signalingServerOverride: SignalingClient.normalizeServerOverride(
            saved,
          ),
        ),
      );
    }
  }

  Future<void> _confirmSignOut() async {
    final ok = await showMiuixConfirmDialog(
      context: context,
      title: context.l10n.signOut,
      confirmLabel: context.l10n.exit,
      destructive: true,
    );
    if (ok && mounted) {
      OsmiumHaptics.confirm();
      await ref.read(appControllerProvider).logout();
      if (mounted) Navigator.of(context).pop();
    }
  }

  void _openAbout() {
    final bridge = ref.read(platformBridgeProvider);
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => AboutPage(platformBridge: bridge)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appControllerProvider);
    final s = app.settings;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    return AppBackgroundScaffold(
      backgroundColor: OsmiumColors.pageBg(isDark),
      body: Column(
        children: [
          MobileTopBar(title: isZh ? '设置' : 'Settings'),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final hPad = responsiveHorizontalPadding(constraints.maxWidth);
                return Column(
                  children: [
                    Expanded(
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(
                          parent: BouncingScrollPhysics(),
                        ),
                        padding: EdgeInsets.fromLTRB(hPad, 14, hPad, 20),
                        children: [
                          // Top standalone toggle card (Image 1)
                          MobileCard(
                            radius: 14,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 14,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    context.l10n.endToEndEncryption,
                                    style: TextStyle(
                                      fontFamily: OsmiumTheme.fontFamily,
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w500,
                                      color: OsmiumColors.textPrimary(isDark),
                                    ),
                                  ),
                                ),
                                MobileSwitch(
                                  value: s.enableEncryption,
                                  onChanged: (v) => _update(
                                    s.copyWith(enableEncryption: v),
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // Explanatory note with inline blue link (Image 1)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 10, 14, 18),
                            child: Text.rich(
                              TextSpan(
                                style: TextStyle(
                                  fontFamily: OsmiumTheme.fontFamily,
                                  fontSize: 12.5,
                                  height: 1.55,
                                  color: OsmiumColors.textSecondary(isDark),
                                ),
                                children: [
                                  TextSpan(
                                    text: isZh
                                        ? '开启后，远控会话的音视频流与键鼠控制指令均采用端到端加密传输，确保远程操控过程安全私密。如需自建私有信令服务器，可前往'
                                        : 'When enabled, remote media and input traffic use end-to-end encryption. To configure a custom signaling endpoint, open ',
                                  ),
                                  TextSpan(
                                    text: isZh
                                        ? ' 配置服务器地址'
                                        : 'Server address',
                                    style: TextStyle(
                                      color: OsmiumColors.brand(isDark),
                                      fontWeight: FontWeight.w500,
                                    ),
                                    recognizer: TapGestureRecognizer()
                                      ..onTap = () => _editServerAddress(
                                        s.signalingServerOverride,
                                      ),
                                  ),
                                ],
                              ),
                            ),
                          ),

                          // Second grouped card (Image 1)
                          MobileCard(
                            radius: 14,
                            child: Column(
                              children: [
                                _SwitchRow(
                                  title: context.l10n.showControllerOnlyDevices,
                                  subtitle: context.l10n.showControllerOnlyDevicesHint,
                                  value: s.showControllerOnlyDevices,
                                  onChanged: (value) => _update(
                                    s.copyWith(showControllerOnlyDevices: value),
                                  ),
                                ),
                                const MobileDivider(),
                                MobileListTile(
                                  title: context.l10n.serverAddress,
                                  trailingText:
                                      s.signalingServerOverride.isEmpty
                                      ? context.l10n.defaultOfficialServer
                                      : s.signalingServerOverride,
                                  onTap: () => _editServerAddress(
                                    s.signalingServerOverride,
                                  ),
                                ),
                                const MobileDivider(),
                                MobileListTile(
                                  title: context.l10n.about,
                                  onTap: _openAbout,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                          MobileCard(
                            radius: 14,
                            child: Column(
                              children: [
                                if (app.isLoggedIn)
                                  MobileListTile(
                                    title: context.l10n.steamSettings,
                                    subtitle: context.l10n.steamPolicyHint,
                                    onTap: () => openSteamModes(context, steamControls(context, app)),
                                  ),
                                MobileListTile(
                                  title: context.l10n.crashReporting,
                                  subtitle: context.l10n.crashReportingHint,
                                  showChevron: false,
                                  trailing: MobileSwitch(
                                    value: CrashReports.enabled,
                                    onChanged: (value) {
                                      if (!CrashReports.setEnabled(value)) {
                                        showMiuixToast(context, context.l10n.crashReportingFailed);
                                      }
                                      setState(() {});
                                    },
                                  ),
                                ),
                                const MobileDivider(),
                                MobileListTile(
                                  title: context.l10n.sessionDebugMode,
                                  subtitle: context.l10n.sessionDebugModeHint,
                                  showChevron: false,
                                  trailing: MobileSwitch(
                                    value: s.sessionDebugLogging,
                                    onChanged: (value) => _update(
                                      s.copyWith(sessionDebugLogging: value),
                                    ),
                                  ),
                                ),
                                const MobileDivider(),
                                MobileListTile(
                                  title: context.l10n.sessionDebugLogs,
                                  subtitle: context.l10n.sessionDebugLogsHint,
                                  onTap: () => Navigator.of(context).push<void>(
                                    MaterialPageRoute(
                                      builder: (_) => SessionDebugLogsPage(
                                        platformBridge: ref.read(
                                          platformBridgeProvider,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Pinned bottom sign-out / sign-in white button (Image 1)
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        hPad,
                        8,
                        hPad,
                        bottomPad + 20,
                      ),
                      child: app.isLoggedIn
                          ? MobileBottomActionButton(
                              label: context.l10n.signOut,
                              danger: true,
                              onTap: _confirmSignOut,
                            )
                          : MobileBottomActionButton(
                              label: context.l10n.signIn2,
                              danger: false,
                              onTap: () {
                                Navigator.of(context).push<bool>(
                                  MaterialPageRoute(
                                    builder: (_) => const LoginPage(),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Control Settings sub-page opened from the Me tab menu.
class ControlSettingsPage extends ConsumerWidget {
  const ControlSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(appControllerProvider.select((c) => c.settings));
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    void update(OsmiumSettings next) {
      OsmiumHaptics.selection();
      ref.read(appControllerProvider).updateSettings(next);
    }

    return AppBackgroundScaffold(
      backgroundColor: OsmiumColors.pageBg(isDark),
      body: Column(
        children: [
          MobileTopBar(title: context.l10n.control),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final hPad = responsiveHorizontalPadding(constraints.maxWidth);
                return ListView(
                  padding: EdgeInsets.fromLTRB(hPad, 14, hPad, bottomPad + 24),
                  children: [
                    MobileCard(
                      child: Column(
                        children: [
                          MobileOptionTile<ControlMode>(
                            title: context.l10n.defaultControlMode,
                            options: ControlMode.values,
                            value: s.controlMode,
                            labelFor: (mode) => mode == ControlMode.directTouch
                                ? context.l10n.screenTouch2
                                : context.l10n.precisionMouse,
                            onSelected: (mode) =>
                                update(s.copyWith(controlMode: mode)),
                          ),
                          const MobileDivider(),
                          _SwitchRow(
                            title: context.l10n.defaultPrecisionMouseAcceleration,
                            value: s.precisionMouseAccelerationEnabled,
                            onChanged: (v) => update(
                              s.copyWith(precisionMouseAccelerationEnabled: v),
                            ),
                          ),
                          const MobileDivider(),
                          _SwitchRow(
                            title: context.l10n.precisionMagnifier,
                            value: s.precisionMagnifierEnabled,
                            onChanged: (v) =>
                                update(s.copyWith(precisionMagnifierEnabled: v)),
                          ),
                          const MobileDivider(),
                          _SwitchRow(
                            title: context.l10n.precisionMouseBottomBar,
                            value: s.precisionDockEnabled,
                            onChanged: (v) =>
                                update(s.copyWith(precisionDockEnabled: v)),
                          ),
                          const MobileDivider(),
                          _SwitchRow(
                            title: context.l10n.pinchToZoom,
                            value: s.pinchZoomEnabled,
                            onChanged: (v) =>
                                update(s.copyWith(pinchZoomEnabled: v)),
                          ),
                          const MobileDivider(),
                          _SwitchRow(
                            title: context.l10n.autoShowKeyboard,
                            value: s.autoShowIme,
                            onChanged: (v) => update(s.copyWith(autoShowIme: v)),
                          ),
                          const MobileDivider(),
                          if (Platform.isAndroid)
                            _PhysicalKeyboardShortcutsTile(
                              bridge: ref.read(platformBridgeProvider),
                            )
                          else
                            MobileListTile(
                              title: context.l10n.physicalKeyboardShortcuts,
                              subtitle: isHarmonyOS ? context.l10n.harmonyKeyboardHint : context.l10n.iosPhysicalKeyboardShortcutsHint,
                              showChevron: false,
                            ),
                          const MobileDivider(),
                          _SwitchRow(
                            title: context.l10n.altCapsLockAsAltTab,
                            subtitle: context.l10n.altCapsLockAsAltTabHint,
                            value: s.altCapsLockAsAltTab,
                            onChanged: (v) => update(
                              s.copyWith(altCapsLockAsAltTab: v),
                            ),
                          ),
                          const MobileDivider(),
                          _SwitchRow(
                            title: context.l10n.haptics,
                            value: s.enableHaptics,
                            onChanged: (v) =>
                                update(s.copyWith(enableHaptics: v)),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Video & Performance Settings sub-page opened from the Me tab menu.
class VideoSettingsPage extends ConsumerWidget {
  const VideoSettingsPage({super.key});

  static const _bitratesStandard = <int>[
    6000,
    12000,
    20000,
    35000,
    50000,
    80000,
    100000,
    150000,
  ];
  static const _bitratesUnlocked = <int>[
    6000,
    12000,
    20000,
    35000,
    50000,
    80000,
    100000,
    150000,
    250000,
    350000,
    500000,
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(appControllerProvider.select((c) => c.settings));
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final codecLabels = [context.l10n.auto, 'H.264', 'HEVC', 'AV1'];
    final codecs = [
      VideoCodecPref.auto,
      VideoCodecPref.h264,
      if (!isHarmonyOS || ref.read(osmiumEngineProvider).supportsHevc) VideoCodecPref.hevc,
      if ((!Platform.isIOS && !isHarmonyOS) || ref.read(osmiumEngineProvider).supportsAv1)
        VideoCodecPref.av1,
    ];

    void update(OsmiumSettings next) {
      OsmiumHaptics.selection();
      ref.read(appControllerProvider).updateSettings(next);
    }

    final resolutionOptions = s.streamResolutionOptions();
    final frameRateOptions = s.streamFrameRateOptions();

    final bitrateOptions = s.unlockBitrate
        ? _bitratesUnlocked
        : _bitratesStandard;
    final clampedBitrate = s.desiredBitrateKbps.clamp(2000, s.maxBitrateKbps);
    final bitrates = s.autoBitrate || bitrateOptions.contains(clampedBitrate)
        ? bitrateOptions
        : ([...bitrateOptions, clampedBitrate]..sort());

    return AppBackgroundScaffold(
      backgroundColor: OsmiumColors.pageBg(isDark),
      body: Column(
        children: [
          MobileTopBar(title: context.l10n.picturePerformance),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final hPad = responsiveHorizontalPadding(constraints.maxWidth);
                return ListView(
                  padding: EdgeInsets.fromLTRB(hPad, 14, hPad, bottomPad + 24),
                  children: [
                    MobileCard(
                      child: Column(
                        children: [
                          MobileOptionTile<StreamDisplayOption<StreamResolution>>(
                            title: context.l10n.streamResolution,
                            options: resolutionOptions.choices,
                            value: resolutionOptions.selected,
                            labelFor: (option) => streamDisplayOptionLabel(
                              context,
                              option,
                              streamResolutionLabel,
                            ),
                            onSelected: (option) =>
                                update(s.withStreamResolution(option)),
                          ),
                          const MobileDivider(),
                          MobileOptionTile<StreamDisplayOption<int>>(
                            title: context.l10n.frameRate,
                            options: frameRateOptions.choices,
                            value: frameRateOptions.selected,
                            labelFor: (option) => streamDisplayOptionLabel(
                              context,
                              option,
                              streamFrameRateLabel,
                            ),
                            onSelected: (option) =>
                                update(s.withStreamFrameRate(option)),
                          ),
                          const MobileDivider(),
                          MobileOptionTile<int>(
                            title: context.l10n.bitrate,
                            options: [0, ...bitrates],
                            value: s.autoBitrate ? 0 : clampedBitrate,
                            labelFor: (bitrate) => bitrate == 0
                                ? context.l10n.auto
                                : '${bitrate ~/ 1000} Mbps',
                            onSelected: (bitrate) => update(
                              s.copyWith(
                                autoBitrate: bitrate == 0,
                                desiredBitrateKbps: bitrate == 0 ? null : bitrate,
                              ),
                            ),
                          ),
                          const MobileDivider(),
                          _SwitchRow(
                            title: context.l10n.unlockHighBitrateCap500Mbps,
                            subtitle: context
                                .l10n
                                .str150MbpsByDefaultUpTo500MbpsWhenEnabled,
                            value: s.unlockBitrate,
                            onChanged: (v) => update(
                              s.copyWith(
                                unlockBitrate: v,
                                desiredBitrateKbps: v
                                    ? s.desiredBitrateKbps
                                    : s.desiredBitrateKbps.clamp(
                                        2000,
                                        OsmiumSettings.defaultMaxBitrateKbps,
                                      ),
                              ),
                            ),
                          ),
                          const MobileDivider(),
                          MobileOptionTile<VideoCodecPref>(
                            title: context.l10n.codec,
                            options: codecs,
                            value: codecs.contains(s.codecPref) ? s.codecPref : codecs.last,
                            labelFor: (codec) => codecLabels[codec.index],
                            onSelected: (codec) =>
                                update(s.copyWith(codecPref: codec)),
                          ),
                          const MobileDivider(),
                          if (usesAndroidVideoPolicy)
                            MobileListTile(
                              title: 'HDR',
                              subtitle: isHarmonyOS ? context.l10n.harmonySdrHint : context.l10n.androidHdrToneMapping,
                              showChevron: false,
                            )
                          else
                            _SwitchRow(
                              title: 'HDR',
                              value: s.enableHdr,
                              onChanged: (v) => update(s.copyWith(enableHdr: v)),
                            ),
                          const MobileDivider(),
                          _SwitchRow(
                            title: 'YUV 4:4:4',
                            value: s.enableYuv444,
                            onChanged: (v) =>
                                update(s.copyWith(enableYuv444: v)),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Audio & Network Transfer Settings sub-page opened from the Me tab menu.
class AudioTransferSettingsPage extends ConsumerWidget {
  const AudioTransferSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(appControllerProvider.select((c) => c.settings));
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final modeLabels = [
      context.l10n.auto,
      context.l10n.punchOnly,
      context.l10n.directOnly,
      context.l10n.relayOnly,
    ];

    void update(OsmiumSettings next) {
      OsmiumHaptics.selection();
      ref.read(appControllerProvider).updateSettings(next);
    }

    return AppBackgroundScaffold(
      backgroundColor: OsmiumColors.pageBg(isDark),
      body: Column(
        children: [
          MobileTopBar(title: context.l10n.audioTransfer2),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final hPad = responsiveHorizontalPadding(constraints.maxWidth);
                return ListView(
                  padding: EdgeInsets.fromLTRB(hPad, 14, hPad, bottomPad + 24),
                  children: [
                    MobileCard(
                      child: Column(
                        children: [
                          _SwitchRow(
                            title: context.l10n.remoteAudio,
                            value: s.enableAudio,
                            onChanged: (v) =>
                                update(s.copyWith(enableAudio: v)),
                          ),
                          const MobileDivider(),
                          MobileOptionTile<RemoteConnectionMode>(
                            title: context.l10n.connectionMode,
                            subtitle: context
                                .l10n
                                .appliesToConnectionsStartedHerePunchOnlyAndDirec,
                            options: RemoteConnectionMode.values,
                            value: s.connectionMode,
                            labelFor: (mode) => modeLabels[mode.index],
                            onSelected: (mode) =>
                                update(s.copyWith(connectionMode: mode)),
                          ),
                          const MobileDivider(),
                          _SwitchRow(
                            title: context.l10n.bypassLocalProxy,
                            subtitle: context.l10n.bypassLocalProxyHint,
                            value: s.bypassLocalProxy,
                            onChanged: (v) =>
                                update(s.copyWith(bypassLocalProxy: v)),
                          ),
                          const MobileDivider(),
                          _SwitchRow(
                            title: context.l10n.ipv6Direct,
                            subtitle: context.l10n.ipv6DirectHint,
                            value: s.enableIpv6Direct,
                            onChanged: (v) =>
                                update(s.copyWith(enableIpv6Direct: v)),
                          ),
                          const MobileDivider(),
                          _SwitchRow(
                            title: context.l10n.conservativePunching,
                            subtitle: context
                                .l10n
                                .turnOnWhenTheRouterDropsOrStuttersLowersP2pProbe,
                            value: s.conservativeNatPunch,
                            onChanged: (v) =>
                                update(s.copyWith(conservativeNatPunch: v)),
                          ),
                          const MobileDivider(),
                          _SwitchRow(
                            title: context.l10n.clipboardSync,
                            value: s.sharedClipboardEnabled,
                            onChanged: (v) =>
                                update(s.copyWith(sharedClipboardEnabled: v)),
                          ),
                          ..._clipboardSettings(context, s, update),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

List<Widget> _clipboardSettings(
  BuildContext context,
  OsmiumSettings settings,
  ValueChanged<OsmiumSettings> update,
) {
  if (!settings.sharedClipboardEnabled) return const [];
  final l10n = context.l10n;
  const maximum = 64;
  final range = l10n.clipboardSettingRange(maximum);
  return [
    const MobileDivider(),
    MobileListTile(
      title: l10n.clipboardInlineLimit,
      subtitle: l10n.clipboardInlineLimitDetails,
      trailingText: '${settings.clipboardInlineMb} MiB',
      onTap: () async {
        final result = await showMiuixInputDialog(
          context: context,
          title: l10n.clipboardInlineLimit,
          initialValue: '${settings.clipboardInlineMb}',
          keyboardType: TextInputType.number,
          hintText: range,
          validator: (input) {
            final limit = int.tryParse(input);
            return limit == null || limit < 1 || limit > maximum ? range : null;
          },
        );
        if (context.mounted && result != null) {
          update(settings.copyWith(clipboardInlineMb: int.parse(result)));
        }
      },
    ),
  ];
}

/// Appearance, Language & Performance Overlay Settings sub-page.
class AppearanceSettingsPage extends ConsumerWidget {
  const AppearanceSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(appControllerProvider.select((c) => c.settings));
    final accent = ref.watch(effectiveAccentProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    void update(OsmiumSettings next) {
      OsmiumHaptics.selection();
      ref.read(appControllerProvider).updateSettings(next);
    }

    final osdLabels = [
      context.l10n.off,
      context.l10n.compact,
      context.l10n.standard,
      context.l10n.detailed,
    ];
    final langLabels = [
      context.l10n.languageSystem,
      context.l10n.languageChinese,
      context.l10n.languageEnglish,
    ];
    final themeLabels = [
      context.l10n.languageSystem,
      context.l10n.light,
      context.l10n.dark,
    ];

    return AppBackgroundScaffold(
      backgroundColor: OsmiumColors.pageBg(isDark),
      body: Column(
        children: [
          MobileTopBar(title: context.l10n.appearance),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final hPad = responsiveHorizontalPadding(constraints.maxWidth);
                return ListView(
                  padding: EdgeInsets.fromLTRB(hPad, 14, hPad, bottomPad + 24),
                  children: [
                    MobileCard(
                      child: Column(
                        children: [
                          MobileOptionTile<OsdLevel>(
                            title: context.l10n.performanceOverlay,
                            options: OsdLevel.values,
                            value: s.osdLevel,
                            labelFor: (level) => osdLabels[level.index],
                            onSelected: (level) =>
                                update(s.copyWith(osdLevel: level)),
                          ),
                          const MobileDivider(),
                          _SwitchRow(
                            title: context.l10n.lockOsdPosition,
                            value: s.osdPositionLocked,
                            onChanged: (locked) =>
                                update(s.copyWith(osdPositionLocked: locked)),
                          ),
                          const MobileDivider(),
                          _SwitchRow(
                            title: context.l10n.showNetworkQualityWarnings,
                            value: s.connectionWarnings,
                            onChanged: (value) =>
                                update(s.copyWith(connectionWarnings: value)),
                          ),
                          const MobileDivider(),
                          MobileOptionTile<AppLanguage>(
                            title: context.l10n.settingsLanguage,
                            options: AppLanguage.values,
                            value: s.languagePreference,
                            labelFor: (lang) => langLabels[lang.index],
                            onSelected: (lang) =>
                                update(s.copyWith(languagePreference: lang)),
                          ),
                          const MobileDivider(),
                          MobileOptionTile<ThemePreference>(
                            title: context.l10n.appearance,
                            options: const [
                              ThemePreference.system,
                              ThemePreference.light,
                              ThemePreference.dark,
                            ],
                            value: s.themePreference == ThemePreference.monetSystem
                                ? ThemePreference.system
                                : s.themePreference,
                            labelFor: (theme) => themeLabels[theme.index],
                            onSelected: (theme) =>
                                update(s.copyWith(themePreference: theme)),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    const BackgroundSettingsCard(),
                    const SizedBox(height: 14),
                    ThemeColorCard(
                      selectedArgb: accent,
                      onChanged: (argb) {
                        final current = ref.read(appControllerProvider).settings;
                        final hasCopy = ref.read(appBackgroundProvider).hasCopy;
                        update(
                          current.copyWith(
                            themeColorArgb: argb,
                            useBackgroundAccent: !hasCopy && current.useBackgroundAccent,
                          ),
                        );
                      },
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _PhysicalKeyboardShortcutsTile extends StatefulWidget {
  const _PhysicalKeyboardShortcutsTile({required this.bridge});

  final PlatformBridge bridge;

  @override
  State<_PhysicalKeyboardShortcutsTile> createState() =>
      _PhysicalKeyboardShortcutsTileState();
}

class _PhysicalKeyboardShortcutsTileState
    extends State<_PhysicalKeyboardShortcutsTile> {
  late final AppLifecycleListener _lifecycle;
  bool? _enabled;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_refresh()));
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final enabled = await widget.bridge.isPhysicalKeyboardAccessibilityEnabled();
    if (mounted && _enabled != enabled) setState(() => _enabled = enabled);
  }

  Future<void> _openSettings() async {
    final opened = await widget.bridge
        .openPhysicalKeyboardAccessibilitySettings();
    if (!opened && mounted) {
      showMiuixToast(
        context,
        context.l10n.physicalKeyboardAccessibilityUnavailable,
      );
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return MobileListTile(
      title: l10n.physicalKeyboardShortcuts,
      subtitle: l10n.physicalKeyboardShortcutsHint,
      trailingText: switch (_enabled) {
        true => l10n.physicalKeyboardShortcutsEnabled,
        false => l10n.off2,
        null => null,
      },
      onTap: _openSettings,
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontFamily: OsmiumTheme.fontFamily,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w500,
                    color: OsmiumColors.textPrimary(isDark),
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitle!,
                    style: TextStyle(
                      fontFamily: OsmiumTheme.fontFamily,
                      fontSize: 12.5,
                      height: 1.4,
                      color: OsmiumColors.textSecondary(isDark),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          MobileSwitch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}
