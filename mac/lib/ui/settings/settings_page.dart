import 'dart:async';
import 'dart:io' show Platform;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:macos_glass/macos_glass.dart';
import 'package:osmium_network/crash_reports.dart';
import 'package:macos_ui/macos_ui.dart';
import 'package:osmium_network/cloud_providers.dart';
import 'package:osmium_network/error_reference.dart';
import 'package:osmium_network/terminal_manager.dart';
import 'package:osmium_network/terminal_wire.dart';
import '../../services/session/host_terminals.dart';
import '../session/terminal_labels.dart';

import '../quick_launch/steam_controls.dart';
import '../../core/strings.dart';
import '../theme/osmium_typography.dart';
import '../../core/constants/osmium_constants.dart';
import '../../core/models/account_models.dart';
import '../../core/models/boss_key.dart';
import '../../core/models/device_identity.dart';
import '../../core/models/osmium_settings.dart';
import '../../services/engine/platform_bridge.dart';
import '../../services/network/mac_update_service.dart';
import '../../services/session/host_capture_config.dart';
import '../../services/signaling/signaling_client.dart';
import '../../services/storage/shell_credential_store.dart';
import '../../services/storage/unattended_host_snapshot.dart';
import '../../services/storage/window_background_store.dart';
import '../../state/app_controller.dart';
import '../shell/shell_scope.dart';
import '../files/file_directory_picker.dart';
import '../theme/osmium_mac_theme.dart';
import '../widgets/glass_focus.dart';
import '../widgets/osmium_card.dart';
import '../widgets/osmium_dialogs.dart';
import '../widgets/osmium_page.dart';
import 'mac_permission_help.dart';
import 'error_reference_sheet.dart';

/// Mirrors the Windows SettingsPage: same tabs, section headers, grouped
/// cards and row order. Rows without an icon indent their title to the icon
/// column, like Windows `SettingsRowCard ShowIcon="False"`.
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key, this.initialTab = 0});

  /// Index into the tab strip; 1 is 采集与安全 (ShellDestination.hostSettings).
  final int initialTab;

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  Future<void> _openLocalTerminals(AppController app) async {
    if (app.host.controllerRequest != null) return;
    var next = 0;
    bool local() => mounted && app.host.controllerRequest == null;
    late final TerminalPeer peer;
    final connection = TerminalLink((packet) => peer.receive(packet) == true, () => ++next);
    peer = TerminalPeer(
      app.host.terminals,
      null,
      local,
      (command, id, [data = const []]) async =>
          connection.receive(TerminalWire.packet(command, id, data)) == true,
      () async => local(),
    )..requestAdmin = (_, current) async => current();
    try {
      await openTerminals(context, () => local() ? connection : null, terminalLabels(context), local: true);
    } finally {
      connection.dispose();
      peer.dispose();
    }
  }

  static List<String> get _tabs => [
    appStrings.general,
    appStrings.captureSecurity,
    appStrings.remotePower,
    appStrings.video,
    appStrings.audioInput,
    appStrings.network,
    appStrings.devices,
    appStrings.about,
  ];
  static const _bitrateMinKbps = 1000;
  static String get _captureEditing => appStrings.allowCaptureSettingsDuringSession;
  static String get _hostLockScreenLabel => appStrings.lockScreenAfterAnIncomingStreamEnds;

  late int _tab = widget.initialTab.clamp(0, _tabs.length - 1);
  late final _platform = ref.read(platformBridgeProvider);
  late final _version = _platform.getAppVersion();
  late final _supportsAv1 = ref.read(osmiumEngineProvider).supportsAv1;
  late Future<Map<Object?, Object?>?> _desktopOptions = _platform
      .desktopOptions();
  late Future<Map<Object?, Object?>?> _wakeAddresses = _platform
      .ethernetWakeAddresses();
  late var _hostDisplays = _platform.hostDisplays();
  late var _hostPermissions = _platform.hostPermissionStatus();
  late Future<MacSystemServiceStatus> _systemService = _platform
      .systemServiceStatus();
  final _alias = TextEditingController();
  late final AppLifecycleListener _lifecycle;
  bool _changingDesktopOption = false;
  bool _changingSystemService = false;
  bool _checkingUpdate = false;
  bool _choosingPrivacyWallpaper = false;
  final _deviceActionsInFlight = <String>{};

  /// Slider value while dragging; saved after a short pause.
  int? _bitrateDraft;
  Timer? _bitrateTimer;
  VoidCallback? _pendingBitrateSave;

  @override
  void initState() {
    super.initState();
    _alias.text = ref.read(appControllerProvider).identity.deviceName;
    _lifecycle = AppLifecycleListener(
      onResume: () => setState(() {
        _desktopOptions = _platform.desktopOptions();
        _hostDisplays = _platform.hostDisplays();
        _hostPermissions = _platform.hostPermissionStatus();
        _systemService = _platform.systemServiceStatus();
      }),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _bitrateTimer?.cancel();
    _pendingBitrateSave?.call();
    _alias.dispose();
    super.dispose();
  }

  Future<void> _setDesktopOption(bool enabled, {required bool login}) async {
    if (_changingDesktopOption) return;
    setState(() => _changingDesktopOption = true);
    final ok = login
        ? await _platform.setLaunchAtLogin(enabled)
        : await _platform.setMenuBarEnabled(enabled);
    if (!mounted) return;
    setState(() {
      _changingDesktopOption = false;
      _desktopOptions = _platform.desktopOptions();
    });
    if (!ok) OsmiumToast.show(context, appStrings.couldNotChangeThisMacosSetting);
  }

  Future<void> _installSystemService(AppController app) async {
    if (_changingSystemService || app.host.streaming) return;
    setState(() => _changingSystemService = true);
    final res = await app.installSystemService();
    if (!mounted) return;
    setState(() {
      _changingSystemService = false;
      _systemService = res.status != null
          ? Future.value(res.status!)
          : _platform.systemServiceStatus();
    });
    if (res.ok) {
      OsmiumToast.show(context, context.l10n.systemServiceInstalledToast);
    } else if (res.notInApplications) {
      OsmiumToast.show(context, context.l10n.systemServiceMoveToApplications);
    } else if (!res.cancelled) {
      OsmiumToast.show(context, context.l10n.systemServiceActionFailed);
    }
  }

  Future<void> _uninstallSystemService(AppController app) async {
    if (_changingSystemService || app.host.streaming) return;
    final confirmed = await showOsmiumConfirm(
      context,
      title: context.l10n.systemServiceUninstallTitle,
      message: context.l10n.systemServiceUninstallMessage,
      confirmLabel: context.l10n.systemServiceUninstall,
      destructive: true,
    );
    if (!confirmed || !mounted || app.host.streaming) return;
    setState(() => _changingSystemService = true);
    final res = await app.uninstallSystemService();
    if (!mounted) return;
    setState(() {
      _changingSystemService = false;
      _systemService = res.status != null
          ? Future.value(res.status!)
          : _platform.systemServiceStatus();
    });
    if (res.ok) {
      OsmiumToast.show(context, context.l10n.systemServiceUninstalledToast);
    } else if (!res.cancelled) {
      OsmiumToast.show(context, context.l10n.systemServiceActionFailed);
    }
  }

  Future<void> _editBossKey(AppController app) async {
    await showMacosSheet<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => _BossKeyRecorderSheet(
        initial: app.settings.bossKey,
        onApply: app.setBossKey,
      ),
    );
  }

  Future<void> _chooseBackgroundFile(AppController app) async {
    if (app.importingWindowBackground) return;
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['jpg', 'jpeg', 'png', 'bmp', 'webp', 'gif'],
    );
    final path = picked?.files.single.path;
    if (path == null || path.isEmpty) return;
    try {
      await app.importWindowBackgroundFromFile(path);
    } catch (_) {
      if (mounted) OsmiumToast.show(context, context.l10n.backgroundError);
    }
  }

  Future<void> _chooseBackgroundUrl(AppController app) async {
    if (app.importingWindowBackground) return;
    final url = await showOsmiumTextInput(
      context,
      title: context.l10n.backgroundUrl,
      placeholder: context.l10n.backgroundUrlHint,
      maxLength: 4096,
      validate: (text) => WindowBackgroundStore.isImageAddress(text)
          ? null
          : context.l10n.backgroundUrlHint,
    );
    if (url == null || url.isEmpty) return;
    try {
      await app.importWindowBackgroundFromUrl(url);
    } catch (_) {
      if (mounted) OsmiumToast.show(context, context.l10n.backgroundError);
    }
  }

  Future<void> _removeBackground(AppController app) async {
    if (app.importingWindowBackground) return;
    try {
      await app.removeWindowBackground();
    } catch (_) {
      if (mounted) {
        OsmiumToast.show(context, context.l10n.backgroundDeleteError);
      }
    }
  }

  Future<void> _pickAccentColor(AppController app, Color current) async {
    final picked = await showMacosSheet<Color>(
      context: context,
      barrierDismissible: true,
      builder: (_) => _AccentColorSheet(initial: current),
    );
    if (picked == null) return;
    await app.setManualAccent(OsmiumMacTheme.colorToArgb(picked));
  }

  Future<void> _openShellCredentialsSheet(AppController app) async {
    await showMacosSheet<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => _ShellCredentialsSheet(app: app),
    );
  }

  Future<void> _choosePrivacyWallpaper(AppController app) async {
    if (_choosingPrivacyWallpaper || app.host.controllerName != null) return;
    setState(() => _choosingPrivacyWallpaper = true);
    try {
      final result = await _platform.choosePrivacyWallpaper();
      if (result == true) {
        await app.updateSettings(
          app.settings.copyWith(hostUsePrivacyWallpaper: true),
        );
      } else if (result == false && mounted) {
        OsmiumToast.show(context, appStrings.chooseAJpgPngOrBmpImageUp);
      }
    } finally {
      if (mounted) setState(() => _choosingPrivacyWallpaper = false);
    }
  }

  /// Returns true when a valid code was saved.
  Future<bool> _editFixedCode(AppController app) async {
    final code = await showOsmiumTextInput(
      context,
      title: appStrings.fixedSecurityCodeLabel,
      placeholder: appStrings.min4Characters,
      maxLength: 32,
      obscure: true,
    );
    if (code == null) return false;
    if (code.length < 4) {
      if (mounted) OsmiumToast.show(context, appStrings.fixedCodeLengthHint);
      return false;
    }
    await app.setFixedAccessCode(code);
    return true;
  }

  void _saveAlias(AppController app) {
    final next = _alias.text.trim();
    if (next.isEmpty) {
      _alias.text = app.identity.deviceName;
    } else if (next != app.identity.deviceName) {
      app.renameSelf(next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appControllerProvider);
    return OsmiumPage(
      title: context.l10n.settings,
      spacing: 14,
      tabs: OsmiumTabs(
        labels: _tabs,
        selected: _tab,
        onChanged: (i) => setState(() => _tab = i),
      ),
      children: [
        if (_tab == 0 || _tab == 1)
          ListenableBuilder(
            listenable: app.host,
            builder: (_, _) => _Panel(
              children: _tab == 0 ? _general(app) : _captureSecurity(app),
            ),
          )
        else
          _Panel(
            children: switch (_tab) {
              2 => _remotePower(app),
              3 => _video(app),
              4 => _audioInput(app),
              5 => _network(app),
              6 => _devices(app),
              _ => _about(),
            },
          ),
      ],
    );
  }

  // 常规

  List<Widget> _general(AppController app) {
    final s = app.settings;
    final save = app.updateSettings;
    final roots = app.accessibleStandaloneFileRoots;
    final clipboardLocked = app.host.controllerRequest != null;
    final canToggleClipboard = !clipboardLocked || s.allowSessionClipboard;
    return [
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.globe,
            title: context.l10n.interfaceLanguage,
            trailing: _Popup(
              value: s.languagePreference,
              options: {
                AppLanguage.system: context.l10n.languageSystem,
                for (final entry in AppLanguage.choices.entries)
                  entry.key: languageName(entry.value),
              },
              onChanged: (value) => save(s.copyWith(languagePreference: value)),
            ),
          ),
          _Row(
            icon: CupertinoIcons.circle_lefthalf_fill,
            title: context.l10n.appearance,
            trailing: _Popup(
              value: s.themePreference,
              options: {
                ThemePreference.system: context.l10n.languageSystem,
                ThemePreference.light: context.l10n.light,
                ThemePreference.dark: context.l10n.dark,
              },
              onChanged: (v) => save(s.copyWith(themePreference: v)),
            ),
          ),
          _Row(
            icon: CupertinoIcons.photo,
            title: context.l10n.mainBackground,
            caption: app.windowBackgroundUnreadable
                ? context.l10n.backgroundError
                : null,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                if (app.importingWindowBackground)
                  const ProgressCircle(radius: 8),
                OsmiumButton(
                  secondary: true,
                  onPressed: app.importingWindowBackground
                      ? null
                      : () => _chooseBackgroundFile(app),
                  child: OsmiumText(
                    app.hasWindowBackgroundCopy
                        ? context.l10n.changeBackground
                        : context.l10n.chooseBackground,
                  ),
                ),
                OsmiumButton(
                  secondary: true,
                  onPressed: app.importingWindowBackground
                      ? null
                      : () => _chooseBackgroundUrl(app),
                  child: OsmiumText(context.l10n.backgroundUrl),
                ),
                if (app.hasWindowBackgroundCopy)
                  OsmiumButton(
                    secondary: true,
                    onPressed: app.importingWindowBackground
                        ? null
                        : () => _removeBackground(app),
                    child: OsmiumText(context.l10n.backgroundRemove),
                  ),
              ],
            ),
          ),
          if (app.hasWindowBackgroundCopy && !app.windowBackgroundUnreadable)
            _Row(
              title: context.l10n.backgroundAccent,
              caption: s.useBackgroundAccent && app.backgroundAccent == null
                  ? context.l10n.backgroundAccentNeutral
                  : null,
              trailing: _Switch(
                label: context.l10n.backgroundAccent,
                value: s.useBackgroundAccent,
                onChanged: app.setUseBackgroundAccent,
              ),
            ),
          Builder(
            builder: (context) {
              final dark = OsmiumMacTheme.isDark(context);
              final manual =
                  OsmiumMacTheme.colorFromArgb(s.themeAccentArgb) ??
                  (dark
                      ? OsmiumMacTheme.brandDark
                      : OsmiumMacTheme.brandLight);
              final automatic =
                  app.hasWindowBackgroundCopy && s.useBackgroundAccent;
              final displayed = automatic
                  ? (app.backgroundAccent ?? manual)
                  : manual;
              final canReset = automatic || s.themeAccentArgb != null;
              return _Row(
                icon: CupertinoIcons.paintbrush,
                title: context.l10n.accentColor,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: [
                    OsmiumButton(
                      secondary: true,
                      onPressed: () => _pickAccentColor(app, displayed),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 8,
                        children: [
                          Container(
                            width: 14,
                            height: 14,
                            decoration: BoxDecoration(
                              color: displayed,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: OsmiumMacTheme.cardStroke(context),
                              ),
                            ),
                          ),
                          OsmiumText(
                            OsmiumMacTheme.toHex(displayed),
                            style: const TextStyle(
                              fontFeatures: OsmiumMacTheme.tabular,
                            ),
                          ),
                        ],
                      ),
                    ),
                    OsmiumButton(
                      secondary: true,
                      onPressed: canReset
                          ? () => app.setManualAccent(null)
                          : null,
                      child: OsmiumText(context.l10n.accentReset),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
      FutureBuilder(
        future: _desktopOptions,
        builder: (context, snapshot) {
          final busy = _changingDesktopOption;
          return _Group(
            children: [
              if (app.isLoggedIn)
                _Row(
                  icon: CupertinoIcons.game_controller,
                  title: context.l10n.steamSettings,
                  caption: context.l10n.steamPolicyHint,
                  captionMaxLines: null,
                  trailing: OsmiumButton(
                    secondary: true,
                    onPressed: () => openSteamModes(context, steamControls(context, app)),
                    child: OsmiumText(context.l10n.steamManage),
                  ),
                ),
              _Row(
                icon: CupertinoIcons.exclamationmark_triangle,
                title: context.l10n.crashReporting,
                caption: context.l10n.crashReportingHint,
                captionMaxLines: null,
                trailing: _Switch(
                  label: context.l10n.crashReporting,
                  value: CrashReports.enabled,
                  onChanged: (value) {
                    if (!CrashReports.setEnabled(value)) {
                      OsmiumToast.show(context, context.l10n.crashReportingFailed);
                    }
                    setState(() {});
                  },
                ),
              ),
              _Row(
                icon: CupertinoIcons.moon_zzz,
                title: context.l10n.preventSleepWhileStreaming,
                trailing: _Switch(
                  label: context.l10n.preventSleepWhileStreaming,
                  value: s.keepAwake,
                  onChanged: (v) => save(s.copyWith(keepAwake: v)),
                ),
              ),
              if (!Platform.isLinux)
                _Row(
                  icon: CupertinoIcons.eye_slash,
                  title: context.l10n.bossKey,
                  trailing: OsmiumButton(
                    secondary: true,
                    onPressed: () => _editBossKey(app),
                    child: OsmiumText(s.bossKey.format()),
                  ),
                ),
              if (snapshot.data?['menuBar'] case final bool enabled)
                _Row(
                  title: context.l10n.showMenuBarIcon,
                  trailing: _Switch(
                    label: context.l10n.showMenuBarIcon,
                    value: enabled,
                    onChanged: busy
                        ? null
                        : (v) => _setDesktopOption(v, login: false),
                  ),
                ),
              if (snapshot.data?['login'] case final bool enabled)
                _Row(
                  title: context.l10n.launchAtStartup,
                  caption: context.l10n.launchAtStartupDescription,
                  trailing: _Switch(
                    label: context.l10n.launchAtStartup,
                    value: enabled,
                    onChanged: busy
                        ? null
                        : (v) => _setDesktopOption(v, login: true),
                  ),
                ),
              if (snapshot.data?['loginRequiresApproval'] == true)
                _Row(
                  title: context.l10n.allowOpenAtLoginInSystemSettings,
                  trailing: OsmiumButton(
                    secondary: true,
                    onPressed: _platform.openLoginItemsSettings,
                    child: OsmiumText(context.l10n.openSystemSettings),
                  ),
                ),
            ],
          );
        },
      ),
      _Header(context.l10n.clipboard),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.doc_on_clipboard,
            title: context.l10n.allowSessionClipboard,
            caption: clipboardLocked ? context.l10n.sessionClipboardLocked : context.l10n.sessionClipboardScope,
            captionMaxLines: 5,
            enabled: canToggleClipboard,
            trailing: _Switch(
              label: context.l10n.allowSessionClipboard,
              value: s.allowSessionClipboard,
              onChanged: canToggleClipboard ? app.setSessionClipboardAllowed : null,
            ),
          ),
          _Row(
            title: context.l10n.enableSharedClipboardByDefault,
            enabled: s.allowSessionClipboard,
            trailing: _Switch(
              label: context.l10n.enableSharedClipboardByDefault,
              value: s.sharedClipboardEnabled,
              onChanged: s.allowSessionClipboard
                  ? (v) => save(s.copyWith(sharedClipboardEnabled: v))
                  : null,
            ),
          ),
          if (Platform.isMacOS)
            _Row(
              title: context.l10n.pasteFilesInFinder,
              caption: context.l10n.fileProviderSettingsHint,
              trailing: OsmiumButton(
                secondary: true,
                onPressed: PlatformBridge().openClipboardFileProviderSettings,
                child: Text(context.l10n.openSystemSettings),
              ),
            ),
          _Row(
            title: context.l10n.clipboardSizeLimit,
            caption: context.l10n.clipboardSyncHint,
            trailing: OsmiumButton(
              secondary: true,
              onPressed: () async {
                const maximum = OsmiumSettings.maxClipboardInlineLimitMiB;
                final text = await showOsmiumTextInput(
                  context,
                  title: appStrings.clipboardLimitMib,
                  initial: '${app.settings.clipboardInlineLimitMiB}',
                  maxLength: 2,
                  validate: (text) {
                    final value = int.tryParse(text);
                    return value != null && value >= 1 && value <= maximum
                        ? null
                        : context.l10n.enterRangeFromOne(maximum);
                  },
                );
                if (mounted && text != null) {
                  await save(
                    app.settings.copyWith(
                      clipboardInlineLimitMiB: int.parse(text),
                    ),
                  );
                }
              },
              child: Text('${s.clipboardInlineLimitMiB} MiB'),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.doc_on_doc,
            title: context.l10n.enableClipboardFilePastingByDefault,
            enabled: s.allowSessionClipboard,
            trailing: _Switch(
              label: context.l10n.enableClipboardFilePastingByDefault,
              value: s.fileTransferEnabled,
              onChanged: s.allowSessionClipboard
                  ? (v) => save(s.copyWith(fileTransferEnabled: v))
                  : null,
            ),
          ),
          _Row(
            title: context.l10n.clipboardFileDirection,
            enabled: s.shareClipboardFiles,
            trailing: _Popup<FileTransferDirection>(
              value: s.fileTransferDirection,
              options: {
                FileTransferDirection.bidirectional: context.l10n.copyAndPasteBothWays,
                FileTransferDirection.controllerToHost: context.l10n.controllerHostOnly,
                FileTransferDirection.hostToController: context.l10n.hostControllerOnly,
              },
              onChanged: s.shareClipboardFiles
                  ? (v) => save(s.copyWith(fileTransferDirection: v))
                  : null,
            ),
          ),
        ],
      ),
      if (app.supportsStandaloneFileHost) ...[
        _Header(context.l10n.standaloneFileTransfer),
        _Group(
          children: [
            _Row(
              icon: CupertinoIcons.folder,
              title: context.l10n.allowFileTransfersBetweenMyDevices,
              footer: OsmiumText(
                [
                  context.l10n.sharedFoldersHint,
                  if (roots.isEmpty)
                    context.l10n.noFoldersAvailable
                  else ...[
                    context.l10n.startFolder(roots.first),
                    context.l10n.accessibleFoldersHint(
                      roots.join(context.l10n.listSeparator),
                    ),
                    if (Platform.isLinux && roots.contains('/'))
                      context.l10n.accessibleRootHint,
                  ],
                ].join('\n'),
                style: MacosTheme.of(context).typography.footnote
                    .copyWith(color: OsmiumMacTheme.secondaryText(context)),
              ),
              trailing: _Switch(
                label: context.l10n.allowFileTransfersBetweenMyDevices,
                value: app.host.standaloneFileTransferAvailable,
                onChanged: app.choosingStandaloneFileDirectory
                    ? null
                    : (enabled) async {
                        if (enabled &&
                            !app.standaloneFileDirectoryAvailable &&
                            !await showFileDirectoryPicker(context, app)) {
                          return;
                        }
                        await save(
                          app.settings.copyWith(
                            standaloneFileTransferEnabled: enabled,
                            standaloneFileTransferExplicit: enabled,
                          ),
                        );
                      },
              ),
            ),
            if (Platform.isMacOS)
              for (final root in s.standaloneFileTransferRoots)
                _Row(
                  title: root,
                  caption: app.isStandaloneFileDirectoryAvailable(root)
                      ? null
                      : context.l10n.folderUnavailable,
                  trailing: OsmiumButton(
                    secondary: true,
                    onPressed: () => app.removeStandaloneFileDirectory(root),
                    child: Text(context.l10n.actionRemove),
                  ),
                ),
          ],
        ),
      ],
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.chevron_left_slash_chevron_right,
            title: context.l10n.shellCredentials,
            trailing: OsmiumButton(
              secondary: true,
              onPressed: () => _openShellCredentialsSheet(app),
              child: OsmiumText(context.l10n.shellManageCredentials),
            ),
          ),
        ],
      ),
    ];
  }

  Widget _fileDirectoryPermission(AppController app) => _Row(
    icon: CupertinoIcons.folder,
    title: context.l10n.fileAccess,
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        _Pill(app.standaloneFileDirectoryAvailable ? context.l10n.granted : context.l10n.notGranted),
        OsmiumButton(
          secondary: true,
          onPressed: app.choosingStandaloneFileDirectory
              ? null
              : () => showFileDirectoryPicker(context, app),
          child: Text(
            app.standaloneFileDirectoryAvailable ? context.l10n.addFolder : context.l10n.chooseFolder,
          ),
        ),
      ],
    ),
  );

  // 采集与安全

  List<Widget> _captureSecurity(AppController app) {
    final s = app.settings;
    final save = app.updateSettings;
    final locked = app.host.streaming;
    final captureLocked =
        locked &&
        (!s.allowCaptureSettingsWhileControlled ||
            s.hostLockWindowDuringRemote);
    // Recheck when a popup opened before the session returns its selection.
    void saveCapture(OsmiumSettings next) {
      if (app.host.streaming &&
          (!app.settings.allowCaptureSettingsWhileControlled ||
              app.settings.hostLockWindowDuringRemote)) {
        return;
      }
      unawaited(save(next));
    }

    final privacyLocked = app.host.controllerName != null;
    final clipboardEditable = s.allowSessionClipboard && app.host.controllerRequest == null;
    final hasFixed = app.fixedAccessCode.isNotEmpty;
    return [
      _Header(context.l10n.captureEncoding, first: true),
      _Group(
        children: [
          FutureBuilder(
            future: _hostDisplays,
            builder: (_, snapshot) {
              final displays = snapshot.data ?? const <HostDisplayOption>[];
              final key = Platform.isMacOS
                  ? s.hostMacDisplayUuid
                  : s.hostX11Monitor;
              final options = <Object, String>{0: context.l10n.primaryDisplay};
              final legacy = key.isEmpty
                  ? null
                  : displays.where((d) => d.legacyUuid == key).singleOrNull;
              Object selected = 0;
              for (final (i, display) in displays.indexed) {
                final id = display.key;
                // A duplicated ID can't identify one panel. Keep both selectable by index.
                final value =
                    id != null &&
                        id.isNotEmpty &&
                        displays.where((d) => d.key == id).length == 1
                    ? id
                    : i;
                final matches = key.isEmpty
                    ? i == s.hostDisplayIndex
                    : value == key || display == legacy;
                // A preferred display can become primary after another is unplugged.
                if (i == 0 && (key.isEmpty || !matches)) continue;
                options[value] = '${i + 1}. ${display.label}';
                if (matches) selected = value;
              }
              return _Row(
                icon: CupertinoIcons.desktopcomputer,
                title: context.l10n.preferredDisplay,
                trailing: _Popup<Object>(
                  value: selected,
                  options: options,
                  onChanged: locked || displays.isEmpty
                      ? null
                      : (v) => save(
                          app.settings.copyWith(
                            hostDisplayIndex: v is int
                                ? v
                                : displays.indexWhere((d) => d.key == v),
                            hostX11Monitor: Platform.isLinux && v is String
                                ? v
                                : '',
                            hostMacDisplayUuid: Platform.isMacOS && v is String
                                ? v
                                : '',
                          ),
                        ),
                ),
              );
            },
          ),
          _Row(
            title: context.l10n.maximumCaptureResolution,
            caption: context.l10n.encodingScaleHint,
            trailing: _Popup<(int, int)>(
              value: (s.hostMaxWidth, s.hostMaxHeight),
              options: {
                (0, 0): context.l10n.auto,
                for (final (w, h, label) in HostCaptureConfig.resolutionOptions)
                  (w, h): '$label · $w×$h',
              },
              onChanged: captureLocked
                  ? null
                  : (v) => saveCapture(
                      app.settings.copyWith(
                        hostMaxWidth: v.$1,
                        hostMaxHeight: v.$2,
                      ),
                    ),
            ),
          ),
          _Row(
            title: context.l10n.limitFrameRateAndBitrate,
            trailing: _Switch(
              label: context.l10n.limitFrameRateAndBitrate,
              value: s.hostLimitVideoRates,
              onChanged: captureLocked
                  ? null
                  : (v) => saveCapture(
                      app.settings.copyWith(hostLimitVideoRates: v),
                    ),
            ),
          ),
          _Row(
            title: context.l10n.maximumCaptureFrameRate,
            trailing: _Popup<int>(
              value: s.hostMaxFps,
              options: {
                for (final fps in HostCaptureConfig.fpsOptions) fps: '$fps FPS',
              },
              onChanged: captureLocked || !s.hostLimitVideoRates
                  ? null
                  : (v) => saveCapture(app.settings.copyWith(hostMaxFps: v)),
            ),
          ),
          _Row(
            title: context.l10n.maximumVideoBitrate,
            trailing: _Popup<int>(
              value: s.hostMaxBitrateKbps,
              options: {
                for (final m in {
                  ...[2, 4, 8, 12, 20, 30, 45, 60],
                  s.hostMaxBitrateKbps ~/ 1000,
                }.toList()..sort())
                  m * 1000: '$m Mbps',
              },
              onChanged: captureLocked || !s.hostLimitVideoRates
                  ? null
                  : (v) => saveCapture(
                      app.settings.copyWith(hostMaxBitrateKbps: v),
                    ),
            ),
          ),
          if (Platform.isMacOS)
            _Row(
              title: context.l10n.fixedFrameRate,
              caption: context.l10n.constantFrameRateHint,
              trailing: _Switch(
                label: context.l10n.fixedFrameRate,
                value: s.hostFixedFrameRate,
                onChanged: captureLocked
                    ? null
                    : (v) => saveCapture(
                        app.settings.copyWith(hostFixedFrameRate: v),
                      ),
              ),
            ),
          _Row(
            title: context.l10n.videoCodec,
            trailing: _Popup<VideoCodecPref>(
              value: s.hostCodec,
              options: {
                VideoCodecPref.auto: context.l10n.auto,
                VideoCodecPref.h264: 'H.264',
                VideoCodecPref.hevc: 'HEVC',
              },
              onChanged: captureLocked
                  ? null
                  : (v) => saveCapture(app.settings.copyWith(hostCodec: v)),
            ),
          ),
          if (Platform.isLinux)
            _Row(title: context.l10n.encoderMode, trailing: _Pill(context.l10n.softwareEncoding))
          else
            _Row(
              title: context.l10n.encoderMode,
              trailing: _Popup<HostEncoderMode>(
                value: s.hostEncoderMode,
                options: {
                  HostEncoderMode.auto: context.l10n.auto,
                  HostEncoderMode.hardware: context.l10n.hardwareEncoding,
                  HostEncoderMode.software: context.l10n.softwareEncoding,
                },
                onChanged: captureLocked
                    ? null
                    : (v) => saveCapture(
                        app.settings.copyWith(hostEncoderMode: v),
                      ),
              ),
            ),
        ],
      ),
      _Header(context.l10n.accessSecurity),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.tag,
            title: context.l10n.deviceDisplayName,
            enabled: !locked,
            trailing: SizedBox(
              width: _kTrailingWidth,
              height: 28,
              child: Focus(
                skipTraversal: true,
                onFocusChange: (focused) {
                  if (!focused) _saveAlias(app);
                },
                child: OsmiumField(
                  controller: _alias,
                  enabled: !locked,
                  inputFormatters: [LengthLimitingTextInputFormatter(32)],
                  onSubmitted: (_) => _saveAlias(app),
                ),
              ),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.lock_shield,
            title: context.l10n.enableFixedSecurityCode,
            enabled: !locked,
            trailing: _Switch(
              label: context.l10n.enableFixedSecurityCode,
              value: s.useFixedAccessCode && hasFixed,
              onChanged: locked
                  ? null
                  : (v) async {
                      if (v && app.fixedAccessCode.isEmpty) {
                        if (!await _editFixedCode(app)) return;
                      }
                      await save(app.settings.copyWith(useFixedAccessCode: v));
                    },
            ),
          ),
          _Row(
            title: context.l10n.temporaryCodeRefreshPolicy,
            trailing: _Popup<AccessCodeRefreshPolicy>(
              value: s.accessCodeRefreshPolicy,
              options: {
                AccessCodeRefreshPolicy.manualOnly: context.l10n.manualOnly,
                AccessCodeRefreshPolicy.afterEachSession: context.l10n.afterEachSession,
                AccessCodeRefreshPolicy.onAppStartup: context.l10n.onStartupAndAfterSessions,
              },
              onChanged: locked
                  ? null
                  : (v) =>
                        save(app.settings.copyWith(accessCodeRefreshPolicy: v)),
            ),
          ),
          _Row(
            title: context.l10n.fixedSecurityCodeLabel,
            enabled: !locked,
            trailing: OsmiumButton(
              secondary: true,
              onPressed: locked ? null : () => _editFixedCode(app),
              child: OsmiumText(hasFixed ? context.l10n.change : context.l10n.settings),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.eye_slash,
            title: context.l10n.allowPrivacyScreen,
            caption: s.hostAllowPrivacyScreen
                ? context.l10n.exitPrivacyModeShortcut
                : null,
            trailing: _Switch(
              label: context.l10n.allowPrivacyScreen,
              value: s.hostAllowInputControl && s.hostAllowPrivacyScreen,
              onChanged: privacyLocked || !s.hostAllowInputControl
                  ? null
                  : (v) =>
                        save(app.settings.copyWith(hostAllowPrivacyScreen: v)),
            ),
          ),
          _Row(
            title: context.l10n.privacyScreenWallpaper,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                if (s.hostUsePrivacyWallpaper)
                  OsmiumButton(
                    secondary: true,
                    onPressed: privacyLocked || _choosingPrivacyWallpaper
                        ? null
                        : () => save(
                            app.settings.copyWith(
                              hostUsePrivacyWallpaper: false,
                            ),
                          ),
                    child: OsmiumText(context.l10n.resetToBlack),
                  ),
                OsmiumButton(
                  secondary: true,
                  onPressed: privacyLocked || _choosingPrivacyWallpaper
                      ? null
                      : () => _choosePrivacyWallpaper(app),
                  child: OsmiumText(
                    s.hostUsePrivacyWallpaper ? context.l10n.changeImage : context.l10n.chooseImage,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      if (Platform.isMacOS)
        FutureBuilder<MacSystemServiceStatus>(
          future: _systemService,
          builder: (_, snapshot) {
            final status = snapshot.data;
            final ready = status != null && status.installed && !status.needsRepair;
            final needsRepair = status?.needsRepair == true;
            final missingCredential =
                ready && !app.buildUnattendedSnapshot().hasUnattendedCredential;
            final hint = switch (status) {
              null => null,
              _ when !status.bundleInApplications =>
                context.l10n.systemServiceMoveToApplications,
              _ when needsRepair => context.l10n.systemServiceNeedsRepairHint,
              _ when missingCredential => context.l10n.systemServiceCredentialHint,
              _ => null,
            };
            final pillLabel = switch (status) {
              null => '—',
              _ when ready => context.l10n.systemServiceActive,
              _ when needsRepair => context.l10n.systemServiceNeedsRepair,
              _ => context.l10n.systemServiceInactive,
            };
            final installLabel = needsRepair
                ? context.l10n.systemServiceRepair
                : (ready
                    ? context.l10n.systemServiceReinstall
                    : context.l10n.systemServiceInstall);
            final canInstall =
                !locked &&
                !_changingSystemService &&
                status != null &&
                status.supported &&
                status.bundleInApplications;
            final canUninstall =
                !locked &&
                !_changingSystemService &&
                status != null &&
                status.anyPlistInstalled;
            return _Group(
              children: [
                _Row(
                  icon: CupertinoIcons.shield_lefthalf_fill,
                  title: context.l10n.systemService,
                  caption: [
                    context.l10n.systemServiceDescription,
                    ?hint,
                  ].join('\n'),
                  captionMaxLines: null,
                  enabled: !locked,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: [
                      _Pill(pillLabel),
                      OsmiumButton(
                        secondary: true,
                        onPressed: canInstall
                            ? () => _installSystemService(app)
                            : null,
                        child: OsmiumText(installLabel),
                      ),
                      if (status?.anyPlistInstalled == true)
                        OsmiumButton(
                          secondary: true,
                          onPressed: canUninstall
                              ? () => _uninstallSystemService(app)
                              : null,
                          child: OsmiumText(context.l10n.systemServiceUninstall),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      _Header(context.l10n.incomingConnectionAlerts),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.bell,
            title: context.l10n.showNotificationOnConnection,
            trailing: _Switch(
              label: context.l10n.showNotificationOnConnection,
              value: s.hostNotifyOnConnect,
              onChanged: locked
                  ? null
                  : (v) => save(app.settings.copyWith(hostNotifyOnConnect: v)),
            ),
          ),
          _Row(
            title: context.l10n.bounceDockIconOnConnection,
            trailing: _Switch(
              label: context.l10n.bounceDockIconOnConnection,
              value: s.hostFlashDockOnConnect,
              onChanged: locked
                  ? null
                  : (v) =>
                        save(app.settings.copyWith(hostFlashDockOnConnect: v)),
            ),
          ),
          _Row(
            title: context.l10n.lockAppWindowWhileControlled,
            trailing: _Switch(
              label: context.l10n.lockAppWindowWhileControlled,
              value: s.hostLockWindowDuringRemote,
              onChanged: locked
                  ? null
                  : (v) => save(
                      app.settings.copyWith(hostLockWindowDuringRemote: v),
                    ),
            ),
          ),
          if (Platform.isMacOS)
            FutureBuilder(
              future: _hostPermissions,
              builder: (_, snapshot) => _Row(
                title: _hostLockScreenLabel,
                caption:
                    s.hostLockScreenAfterSession &&
                        snapshot.data?['input'] == false
                    ? context.l10n.restoreAccessibilityHint
                    : context.l10n.lockOnDisconnectHint,
                trailing: _Switch(
                  label: _hostLockScreenLabel,
                  value: s.hostLockScreenAfterSession,
                  onChanged: locked
                      ? null
                      : (v) async {
                          if (v &&
                              (await _platform
                                      .hostPermissionStatus())['input'] !=
                                  true) {
                            if (mounted) {
                              await _platform.openHostPermissionSettings(
                                'input',
                              );
                            }
                            return;
                          }
                          if (mounted && !app.host.streaming) {
                            await save(
                              app.settings.copyWith(
                                hostLockScreenAfterSession: v,
                              ),
                            );
                          }
                        },
                ),
              ),
            ),
        ],
      ),
      _Header(context.l10n.audioPermissions),
      FutureBuilder(
        future: _hostPermissions,
        builder: (_, snapshot) => _Group(
          children: [
            for (final (permission, label, icon) in [
              ('screen', context.l10n.screenRecording, CupertinoIcons.desktopcomputer),
              ('input', context.l10n.accessibility, CupertinoIcons.keyboard),
              ('microphone', context.l10n.microphone, CupertinoIcons.mic),
            ])
              _Row(
                icon: icon,
                title: label,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: [
                    _Pill(switch (snapshot.data?[permission]) {
                      true => context.l10n.granted,
                      false => context.l10n.notGranted,
                      _ => '—',
                    }),
                    OsmiumButton(
                      secondary: true,
                      onPressed: snapshot.data?.containsKey(permission) == true
                          ? () async {
                              final ok = await _platform
                                  .openHostPermissionSettings(permission);
                              if (Platform.isMacOS &&
                                  permission != 'microphone') {
                                unawaited(app.host.refreshAuthorization());
                              }
                              if (!mounted) return;
                              setState(() {
                                _hostPermissions = _platform
                                    .hostPermissionStatus();
                              });
                              if (!ok) {
                                OsmiumToast.show(context, appStrings.couldNotOpenSystemSettings);
                              }
                            }
                          : null,
                      child: Text(
                        snapshot.data?[permission] == true
                            ? context.l10n.systemSettings
                            : context.l10n.grantAccess,
                      ),
                    ),
                  ],
                ),
              ),
            if (Platform.isMacOS && app.supportsStandaloneFileHost)
              _fileDirectoryPermission(app),
            _Row(
              title: context.l10n.canTFindOsmiumInTheList,
              caption: context.l10n.addPermissionHint,
              captionMaxLines: null,
              trailing: Platform.isMacOS &&
                      (snapshot.data?['screen'] == false ||
                          snapshot.data?['input'] == false)
                  ? OsmiumButton(
                      secondary: true,
                      onPressed: () => showMacPermissionHelp(context, _platform),
                      child: Text(context.l10n.macPermissionHelp),
                    )
                  : null,
            ),
          ],
        ),
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.speaker_2,
            title: context.l10n.streamSystemAudio,
            trailing: _Switch(
              label: context.l10n.streamSystemAudio,
              value: s.hostCaptureAudio,
              onChanged: (v) => save(s.copyWith(hostCaptureAudio: v)),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.keyboard,
            title: context.l10n.allowRemoteInputControl,
            trailing: _Switch(
              label: context.l10n.allowRemoteInputControl,
              value: s.hostAllowInputControl,
              onChanged: (v) => save(s.copyWith(hostAllowInputControl: v)),
            ),
          ),
          _Row(
            title: context.l10n.captureLocalCursor,
            trailing: _Switch(
              label: context.l10n.captureLocalCursor,
              value: s.hostCaptureCursor,
              onChanged: (v) => save(s.copyWith(hostCaptureCursor: v)),
            ),
          ),
          _Row(
            icon: CupertinoIcons.doc_on_clipboard,
            title: context.l10n.syncThisClipboard,
            enabled: clipboardEditable,
            trailing: _Switch(
              label: context.l10n.syncThisClipboard,
              value: s.hostAllowClipboard,
              onChanged: clipboardEditable
                  ? (v) => save(s.copyWith(hostAllowClipboard: v))
                  : null,
            ),
          ),
          _Row(
            icon: CupertinoIcons.doc_on_doc,
            title: context.l10n.allowControllerFileTransfers,
            enabled: clipboardEditable,
            trailing: _Switch(
              label: context.l10n.allowControllerFileTransfers,
              value: s.hostAllowFileTransfer,
              onChanged: clipboardEditable
                  ? (v) => save(s.copyWith(hostAllowFileTransfer: v))
                  : null,
            ),
          ),
          _Row(
            icon: CupertinoIcons.timer,
            title: context.l10n.termIdleTime,
            caption: context.l10n.termIdleInfo,
            captionMaxLines: null,
            trailing: OsmiumButton(
              secondary: true,
              onPressed: app.host.controllerRequest != null ? null : () async {
                final text = await showOsmiumTextInput(
                  context,
                  title: context.l10n.termIdleTime,
                  initial: s.terminalIdleMinutes.toString(),
                  maxLength: 5,
                  validate: (text) {
                    final value = int.tryParse(text);
                    return value != null && value >= 1 && value <= 10080
                        ? null : context.l10n.enterRangeFromOne(10080);
                  },
                );
                if (mounted && text != null && app.host.controllerRequest == null) {
                  await save(app.settings.copyWith(terminalIdleMinutes: int.parse(text)));
                }
              },
              child: OsmiumText(s.terminalIdleMinutes.toString() + context.l10n.termMinutes),
            ),
          ),
          _Row(
            icon: CupertinoIcons.chevron_left_slash_chevron_right,
            title: context.l10n.termLocal,
            caption: context.l10n.termLocalInfo,
            captionMaxLines: null,
            trailing: OsmiumButton(
              secondary: true,
              onPressed: app.host.controllerRequest != null ? null : () => _openLocalTerminals(app),
              child: OsmiumText(context.l10n.termManage),
            ),
          ),
          _Row(
            icon: CupertinoIcons.rocket,
            title: context.l10n.allowQuickLaunch,
            trailing: _Switch(
              label: context.l10n.allowQuickLaunch,
              value: s.hostAllowQuickLaunch,
              onChanged: (v) => save(s.copyWith(hostAllowQuickLaunch: v)),
            ),
          ),
          if (Platform.isLinux)
            _Row(
              icon: CupertinoIcons.lock_shield,
              title: context.l10n.rememberRemoteAccessPermission,
              caption: context.l10n.reuseHostPermissions,
              trailing: _Switch(
                label: context.l10n.rememberRemoteAccessPermission,
                value: s.hostRememberAuthorization,
                onChanged: (v) =>
                    save(s.copyWith(hostRememberAuthorization: v)),
              ),
            ),
        ],
      ),
      _Header(context.l10n.advancedOptions),
      _Group(
        children: [
          _Row(
            title: _captureEditing,
            caption: context.l10n.videoChangesHint,
            trailing: _Switch(
              label: _captureEditing,
              value: s.allowCaptureSettingsWhileControlled,
              onChanged: locked || app.host.controllerName != null
                  ? null
                  : (v) => save(
                      app.settings.copyWith(
                        allowCaptureSettingsWhileControlled: v,
                      ),
                    ),
            ),
          ),
        ],
      ),
    ];
  }

  // 远程开关机

  List<Widget> _remotePower(AppController app) {
    final s = app.settings;
    return [
      _Header(context.l10n.thisPcRemotePower, first: true),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.power,
            title: context.l10n.allowRemotePowerControlFromSameAccount,
            trailing: _Switch(
              label: context.l10n.allowRemotePowerControlFromSameAccount,
              value: s.hostAllowRemotePower,
              onChanged: (v) async {
                if (v &&
                    !await app.platformBridge.requestPowerAuthorization()) {
                  if (mounted) {
                    OsmiumToast.show(
                      context,
                      appStrings.automationPermissionHint,
                    );
                  }
                  return;
                }
                await app.updateSettings(
                  app.settings.copyWith(hostAllowRemotePower: v),
                );
              },
            ),
          ),
        ],
      ),
      _Header(context.l10n.networkAdapterWakeEnvironment),
      FutureBuilder(
        future: _wakeAddresses,
        builder: (context, snapshot) {
          final macs =
              (snapshot.data?['macs'] as List?)?.whereType<String>().toList() ??
              const <String>[];
          return _Group(
            children: [
              _Row(
                icon: CupertinoIcons.antenna_radiowaves_left_right,
                title: context.l10n.detectedNetworkAdapter,
                trailing: _Pill(macs.isEmpty ? '-' : macs.join('  ')),
              ),
              _Row(
                title: context.l10n.remoteWakeNotes,
                caption: context.l10n.wakeOnLanRequirements,
                trailing: OsmiumButton(
                  secondary: true,
                  onPressed: () => setState(
                    () => _wakeAddresses = _platform.ethernetWakeAddresses(),
                  ),
                  child: OsmiumText(context.l10n.refresh),
                ),
              ),
            ],
          );
        },
      ),
    ];
  }

  // 画面

  List<Widget> _video(AppController app) {
    final s = app.settings.forDecoder;
    final save = app.updateSettings;
    final selected = (s.desiredWidth, s.desiredHeight);
    final displays = WidgetsBinding.instance.platformDispatcher.displays;
    final nativeSizes = <(int, int)>{
      for (final d in displays)
        if (d.size.width >= 320 && d.size.height >= 240)
          (d.size.width.round(), d.size.height.round()),
    };
    final nativeRates = <int>{
      for (final d in displays)
        if (d.refreshRate >= 24) d.refreshRate.round(),
    };
    final presets = <(int, int)>[
      ...OsmiumConstants.resolutionPresets,
      for (final size in nativeSizes)
        if (!OsmiumConstants.resolutionPresets.contains(size)) size,
    ];
    final rates = {
      ...OsmiumConstants.fpsPresets,
      ...nativeRates,
      s.desiredFps,
    }.toList()..sort();
    final rec = OsmiumSettings.recommendedBitrateKbps(
      s.desiredWidth,
      s.desiredHeight,
      s.desiredFps,
      yuv444: s.enableYuv444,
    );
    final maxKbps = s.unlockBitrate ? 500000 : 150000;
    final dragging = _bitrateDraft != null;
    final bitrate = (_bitrateDraft ?? s.streamBitrateKbps).clamp(
      _bitrateMinKbps,
      maxKbps,
    );
    final auto = !dragging && s.autoBitrate;
    return [
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.viewfinder,
            title: context.l10n.resolution,
            caption:
                selected !=
                    (app.settings.desiredWidth, app.settings.desiredHeight)
                ? context.l10n.linuxDecoderResolutionLimit(s.desiredWidth, s.desiredHeight)
                : context.l10n.encodingSizeHint,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Popup(
                  value: selected,
                  options: {
                    for (final (w, h) in presets)
                      (w, h): nativeSizes.contains((w, h))
                          ? context.l10n.nativeResolutionOption(w, h)
                          : '$w × $h',
                    if (!presets.contains(selected))
                      selected: context.l10n.customResolutionLabel(selected.$1, selected.$2),
                  },
                  onChanged: (v) => save(
                    app.settings.copyWith(
                      desiredWidth: v.$1,
                      desiredHeight: v.$2,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OsmiumButton(
                  secondary: true,
                  onPressed: () => _customResolution(app),
                  child: OsmiumText(context.l10n.custom),
                ),
              ],
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.speedometer,
            title: context.l10n.frameRateLimit,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Popup(
                  value: s.desiredFps,
                  options: {
                    for (final v in rates)
                      v: nativeRates.contains(v)
                          ? context.l10n.nativeFpsOption(v)
                          : '$v FPS',
                  },
                  onChanged: (v) => save(app.settings.copyWith(desiredFps: v)),
                ),
                const SizedBox(width: 8),
                OsmiumButton(
                  secondary: true,
                  onPressed: () => _customFps(app),
                  child: OsmiumText(context.l10n.custom),
                ),
              ],
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.waveform,
            title: context.l10n.videoBitrate,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!auto && bitrate != rec) ...[
                  OsmiumButton(
                    secondary: true,
                    onPressed: () {
                      _bitrateTimer?.cancel();
                      _pendingBitrateSave = null;
                      setState(() => _bitrateDraft = null);
                      save(
                        app.settings.copyWith(
                          autoBitrate: true,
                          desiredBitrateKbps: rec,
                        ),
                      );
                    },
                    child: OsmiumText(context.l10n.recommendedBitrate((rec / 1000).round())),
                  ),
                  const SizedBox(width: 8),
                ],
                _Pill('${(bitrate / 1000).toStringAsFixed(1)} Mbps'),
              ],
            ),
            footer: MacosSlider(
              min: _bitrateMinKbps.toDouble(),
              max: maxKbps.toDouble(),
              value: bitrate.toDouble(),
              semanticLabel: context.l10n.videoBitrate,
              onChanged: (v) => _dragBitrate(app, v),
            ),
          ),
          _Row(
            title: context.l10n.autoAdjustBitrate,
            trailing: _Switch(
              label: context.l10n.autoAdjustBitrate,
              value: auto,
              onChanged: (v) => save(app.settings.copyWith(autoBitrate: v)),
            ),
          ),
          _Row(
            title: context.l10n.unlockUltraBitrate,
            trailing: _Switch(
              label: context.l10n.unlockUltraBitrate,
              value: s.unlockBitrate,
              onChanged: (v) => save(
                app.settings.copyWith(
                  unlockBitrate: v,
                  desiredBitrateKbps: v
                      ? null
                      : app.settings.desiredBitrateKbps.clamp(
                          _bitrateMinKbps,
                          150000,
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.macwindow,
            title: context.l10n.streamWindowMode,
            trailing: _Popup(
              value: s.sessionWindowMode,
              options: {
                SessionWindowMode.windowed: context.l10n.window,
                SessionWindowMode.fullScreen: context.l10n.fullscreen,
              },
              onChanged: (v) => save(s.copyWith(sessionWindowMode: v)),
            ),
          ),
          if (Platform.isMacOS)
            _Row(
              title: context.l10n.confirmBeforeClosingARemoteWindow,
              trailing: _Switch(
                label: context.l10n.confirmBeforeClosingARemoteWindow,
                value: s.confirmCloseSessionWindow,
                onChanged: (v) =>
                    save(s.copyWith(confirmCloseSessionWindow: v)),
              ),
            ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.film,
            title: context.l10n.videoCodec,
            trailing: _Popup(
              value: s.codecPref,
              options: {
                VideoCodecPref.auto: context.l10n.autoLabel,
                VideoCodecPref.h264: 'H.264',
                VideoCodecPref.hevc: 'HEVC',
                if (_supportsAv1 || s.codecPref == VideoCodecPref.av1)
                  VideoCodecPref.av1: _supportsAv1 ? 'AV1' : context.l10n.av1Unavailable,
              },
              onChanged: (v) => save(s.copyWith(codecPref: v)),
            ),
          ),
          _Row(
            icon: CupertinoIcons.sun_max,
            title: context.l10n.hdrStreaming,
            caption: context.l10n.hdrStreamingHint,
            trailing: _Switch(
              label: context.l10n.hdrStreaming,
              value: s.enableHdr,
              onChanged: (v) => save(s.copyWith(enableHdr: v)),
            ),
          ),
          _Row(
            icon: CupertinoIcons.color_filter,
            title: 'YUV 4:4:4',
            caption: context.l10n.yuv444Hint,
            trailing: _Switch(
              label: 'YUV 4:4:4',
              value: s.enableYuv444,
              onChanged: (v) => save(s.copyWith(enableYuv444: v)),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.chart_bar,
            title: context.l10n.showPerformanceHudByDefault,
            trailing: _Popup(
              value: s.osdLevel,
              options: {
                OsdLevel.off: context.l10n.off,
                OsdLevel.compact: context.l10n.compact,
                OsdLevel.standard: context.l10n.standardMode,
                OsdLevel.detailed: context.l10n.detailsMode,
              },
              onChanged: (v) => save(s.copyWith(osdLevel: v)),
            ),
          ),
          _Row(
            icon: CupertinoIcons.waveform_path_ecg,
            title: context.l10n.networkOsd,
            trailing: _Switch(
              label: context.l10n.networkOsd,
              value: s.showNetworkOsd,
              onChanged: (v) => save(s.copyWith(showNetworkOsd: v)),
            ),
          ),
          if (s.showNetworkOsd)
            _Row(
              icon: CupertinoIcons.resize,
              title: context.l10n.networkOsdSize,
              trailing: _Popup(
                value: s.networkOsdSize,
                options: {
                  NetworkOsdSize.small: context.l10n.networkOsdSmall,
                  NetworkOsdSize.medium: context.l10n.networkOsdMedium,
                  NetworkOsdSize.large: context.l10n.networkOsdLarge,
                },
                onChanged: (v) => save(s.copyWith(networkOsdSize: v)),
              ),
            ),
          _Row(
            icon: CupertinoIcons.lock,
            title: context.l10n.osdPositionLocked,
            trailing: _Switch(
              label: context.l10n.osdPositionLocked,
              value: s.osdPositionLocked,
              onChanged: (v) => save(s.copyWith(osdPositionLocked: v)),
            ),
          ),
        ],
      ),
    ];
  }

  void _dragBitrate(AppController app, double value) {
    final kbps = (value / 500).round() * 500;
    setState(() => _bitrateDraft = kbps);
    _bitrateTimer?.cancel();
    _pendingBitrateSave = () {
      _pendingBitrateSave = null;
      app.updateSettings(
        app.settings.copyWith(autoBitrate: false, desiredBitrateKbps: kbps),
      );
    };
    _bitrateTimer = Timer(const Duration(milliseconds: 350), () {
      _pendingBitrateSave?.call();
      if (mounted) setState(() => _bitrateDraft = null);
    });
  }

  Future<void> _customResolution(AppController app) async {
    final s = app.settings.forDecoder;
    final value = await showOsmiumTextInput(
      context,
      title: appStrings.customResolution,
      initial: '${s.desiredWidth}×${s.desiredHeight}',
    );
    if (!mounted || value == null) return;
    final m = RegExp(r'^(\d{3,4})\s*[x×]\s*(\d{3,4})$').firstMatch(value);
    final w = int.tryParse(m?[1] ?? '');
    final h = int.tryParse(m?[2] ?? '');
    if (w == null ||
        h == null ||
        w < 320 ||
        w > 7680 ||
        h < 240 ||
        h > 4320 ||
        w.isOdd ||
        h.isOdd) {
      OsmiumToast.show(context, appStrings.useEvenDimensionsSuchAs19201080);
      return;
    }
    if (OsmiumConstants.fitDecoderResolution(w, h) != (w, h)) {
      OsmiumToast.show(context, appStrings.resolutionLimitHint);
      return;
    }
    await app.updateSettings(
      app.settings.copyWith(desiredWidth: w, desiredHeight: h),
    );
  }

  Future<void> _customFps(AppController app) async {
    final text = await showOsmiumTextInput(
      context,
      title: appStrings.customFrameRate,
      initial: '${app.settings.desiredFps}',
      maxLength: 3,
    );
    if (!mounted || text == null) return;
    final parsed = int.tryParse(text);
    if (parsed == null ||
        parsed < OsmiumConstants.minStreamFps ||
        parsed > OsmiumConstants.maxStreamFps) {
      OsmiumToast.show(
        context,
        appStrings.enterFpsRange(OsmiumConstants.minStreamFps, OsmiumConstants.maxStreamFps),
      );
      return;
    }
    await app.updateSettings(app.settings.copyWith(desiredFps: parsed));
  }

  // 音频与输入

  List<Widget> _audioInput(AppController app) {
    final s = app.settings;
    final save = app.updateSettings;
    return [
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.speaker_slash,
            title: context.l10n.muteWhenUnfocused,
            trailing: _Switch(
              label: context.l10n.muteWhenUnfocused,
              value: s.muteOnFocusLoss,
              onChanged: (v) => save(app.settings.copyWith(muteOnFocusLoss: v)),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.speaker_2,
            title: context.l10n.playHostAudio,
            trailing: _Switch(
              label: context.l10n.playHostAudio,
              value: s.enableAudio,
              onChanged: (v) => save(app.settings.copyWith(enableAudio: v)),
            ),
          ),
          _Row(
            title: context.l10n.muteHostSpeakersOnConnection,
            trailing: _Switch(
              label: context.l10n.muteHostSpeakersOnConnection,
              value: s.muteHostSpeakers,
              onChanged: s.enableAudio
                  ? (v) => save(app.settings.copyWith(muteHostSpeakers: v))
                  : null,
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.command,
            title: context.l10n.captureSystemKeys,
            trailing: _Switch(
              label: context.l10n.captureSystemKeys,
              value: s.captureSystemKeys,
              onChanged: (v) async {
                if (v &&
                    !await app.platformBridge.isAccessibilityTrusted(
                      prompt: true,
                    )) {
                  if (mounted) {
                    OsmiumToast.show(context, appStrings.accessibilityPermissionHint);
                  }
                  return;
                }
                await save(app.settings.copyWith(captureSystemKeys: v));
              },
            ),
          ),
          _Row(
            title: context.l10n.commandKeyMapping,
            trailing: _Popup(
              value: s.commandKeyMapping,
              options: const {
                CommandKeyMapping.ctrl: 'Ctrl',
                CommandKeyMapping.win: 'Windows',
              },
              onChanged: (v) => save(s.copyWith(commandKeyMapping: v)),
            ),
          ),
          _Row(
            title: context.l10n.absoluteMouseMode,
            trailing: _Switch(
              label: context.l10n.absoluteMouseMode,
              value: s.absoluteMouse,
              onChanged: (v) => save(s.copyWith(absoluteMouse: v)),
            ),
          ),
          _Row(
            title: context.l10n.smartMouseMode,
            trailing: _Switch(
              label: context.l10n.smartMouseMode,
              value: s.smartMouse,
              onChanged: (v) => save(s.copyWith(smartMouse: v)),
            ),
          ),
          _Row(
            title: context.l10n.swapMouseButtons,
            trailing: _Switch(
              label: context.l10n.swapMouseButtons,
              value: s.swapMouseButtons,
              onChanged: (v) => save(s.copyWith(swapMouseButtons: v)),
            ),
          ),
          _Row(
            title: context.l10n.reverseScrollDirection,
            trailing: _Switch(
              label: context.l10n.reverseScrollDirection,
              value: s.reverseScroll,
              onChanged: (v) => save(s.copyWith(reverseScroll: v)),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.gamecontroller,
            title: context.l10n.holdStartForGamepadMouse,
            trailing: _Switch(
              label: context.l10n.holdStartForGamepadMouse,
              value: s.gamepadMouse,
              onChanged: (v) => save(app.settings.copyWith(gamepadMouse: v)),
            ),
          ),
          _Row(
            title: context.l10n.multiControllerSupport,
            trailing: _Switch(
              label: context.l10n.multiControllerSupport,
              value: s.multiController,
              onChanged: (v) => save(s.copyWith(multiController: v)),
            ),
          ),
          _Row(
            title: context.l10n.swapABAndXYFaceButtons,
            trailing: _Switch(
              label: context.l10n.swapABAndXYFaceButtons,
              value: s.swapFaceButtons,
              onChanged: (v) => save(s.copyWith(swapFaceButtons: v)),
            ),
          ),
          _Row(
            title: context.l10n.captureGamepadInBackground,
            trailing: _Switch(
              label: context.l10n.captureGamepadInBackground,
              value: s.backgroundGamepad,
              onChanged: (v) => save(s.copyWith(backgroundGamepad: v)),
            ),
          ),
        ],
      ),
    ];
  }

  // 网络

  List<Widget> _network(AppController app) {
    final s = app.settings;
    final save = app.updateSettings;
    return [
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.link,
            title: context.l10n.signalingServer,
            caption: s.signalingServerOverride.isEmpty
                ? context.l10n.defaultServerName(OsmiumConstants.defaultSignalingUrl)
                : s.signalingServerOverride,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                if (s.signalingServerOverride.isNotEmpty)
                  OsmiumButton(
                    secondary: true,
                    onPressed: () =>
                        save(s.copyWith(signalingServerOverride: '')),
                    child: OsmiumText(context.l10n.themeColorReset),
                  ),
                OsmiumButton(
                  secondary: true,
                  onPressed: () async {
                    final text = await showOsmiumTextInput(
                      context,
                      title: appStrings.signalingServer,
                      initial: app.settings.signalingServerOverride,
                      placeholder: appStrings.blankUsesDefault(OsmiumConstants.defaultSignalingUrl),
                      maxLength: 256,
                      validate: (value) =>
                          SignalingClient.isValidServerOverride(value)
                          ? null
                          : context.l10n.invalidServerAddress,
                    );
                    if (!mounted || text == null) return;
                    await save(
                      app.settings.copyWith(
                        signalingServerOverride:
                            SignalingClient.normalizeServerOverride(text),
                      ),
                    );
                  },
                  child: OsmiumText(
                    s.signalingServerOverride.isEmpty ? context.l10n.custom : context.l10n.change,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.antenna_radiowaves_left_right,
            title: context.l10n.stunPort,
            trailing: OsmiumButton(
              secondary: true,
              onPressed: s.relayOnly
                  ? null
                  : () async {
                      final text = await showOsmiumTextInput(
                        context,
                        title: appStrings.stunPort,
                        initial: '${app.settings.stunPortOverride}',
                        placeholder: appStrings.option0ForAuto,
                        maxLength: 5,
                      );
                      if (!mounted || text == null) return;
                      final port = int.tryParse(text);
                      if (port == null || port < 0 || port > 65535) {
                        OsmiumToast.show(context, appStrings.enter065535);
                        return;
                      }
                      await save(app.settings.copyWith(stunPortOverride: port));
                    },
              child: OsmiumText(
                s.stunPortOverride == 0 ? context.l10n.auto : '${s.stunPortOverride}',
              ),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.arrow_up_arrow_down,
            title: context.l10n.hostDirectVideoUdpPacketSize,
            trailing: OsmiumButton(
              secondary: true,
              onPressed: app.host.streaming || s.relayOnly
                  ? null
                  : () async {
                      const min = HostCaptureConfig.minUdpVideoMtu;
                      const max = HostCaptureConfig.maxUdpVideoMtu;
                      final text = await showOsmiumTextInput(
                        context,
                        title: appStrings.directVideoUdpPacketSize,
                        initial: '${app.settings.udpVideoMtu}',
                        placeholder: appStrings.automaticOrByteRange(min, max),
                        maxLength: 4,
                        validate: (text) {
                          final size = int.tryParse(text);
                          return size != null &&
                                  (size == 0 || size >= min && size <= max)
                              ? null
                              : context.l10n.zeroOrRange(min, max);
                        },
                      );
                      if (!mounted || text == null || app.host.streaming) {
                        return;
                      }
                      await save(
                        app.settings.copyWith(udpVideoMtu: int.parse(text)),
                      );
                    },
              child: OsmiumText(
                s.udpVideoMtu == 0 ? context.l10n.auto : context.l10n.byteCount(s.udpVideoMtu),
              ),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.bell_slash,
            title: context.l10n.showNetworkQualityWarnings,
            trailing: _Switch(
              label: context.l10n.showNetworkQualityWarnings,
              value: s.connectionWarnings,
              onChanged: (value) => save(s.copyWith(connectionWarnings: value)),
            ),
          ),
          _Row(
            icon: CupertinoIcons.globe,
            title: context.l10n.bypassLocalProxy,
            trailing: _Switch(
              label: context.l10n.bypassLocalProxy,
              value: s.bypassLocalProxy,
              onChanged: (v) => save(s.copyWith(bypassLocalProxy: v)),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.cloud,
            title: context.l10n.cloudRelayOnly,
            trailing: _Switch(
              label: context.l10n.cloudRelayOnly,
              value: s.relayOnly,
              onChanged: (v) => save(s.copyWith(relayOnly: v)),
            ),
          ),
          _Row(
            icon: CupertinoIcons.globe,
            title: context.l10n.ipv6Direct,
            caption: context.l10n.ipv6DirectHint,
            trailing: _Switch(
              label: context.l10n.ipv6Direct,
              value: s.enableIpv6Direct,
              onChanged: (v) => save(s.copyWith(enableIpv6Direct: v)),
            ),
          ),
          _Row(
            icon: CupertinoIcons.shield,
            title: context.l10n.conservativeNatPunch,
            caption: context.l10n.reduceProbeTrafficHint,
            trailing: _Switch(
              label: context.l10n.conservativeNatPunch,
              value: s.conservativeNatPunch,
              onChanged: (v) => save(s.copyWith(conservativeNatPunch: v)),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.lock_shield,
            title: context.l10n.encryptedTransport,
            trailing: _Switch(
              label: context.l10n.encryptedTransport,
              value: s.enableEncryption,
              onChanged: (v) async {
                if (v ||
                    await showOsmiumConfirm(
                      context,
                      title: appStrings.turnOffEndToEndEncryption,
                      message: appStrings.encryptionScopeHint,
                      destructive: true,
                    )) {
                  await save(app.settings.copyWith(enableEncryption: v));
                }
              },
            ),
          ),
        ],
      ),
    ];
  }

  // 设备管理

  List<Widget> _devices(AppController app) {
    final s = app.settings;
    final localId = app.identity.deviceId;
    final devices = app.accountDevices;
    return [
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.desktopcomputer,
            title: context.l10n.showThisDeviceInSidebar,
            trailing: _Switch(
              label: context.l10n.showThisDeviceInSidebar,
              value: s.showLocalDeviceInSidebar,
              onChanged: (v) =>
                  app.updateSettings(s.copyWith(showLocalDeviceInSidebar: v)),
            ),
          ),
          _Row(
            icon: CupertinoIcons.sidebar_left,
            title: context.l10n.showSameAccountDevicesInSidebar,
            trailing: _Switch(
              label: context.l10n.showSameAccountDevicesInSidebar,
              value: s.showSidebarDevices,
              onChanged: (v) =>
                  app.updateSettings(s.copyWith(showSidebarDevices: v)),
            ),
          ),
        ],
      ),
      if (!app.isLoggedIn)
        _Group(
          children: [
            _Row(
              icon: CupertinoIcons.person_crop_circle,
              title: context.l10n.notSignedIn,
              trailing: OsmiumButton(
                onPressed: () =>
                    ShellScope.of(context).navigate(ShellDestination.account),
                child: OsmiumText(context.l10n.signIn),
              ),
            ),
          ],
        )
      else ...[
        _Group(
          children: [
            _Row(
              icon: CupertinoIcons.desktopcomputer,
              title: context.l10n.signedInAccountDevices,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OsmiumText(
                    '${devices.length} / 1000',
                    style: MacosTheme.of(context).typography.footnote.copyWith(
                      color: OsmiumMacTheme.secondaryText(context),
                      fontFeatures: OsmiumMacTheme.tabular,
                    ),
                  ),
                  const SizedBox(width: 10),
                  OsmiumButton(
                    secondary: true,
                    onPressed: app.refreshingDevices
                        ? null
                        : () => app.refreshAccountDevices(),
                    child: OsmiumText(context.l10n.refresh),
                  ),
                ],
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, d) in devices.indexed) ...[
                if (i > 0) const SizedBox(height: 6),
                _deviceCard(app, d, localId),
              ],
            ],
          ),
        ),
      ],
    ];
  }

  Widget _deviceCard(AppController app, AccountDeviceDto d, String localId) {
    final s = app.settings;
    final id = DeviceIdentity.normalizeDeviceId(d.deviceId);
    final formatted = DeviceIdentity.formatDeviceId(d.deviceId);
    final isSelf = id == localId;
    final name = d.displayName.isEmpty ? formatted : d.displayName;
    final status = d.isBeingControlled
        ? context.l10n.inUse
        : d.isOnline
        ? context.l10n.online
        : context.l10n.offline;
    final locked =
        app.host.controllerName != null ||
        app.host.streaming ||
        _deviceActionsInFlight.contains(id);
    final power = !isSelf && d.isComputerDevice && d.allowRemotePower;
    final canPower = !locked && app.isProfileComplete;
    return _Group(
      children: [
        _Row(
          icon: CupertinoIcons.desktopcomputer,
          title: isSelf
              ? context.l10n.thisDeviceDetails(name, formatted)
              : '$name - $formatted',
          caption: [
            status,
            d.osVersion,
            d.lastIp,
          ].where((e) => e.isNotEmpty).join(' - '),
          footer: isSelf
              ? null
              : Align(
                  alignment: Alignment.centerRight,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (power && !d.isOnline)
                        _deviceButton(
                          context.l10n.wakeUpWol,
                          canPower && d.wolMacs.isNotEmpty
                              ? () => _devicePower(
                                  app,
                                  d,
                                  name,
                                  'wake',
                                  context.l10n.wakeUpWol,
                                )
                              : null,
                        ),
                      if (power && d.isOnline) ...[
                        _deviceButton(
                          context.l10n.powerRestart,
                          canPower
                              ? () => _devicePower(
                                  app,
                                  d,
                                  name,
                                  'restart',
                                  context.l10n.powerRestart,
                                )
                              : null,
                        ),
                        _deviceButton(
                          context.l10n.shutDownLabel,
                          canPower
                              ? () => _devicePower(
                                  app,
                                  d,
                                  name,
                                  'shutdown',
                                  context.l10n.shutDownLabel,
                                )
                              : null,
                        ),
                      ],
                      _deviceButton(
                        context.l10n.rename,
                        locked ? null : () => _renameDevice(app, d, name),
                      ),
                      _deviceButton(
                        context.l10n.signOutLabel,
                        locked ? null : () => _signOutDevice(app, d, name),
                      ),
                    ],
                  ),
                ),
          trailing: isSelf || !d.supportsRemoteHost
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    OsmiumText(
                      context.l10n.sidebar,
                      style: MacosTheme.of(context).typography.footnote
                          .copyWith(
                            color: OsmiumMacTheme.secondaryText(context),
                          ),
                    ),
                    const SizedBox(width: 8),
                    _Switch(
                      label: context.l10n.showSidebarItem(name),
                      value: !s.hiddenSidebarDeviceIds.contains(id),
                      onChanged: s.showSidebarDevices
                          ? (show) {
                              final hidden = app.settings.hiddenSidebarDeviceIds
                                  .toSet();
                              show ? hidden.remove(id) : hidden.add(id);
                              app.updateSettings(
                                app.settings.copyWith(
                                  hiddenSidebarDeviceIds: hidden.toList(),
                                ),
                              );
                            }
                          : null,
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _deviceButton(String label, VoidCallback? onPressed) => OsmiumButton(
    secondary: true,
    onPressed: onPressed,
    child: OsmiumText(label),
  );

  Future<void> _runDeviceAction(
    AppController app,
    AccountDeviceDto device,
    Future<String?> Function(bool Function() stillAllowed) run,
  ) async {
    bool stillAllowed() =>
        mounted &&
        app.isLoggedIn &&
        app.host.controllerName == null &&
        !app.host.streaming;
    final id = DeviceIdentity.normalizeDeviceId(device.deviceId);
    if (!stillAllowed() || !_deviceActionsInFlight.add(id)) return;
    setState(() {});
    try {
      final message = await run(stillAllowed);
      if (mounted && message != null) OsmiumToast.show(context, message);
    } finally {
      _deviceActionsInFlight.remove(id);
      if (mounted) setState(() {});
    }
  }

  Future<void> _devicePower(
    AppController app,
    AccountDeviceDto device,
    String name,
    String action,
    String label,
  ) => _runDeviceAction(app, device, (stillAllowed) async {
    if (action != 'wake' &&
        !await showOsmiumConfirm(
          context,
          title: context.l10n.confirmTargetAction(label, name),
          confirmLabel: label,
          destructive: true,
        )) {
      return null;
    }
    if (!stillAllowed() || !app.isProfileComplete) return null;
    final current = app.findAccountDevice(device.deviceId);
    if (current == null ||
        !current.isComputerDevice ||
        !current.allowRemotePower ||
        (action == 'wake'
            ? current.isOnline || current.wolMacs.isEmpty
            : !current.isOnline)) {
      return appStrings.deviceStatusChangedRefreshAndTryAgain;
    }
    final result = await app.executeRemotePowerAction(current, action);
    return result.message;
  });

  Future<void> _renameDevice(
    AppController app,
    AccountDeviceDto device,
    String name,
  ) => _runDeviceAction(app, device, (stillAllowed) async {
    final next = await showOsmiumTextInput(
      context,
      title: appStrings.renameDevice,
      initial: name,
      maxLength: 32,
    );
    if (next == null || next.isEmpty || !stillAllowed()) return null;
    return await app.renameRemoteDevice(device.deviceId, next)
        ? appStrings.deviceNameUpdated
        : appStrings.renameFailed;
  });

  Future<void> _signOutDevice(
    AppController app,
    AccountDeviceDto device,
    String name,
  ) => _runDeviceAction(app, device, (stillAllowed) async {
    if (!await showOsmiumConfirm(
          context,
          title: appStrings.signOutPrompt(name),
          confirmLabel: appStrings.signOutLabel,
          destructive: true,
        ) ||
        !stillAllowed()) {
      return null;
    }
    if (!await app.removeRemoteDevice(device.deviceId)) return appStrings.couldNotSignOutThisDevice;
    final hidden = app.settings.hiddenSidebarDeviceIds;
    final id = DeviceIdentity.normalizeDeviceId(device.deviceId);
    if (hidden.contains(id)) {
      await app.updateSettings(
        app.settings.copyWith(
          hiddenSidebarDeviceIds: hidden.where((value) => value != id).toList(),
        ),
      );
    }
    return appStrings.deviceSignedOut;
  });

  // 关于

  Future<void> _checkForUpdate() async {
    if (_checkingUpdate) return;
    final app = ref.read(appControllerProvider);
    if (app.host.controllerName != null) return;
    setState(() => _checkingUpdate = true);
    try {
      final installed = await _version;
      if (installed == null) throw StateError('Missing installed version');
      final update = await MacUpdate.check(
        installed,
        app.signaling.proxy,
        baseUrl: app.accountService.apiBaseUrl,
      );
      if (!mounted || app.host.controllerName != null) return;
      if (update == null) {
        OsmiumToast.show(context, appStrings.upToDate);
      } else if (update.download == null) {
        await showOsmiumAlert(
          context,
          title: appStrings.newVersionAvailable(update.version),
          message: appStrings.noDownloadLinkAvailable,
        );
      } else if (await showOsmiumConfirm(
            context,
            title: appStrings.newVersionAvailable(update.version),
            message: update.notes,
            confirmLabel: appStrings.download,
          ) &&
          mounted) {
        final opened = await _platform.openExternalUrl(
          update.download.toString(),
        );
        if (!opened && mounted) OsmiumToast.show(context, appStrings.unableToOpenTheDownloadLink);
      }
    } on Exception {
      if (mounted) OsmiumToast.show(context, appStrings.couldNotCheckForUpdates);
    } on StateError {
      if (mounted) OsmiumToast.show(context, appStrings.couldNotReadAppVersion);
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  Future<void> _openErrorCodes() async {
    final strings = context.l10n;
    try {
      final reference = await ErrorReference.load(
        Localizations.localeOf(context).languageCode,
        rootBundle.loadString,
      );
      if (!mounted) return;
      await showMacosSheet<void>(
        context: context,
        barrierDismissible: true,
        builder: (_) => ErrorReferenceSheet(reference),
      );
    } catch (_) {
      if (mounted) OsmiumToast.show(context, strings.errorCodeReferenceUnavailable);
    }
  }

  List<Widget> _about() {
    final theme = MacosTheme.of(context);
    void open(String url) => _platform.openExternalUrl(url);
    String displayVersion(String? installed) {
      if (installed == null) return '';
      final version = installed.split('+').first;
      final display = RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)
          ? '$version.0'
          : version;
      return 'Version $display${installed.substring(version.length)}';
    }

    return [
      OsmiumCard(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 34),
        child: Column(
          children: [
            const Image(
              image: AssetImage('assets/images/osmium_logo.png'),
              width: 112,
              height: 112,
            ),
            const SizedBox(height: 12),
            OsmiumText(
              'OsmiumRemote',
              style: theme.typography.largeTitle.copyWith(
                fontSize: 28,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.info_circle,
            title: context.l10n.version,
            trailing: FutureBuilder(
              future: _version,
              builder: (_, v) => OsmiumText(
                displayVersion(v.data),
                style: theme.typography.body.copyWith(
                  color: OsmiumMacTheme.secondaryText(context),
                  fontFeatures: OsmiumMacTheme.tabular,
                ),
              ),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.arrow_down_circle,
            title: context.l10n.softwareUpdate,
            trailing: OsmiumButton(
              secondary: true,
              onPressed: _checkingUpdate ? null : _checkForUpdate,
              child: OsmiumText(_checkingUpdate ? context.l10n.checking : context.l10n.checkForUpdates),
            ),
          ),
          _Row(
            icon: CupertinoIcons.doc_text_search,
            title: context.l10n.errorCodeReference,
            trailing: OsmiumButton(
              secondary: true,
              onPressed: _openErrorCodes,
              child: OsmiumText(context.l10n.errorCodeReferenceOpen),
            ),
          ),
        ],
      ),
      _Group(
        children: [
          _Row(
            icon: CupertinoIcons.chevron_left_slash_chevron_right,
            title: 'Osmium',
            trailing: _Link(
              'OsmiumRemote/Osmium',
              onTap: () => open('https://github.com/OsmiumRemote/Osmium'),
            ),
          ),
          _Row(
            icon: CupertinoIcons.chevron_left_slash_chevron_right,
            title: 'Osmium Web',
            trailing: _Link(
              'OsmiumRemote/OsmiumWeb',
              onTap: () => open('https://github.com/OsmiumRemote/OsmiumWeb'),
            ),
          ),
        ],
      ),
      Center(
        child: CloudProviders(
          label: context.l10n.cloudProviderLabel,
          lambda: context.l10n.cloudProviderLambda,
          conjunction: context.l10n.cloudProviderAnd,
          aliyun: context.l10n.cloudProviderAliyun,
          style: theme.typography.body.copyWith(
            fontSize: 13,
            color: OsmiumMacTheme.secondaryText(context),
          ),
        ),
      ),
    ];
  }
}

// Layout constants from Windows SettingsRowCard: padding 18,13, a 28px icon
// column, 14px gap, 38px minimum content height, 195px combo boxes.
const double _kIconSlot = 28;
const double _kIconGap = 14;
const double _kTrailingWidth = 200;

class _BossKeyRecorderSheet extends StatefulWidget {
  const _BossKeyRecorderSheet({
    required this.initial,
    required this.onApply,
  });

  final BossKeyShortcut initial;
  final Future<bool> Function(BossKeyShortcut shortcut) onApply;

  @override
  State<_BossKeyRecorderSheet> createState() => _BossKeyRecorderSheetState();
}

class _BossKeyRecorderSheetState extends State<_BossKeyRecorderSheet> {
  late BossKeyShortcut _draft = widget.initial;
  String? _error;
  bool _busy = false;

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.handled;
    final mods = BossKeyShortcut.modifiersFromKeyboard(
      HardwareKeyboard.instance,
    );
    if (event.logicalKey == LogicalKeyboardKey.escape && mods == 0) {
      if (!_busy) Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    if (BossKeyShortcut.isModifierKey(event.logicalKey)) {
      return KeyEventResult.handled;
    }
    final keyCode =
        BossKeyShortcut.keyCodeFromPhysicalKey(event.physicalKey) ??
        BossKeyShortcut.keyCodeFromLogicalKey(event.logicalKey);
    if (keyCode == null || mods == 0) {
      setState(() => _error = context.l10n.bossKeyInvalid);
      return KeyEventResult.handled;
    }
    final candidate = BossKeyShortcut(mods, keyCode);
    if (!candidate.isValid) {
      setState(() {
        _error = mods == 7
            ? context.l10n.bossKeyConflict
            : context.l10n.bossKeyInvalid;
      });
      return KeyEventResult.handled;
    }
    setState(() {
      _draft = candidate;
      _error = null;
    });
    return KeyEventResult.handled;
  }

  Future<void> _confirm() async {
    if (_busy || !_draft.isValid) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await widget.onApply(_draft);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _busy = false;
        _error = context.l10n.bossKeyRegisterFailed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = MacosTheme.of(context);
    return OsmiumSheet(
      title: context.l10n.bossKeyShortcutTitle,
      width: 440,
      actions: [
        OsmiumButton(
          secondary: true,
          onPressed: _busy || _draft == BossKeyShortcut.defaultShortcut
              ? null
              : () => setState(() {
                  _draft = BossKeyShortcut.defaultShortcut;
                  _error = null;
                }),
          child: OsmiumText(context.l10n.bossKeyResetDefault),
        ),
        OsmiumButton(
          secondary: true,
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: OsmiumText(context.l10n.actionCancel),
        ),
        OsmiumButton(
          onPressed: _busy || !_draft.isValid ? null : _confirm,
          child: OsmiumText(context.l10n.actionConfirm),
        ),
      ],
      child: Focus(
        autofocus: true,
        onKeyEvent: _handleKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
              decoration: BoxDecoration(
                color: OsmiumMacTheme.isDark(context)
                    ? const Color(0xFF1F1F1F)
                    : const Color(0xFFF5F5F7),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: OsmiumMacTheme.cardStroke(context)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OsmiumText(
                    _draft.format(),
                    textAlign: TextAlign.center,
                    style: theme.typography.title2.copyWith(
                      fontWeight: FontWeight.w600,
                      fontFeatures: OsmiumMacTheme.tabular,
                    ),
                  ),
                  const SizedBox(height: 6),
                  OsmiumText(
                    context.l10n.bossKeyCaptureHint,
                    textAlign: TextAlign.center,
                    style: theme.typography.footnote.copyWith(
                      color: OsmiumMacTheme.secondaryText(context),
                    ),
                  ),
                ],
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              OsmiumText(
                _error!,
                style: theme.typography.footnote.copyWith(
                  color: OsmiumMacTheme.danger,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Vertical stack with the Windows panel spacing (8).
class _Panel extends StatelessWidget {
  const _Panel({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          children[i],
        ],
      ],
    );
  }
}

/// Section title (Windows OsmiumSectionHeaderStyle).
class _Header extends StatelessWidget {
  const _Header(this.text, {this.first = false});

  final String text;
  final bool first;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: first ? 0 : 10),
      child: SectionHeader(text),
    );
  }
}

/// Card of rows split by full-width hairlines. A lone row uses the smaller
/// standalone radius, as on Windows.
class _Group extends StatelessWidget {
  const _Group({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final divider = OsmiumMacTheme.divider(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: OsmiumMacTheme.cardFill(context),
        borderRadius: BorderRadius.circular(
          children.length > 1 ? OsmiumMacTheme.cardRadius : 8,
        ),
        border: Border.all(color: OsmiumMacTheme.cardStroke(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Container(height: 1, color: divider),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.title,
    this.icon,
    this.caption,
    this.captionMaxLines = 2,
    this.trailing,
    this.footer,
    this.enabled = true,
  });

  final String title;
  final IconData? icon;
  final String? caption;
  final int? captionMaxLines;
  final Widget? trailing;
  final Widget? footer;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = MacosTheme.of(context);
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 38),
      child: Row(
        children: [
          SizedBox(
            width: _kIconSlot,
            child: icon == null ? null : MacosIcon(icon, size: 20),
          ),
          const SizedBox(width: _kIconGap),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                OsmiumText(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.typography.body.copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (caption != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: OsmiumText(
                      caption!,
                      maxLines: captionMaxLines,
                      overflow: captionMaxLines == null
                          ? TextOverflow.clip
                          : TextOverflow.ellipsis,
                      style: theme.typography.footnote.copyWith(
                        color: OsmiumMacTheme.secondaryText(context),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Opacity(opacity: enabled ? 1 : 0.45, child: row),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.only(
                top: 10,
                left: _kIconSlot + _kIconGap,
              ),
              child: footer,
            ),
        ],
      ),
    );
  }
}

class _Switch extends StatelessWidget {
  const _Switch({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return GlassFocus(
      onActivate: onChanged == null ? null : () => onChanged!(!value),
      child: Semantics(
        label: label,
        child: OsmiumSwitch(value: value, onChanged: onChanged),
      ),
    );
  }
}

/// Fixed-width pop-up button so every row's selector lines up.
class _Popup<T> extends StatelessWidget {
  const _Popup({
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final T value;
  final Map<T, String> options;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: _kTrailingWidth,
    child: OsmiumDropdown<T>(
      value: value,
      options: options,
      onChanged: onChanged,
    ),
  );
}

/// Read-only value capsule (Windows OsmiumSubtlePillBrush).
class _Pill extends StatelessWidget {
  const _Pill(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = GlassTheme.of(context);
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: t.controlFill,
        borderRadius: BorderRadius.circular(6),
      ),
      child: OsmiumText(
        text,
        maxLines: 1,
        style: MacosTheme.of(context).typography.body.copyWith(
          fontWeight: FontWeight.w600,
          fontFeatures: OsmiumMacTheme.tabular,
        ),
      ),
    );
  }
}

class _Link extends StatelessWidget {
  const _Link(this.text, {required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GlassFocus(
      onActivate: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: OsmiumText(
              text,
              style: MacosTheme.of(context).typography.body
                  .copyWith(color: OsmiumMacTheme.brand(context)),
            ),
          ),
        ),
      ),
    );
  }
}

class _AccentColorSheet extends StatefulWidget {
  const _AccentColorSheet({required this.initial});

  final Color initial;

  @override
  State<_AccentColorSheet> createState() => _AccentColorSheetState();
}

class _AccentColorSheetState extends State<_AccentColorSheet> {
  late Color _color = widget.initial;
  late final TextEditingController _hexCtrl = TextEditingController(
    text: OsmiumMacTheme.toHex(widget.initial),
  );

  @override
  void dispose() {
    _hexCtrl.dispose();
    super.dispose();
  }

  void _selectColor(Color color) {
    setState(() {
      _color = color;
      _hexCtrl.text = OsmiumMacTheme.toHex(color);
    });
  }

  void _onHexChanged(String text) {
    final parsed = OsmiumMacTheme.tryParseHex(text);
    if (parsed != null && parsed != _color) {
      setState(() => _color = parsed);
    }
  }

  void _submit() {
    final parsed = OsmiumMacTheme.tryParseHex(_hexCtrl.text) ?? _color;
    Navigator.of(context).pop(parsed);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final r = (_color.r * 255).round().clamp(0, 255);
    final g = (_color.g * 255).round().clamp(0, 255);
    final b = (_color.b * 255).round().clamp(0, 255);
    final selectedArgb = OsmiumMacTheme.colorToArgb(_color);

    return OsmiumSheet(
      title: l10n.accentColor,
      width: 400,
      actions: [
        OsmiumButton(
          secondary: true,
          onPressed: () => Navigator.of(context).pop(),
          child: OsmiumText(l10n.actionCancel),
        ),
        OsmiumButton(
          onPressed: _submit,
          child: OsmiumText(l10n.actionOk),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Row(
            spacing: 12,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: _color,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: OsmiumMacTheme.cardStroke(context),
                  ),
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  OsmiumText(
                    OsmiumMacTheme.toHex(_color),
                    style: MacosTheme.of(context).typography.headline.copyWith(
                      fontFeatures: OsmiumMacTheme.tabular,
                    ),
                  ),
                  OsmiumText(
                    'RGB($r, $g, $b)',
                    style: MacosTheme.of(context).typography.footnote.copyWith(
                      color: OsmiumMacTheme.secondaryText(context),
                      fontFeatures: OsmiumMacTheme.tabular,
                    ),
                  ),
                ],
              ),
            ],
          ),
          OsmiumText(
            l10n.accentPresets,
            style: MacosTheme.of(context).typography.footnote.copyWith(
              color: OsmiumMacTheme.secondaryText(context),
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final swatch in OsmiumMacTheme.accentPresets)
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () => _selectColor(swatch),
                    child: Container(
                      width: 34,
                      height: 34,
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color:
                              OsmiumMacTheme.colorToArgb(swatch) == selectedArgb
                              ? OsmiumMacTheme.brand(context)
                              : OsmiumMacTheme.cardStroke(context),
                          width:
                              OsmiumMacTheme.colorToArgb(swatch) == selectedArgb
                              ? 2
                              : 1,
                        ),
                      ),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: swatch,
                          borderRadius: BorderRadius.circular(5),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              OsmiumText(
                l10n.accentHex,
                style: MacosTheme.of(context).typography.footnote.copyWith(
                  color: OsmiumMacTheme.secondaryText(context),
                ),
              ),
              OsmiumField(
                controller: _hexCtrl,
                placeholder: '#0078D7',
                inputFormatters: [
                  LengthLimitingTextInputFormatter(7),
                  FilteringTextInputFormatter.allow(RegExp(r'[#0-9a-fA-F]')),
                ],
                onChanged: _onHexChanged,
                onSubmitted: (_) => _submit(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ShellCredentialEntry {
  const _ShellCredentialEntry({required this.deviceId, required this.cloud});

  final String deviceId;
  final bool cloud;
}

class _ShellCredentialsSheet extends StatefulWidget {
  const _ShellCredentialsSheet({required this.app});

  final AppController app;

  @override
  State<_ShellCredentialsSheet> createState() => _ShellCredentialsSheetState();
}

class _ShellCredentialsSheetState extends State<_ShellCredentialsSheet> {
  final List<_ShellCredentialEntry> _entries = [];
  int? _selectedIndex;
  bool _loading = true;
  bool _deleting = false;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final loaded = <_ShellCredentialEntry>[];
    String? status;
    try {
      for (final id in await ShellCredentialStore.instance.listDevices()) {
        loaded.add(_ShellCredentialEntry(deviceId: id, cloud: false));
      }
    } catch (_) {}

    final account = widget.app.accountService;
    if (account.isLoggedIn && account.currentLtoken.isNotEmpty) {
      final cloud = await account.listShellCredentials();
      if (cloud.ok && cloud.data != null) {
        for (final id in cloud.data!) {
          loaded.add(_ShellCredentialEntry(deviceId: id, cloud: true));
        }
      } else {
        status = appStrings.shellCloudLoadFailed;
      }
    }

    if (!mounted) return;
    setState(() {
      _entries
        ..clear()
        ..addAll(loaded);
      _selectedIndex = null;
      _loading = false;
      _statusMessage =
          status ?? (_entries.isEmpty ? context.l10n.shellNoCredentials : null);
    });
  }

  Future<void> _deleteSelected() async {
    final index = _selectedIndex;
    if (_deleting || index == null || index < 0 || index >= _entries.length) {
      return;
    }
    final entry = _entries[index];
    setState(() => _deleting = true);
    try {
      if (entry.cloud) {
        final res = await widget.app.accountService.deleteShellCredential(
          entry.deviceId,
        );
        if (!res.ok) {
          throw StateError(res.message);
        }
      } else {
        await ShellCredentialStore.instance.delete(entry.deviceId);
      }
      if (!mounted) return;
      setState(() {
        _entries.removeAt(index);
        _selectedIndex = null;
        _statusMessage = context.l10n.shellSelectedCredentialDeleted;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _statusMessage = context.l10n.shellCredentialDeleteFailed;
      });
    } finally {
      if (mounted) {
        setState(() => _deleting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final hasSelection =
        _selectedIndex != null &&
        _selectedIndex! >= 0 &&
        _selectedIndex! < _entries.length;
    final accent = OsmiumMacTheme.brand(context);

    return OsmiumSheet(
      title: l10n.shellCredentials,
      width: 420,
      actions: [
        OsmiumButton(
          destructive: true,
          onPressed: (!_loading && !_deleting && hasSelection)
              ? () => unawaited(_deleteSelected())
              : null,
          child: OsmiumText(l10n.shellDeleteSelectedCredential),
        ),
        OsmiumButton(
          secondary: true,
          onPressed: _deleting ? null : () => Navigator.of(context).pop(),
          child: OsmiumText(l10n.actionClose),
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          if (_statusMessage != null && _statusMessage!.isNotEmpty)
            OsmiumText(
              _statusMessage!,
              style: MacosTheme.of(context).typography.footnote.copyWith(
                color: OsmiumMacTheme.secondaryText(context),
              ),
            ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(child: ProgressCircle(radius: 10)),
            )
          else if (_entries.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: Container(
                decoration: BoxDecoration(
                  color: OsmiumMacTheme.cardFill(context),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: OsmiumMacTheme.cardStroke(context),
                  ),
                ),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _entries.length,
                  separatorBuilder: (_, _) => Container(
                    height: 1,
                    color: OsmiumMacTheme.divider(context),
                  ),
                  itemBuilder: (context, index) {
                    final entry = _entries[index];
                    final selected = _selectedIndex == index;
                    final scope = entry.cloud
                        ? l10n.shellCloudCredential
                        : l10n.shellLocalCredential;
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _deleting
                          ? null
                          : () => setState(() => _selectedIndex = index),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        color: selected
                            ? accent.withValues(alpha: 0.14)
                            : null,
                        child: Row(
                          children: [
                            Expanded(
                              child: OsmiumText(
                                '${DeviceIdentity.formatDeviceId(entry.deviceId)}  ($scope)',
                                style: MacosTheme.of(context).typography.body
                                    .copyWith(
                                      fontFeatures: OsmiumMacTheme.tabular,
                                    ),
                              ),
                            ),
                            if (selected)
                              Icon(
                                CupertinoIcons.checkmark,
                                size: 13,
                                color: accent,
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}

