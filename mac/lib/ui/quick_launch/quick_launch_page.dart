import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:macos_glass/macos_glass.dart'
    show GlassMenuItem, GlassSpinner, showGlassMenu;
import 'package:macos_ui/macos_ui.dart';

import 'steam_controls.dart';
import '../../core/strings.dart';
import '../theme/osmium_typography.dart';
import '../../core/constants/osmium_constants.dart';
import '../../core/models/account_models.dart';
import '../../core/models/device_identity.dart';
import '../../services/session/host_account_actions.dart';
import '../../services/session/remote_session_controller.dart';
import '../../state/app_controller.dart';
import '../shell/shell_scope.dart';
import '../theme/osmium_mac_theme.dart';
import '../widgets/osmium_card.dart';
import '../widgets/osmium_dialogs.dart';
import '../widgets/osmium_page.dart';

String get _errorTitle => appStrings.connectionFailed;
String get _selfDevicePrompt =>
    appStrings.thisAppIsLocatedOnTheCurrentComputer;

/// Windows `FormatQuickLaunchError`.
String _qlError(int code, String reason) {
  switch (reason.toUpperCase()) {
    case 'DIRECTORY_NOT_FOUND':
    case 'PATH_NOT_FOUND':
      return appStrings.remoteDirectoryMissing;
    case 'BINARY_NOT_FOUND':
    case 'NO_EXECUTABLE_IN_DIR':
    case 'NOT_VALID_EXE':
    case 'INVALID_EXECUTABLE':
      return appStrings.launchTargetNotFound;
    case 'PROCESS_EXITED_EARLY':
      return appStrings.launchExitedEarly;
    case 'FOREGROUND_TIMEOUT':
    case 'LAUNCH_TIMEOUT':
      return appStrings.launchWindowTimeout;
    case 'HOST_BUSY':
      return appStrings.targetSessionBusy;
    case 'ACCESS_DENIED':
      return appStrings.accessDeniedWhileReadingTheTargetFolder;
  }
  return switch (code) {
    OsmiumErrorCode.deviceOffline => appStrings.targetComputerIsCurrentlyOffline,
    OsmiumErrorCode.forbidden => appStrings.targetComputerDoesNotBelongToYourAccount,
    OsmiumErrorCode.quickLaunchDisabled => appStrings.quickLaunchIsDisabledOnTheTargetComputer,
    OsmiumErrorCode.remoteDisabled => appStrings.remoteControlDisabled,
    OsmiumErrorCode.concurrentOperation => appStrings.targetSessionBusy,
    OsmiumErrorCode.quickLaunchNotFound => appStrings.launchTargetNotFound,
    OsmiumErrorCode.quickLaunchLimitExceeded => appStrings.maximumQuickLaunchAppLimitReached100Apps,
    OsmiumErrorCode.selfConnect => _selfDevicePrompt,
    _ => appStrings.deviceOperationFailed,
  };
}

String _localId(AppController app) =>
    DeviceIdentity.normalizeDeviceId(app.identity.deviceId);

/// Windows `ResolveDeviceDisplayName`.
String _deviceName(AppController app, String deviceId, String fallback) {
  final id = DeviceIdentity.normalizeDeviceId(deviceId);
  if (id == _localId(app)) return app.identity.deviceName;
  final peer = app.findAccountDevice(id);
  if (peer != null && peer.displayName.trim().isNotEmpty) {
    return peer.displayName;
  }
  return fallback.trim().isNotEmpty
      ? fallback
      : DeviceIdentity.formatDeviceId(id);
}

typedef _Live = ({
  bool local,
  bool cached,
  bool online,
  bool allowQuickLaunch,
  bool allowRemote,
  bool busy,
});

/// Windows `GetLiveDeviceStatus`.
_Live _liveStatus(AppController app, QuickLaunchAppDto entry) {
  final id = DeviceIdentity.normalizeDeviceId(entry.deviceId);
  if (id == _localId(app)) {
    return (
      local: true,
      cached: true,
      online: true,
      allowQuickLaunch: app.settings.hostAllowQuickLaunch,
      allowRemote: true,
      busy: app.host.streaming,
    );
  }
  final peer = app.findAccountDevice(id);
  if (peer != null) {
    return (
      local: false,
      cached: true,
      online: peer.isOnline,
      allowQuickLaunch: peer.allowQuickLaunch,
      allowRemote: peer.allowRemote,
      busy: peer.isBeingControlled,
    );
  }
  final cached = app.accountDevices.isEmpty && entry.deviceCached;
  return (
    local: false,
    cached: cached,
    online: cached && entry.deviceOnline,
    allowQuickLaunch: cached && entry.allowQuickLaunch,
    allowRemote: cached && entry.allowRemote,
    busy: false,
  );
}

TextStyle _text(BuildContext context, double size, {FontWeight? weight}) =>
    MacosTheme.of(context).typography.body
        .copyWith(fontSize: size, fontWeight: weight);

Widget _divider(BuildContext context) =>
    Container(height: 1, color: OsmiumMacTheme.divider(context));

/// Mirrors the Windows QuickLaunchPage: header actions (in the toolbar), the
/// host-permission banner, then the icon grid or its empty / loading states.
/// "Add" swaps the page for the three-step wizard, as on Windows.
class QuickLaunchPage extends ConsumerStatefulWidget {
  const QuickLaunchPage({super.key});

  @override
  ConsumerState<QuickLaunchPage> createState() => _QuickLaunchPageState();
}

class _QuickLaunchPageState extends ConsumerState<QuickLaunchPage> {
  String _filter = '';
  bool _wizard = false;
  bool _launching = false;
  bool _refreshing = false;

  Future<void> _refresh(AppController app) async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await app.refreshAccountDevices(silent: true);
      await app.refreshQuickLaunchApps();
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  void _closeWizard(AppController app, bool added) {
    setState(() => _wizard = false);
    if (added) unawaited(app.refreshQuickLaunchApps());
  }

  Future<void> _launch(AppController app, QuickLaunchAppDto entry) async {
    if (_launching || !app.isLoggedIn) return;
    if (DeviceIdentity.normalizeDeviceId(entry.deviceId) == _localId(app)) {
      await _launchLocal(app, entry);
      return;
    }
    final peer = app.findAccountDevice(entry.deviceId);
    setState(() => _launching = true);
    try {
      if (steamId(entry.exePath) != null) {
        final selected = await chooseSteamAction(context, app, entry);
        if (!mounted || selected == null) return;
        entry = selected;
      }
      await ShellScope.of(context).openSession(
        SessionConnectRequest(
          targetDeviceId: entry.deviceId,
          targetDeviceName: peer?.displayName ?? entry.deviceName,
          sameAccount: true,
          viewOnly: peer?.requiresViewOnly ?? false,
          quickLaunch: entry,
        ),
      );
    } finally {
      if (mounted) setState(() => _launching = false);
    }
  }

  Future<void> _launchLocal(AppController app, QuickLaunchAppDto entry) async {
    if (!await showOsmiumConfirm(
      context,
      title: entry.name,
      message: _selfDevicePrompt,
      confirmLabel: appStrings.launchLocally,
    )) {
      return;
    }
    final pid = await app.platformBridge.launchApplication(entry.exePath);
    if (pid == null && mounted) {
      await showOsmiumAlert(
        context,
        title: _errorTitle,
        message: _qlError(OsmiumErrorCode.quickLaunchNotFound, ''),
        okLabel: appStrings.actionConfirm,
      );
    }
  }

  Future<void> _delete(AppController app, QuickLaunchAppDto entry) async {
    if (!await showOsmiumConfirm(
      context,
      title: appStrings.removeQuickLaunchApp,
      message: appStrings.removeQuickLaunchPrompt(entry.name),
      confirmLabel: appStrings.actionDelete,
      destructive: true,
    )) {
      return;
    }
    final res = await app.accountService.deleteQuickLaunchApp(entry.id);
    if (res.ok) {
      await app.refreshQuickLaunchApps();
    } else if (mounted) {
      await showOsmiumAlert(
        context,
        title: _errorTitle,
        message: _qlError(res.code, ''),
        okLabel: appStrings.actionConfirm,
      );
    }
  }

  Future<void> _menu(
    AppController app,
    QuickLaunchAppDto entry,
    bool local,
    Offset at,
  ) async {
    final picked = await showGlassMenu<int>(
      context,
      anchor: Rect.fromLTWH(at.dx, at.dy, 0, 0),
      minWidth: 168,
      items: [
        GlassMenuItem(
          value: 0,
          label: local ? appStrings.launchLocally : appStrings.launchRemoteControl,
          enabled: !_launching,
        ),
        GlassMenuItem(value: 1, label: appStrings.actionDelete),
      ],
    );
    if (!mounted || picked == null) return;
    if (picked.value == 0) {
      await _launch(app, entry);
    } else {
      await _delete(app, entry);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appControllerProvider);
    if (!app.isLoggedIn) _wizard = false;
    if (_wizard) {
      return OsmiumPage(
        key: const ValueKey('ql-wizard'),
        title: context.l10n.addQuickLaunchApp,
        children: [
          _AddWizard(app: app, onClose: (added) => _closeWizard(app, added)),
        ],
      );
    }

    final loggedIn = app.isLoggedIn;
    final localId = _localId(app);
    final filters = <String, String>{'': context.l10n.allComputers};
    for (final a in app.quickLaunchApps) {
      final id = DeviceIdentity.normalizeDeviceId(a.deviceId);
      if (id.isEmpty || filters.containsKey(id)) continue;
      final name = _deviceName(app, id, a.deviceName);
      filters[id] = id == localId ? context.l10n.thisDeviceLabel(name) : name;
    }
    final filter = filters.containsKey(_filter) ? _filter : '';
    final apps = filter.isEmpty
        ? app.quickLaunchApps
        : app.quickLaunchApps
              .where(
                (a) => DeviceIdentity.normalizeDeviceId(a.deviceId) == filter,
              )
              .toList();

    final header = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IntrinsicWidth(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 148, maxWidth: 176),
            child: OsmiumDropdown<String>(
              value: filter,
              options: filters,
              onChanged: loggedIn ? (v) => setState(() => _filter = v) : null,
            ),
          ),
        ),
        const SizedBox(width: 8),
        OsmiumButton(
          secondary: true,
          onPressed: loggedIn && !_refreshing && !app.refreshingQuickLaunch
              ? () => _refresh(app)
              : null,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(CupertinoIcons.arrow_clockwise, size: 13),
              SizedBox(width: 6),
              OsmiumText(context.l10n.refresh),
            ],
          ),
        ),
        const SizedBox(width: 8),
        OsmiumButton(
          onPressed: loggedIn ? () => setState(() => _wizard = true) : null,
          child: OsmiumText(context.l10n.addApp),
        ),
      ],
    );

    final Widget content;
    if (!loggedIn) {
      content = Center(
        child: EmptyState(
          icon: CupertinoIcons.person_crop_circle,
          title: context.l10n.signInRequired,
          action: OsmiumButton(
            controlSize: ControlSize.large,
            child: OsmiumText(context.l10n.signIn),
            onPressed: () =>
                ShellScope.of(context).navigate(ShellDestination.account),
          ),
        ),
      );
    } else if (app.refreshingQuickLaunch && app.quickLaunchApps.isEmpty) {
      content = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const GlassSpinner(radius: 13),
            const SizedBox(height: 10),
            OsmiumText(
              context.l10n.loadingApps,
              style: _text(
                context,
                12.5,
              ).copyWith(color: OsmiumMacTheme.secondaryText(context)),
            ),
          ],
        ),
      );
    } else if (apps.isEmpty) {
      content = Center(
        child: EmptyState(
          icon: CupertinoIcons.square_grid_2x2,
          title: context.l10n.noAppsAddedYet,
          action: OsmiumButton(
            controlSize: ControlSize.large,
            onPressed: () => setState(() => _wizard = true),
            child: OsmiumText(context.l10n.addApp),
          ),
        ),
      );
    } else {
      content = SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(2, 6, 2, 20),
        child: Wrap(
          spacing: 14,
          runSpacing: 18,
          children: [
            for (final entry in apps)
              _AppTile(
                entry: entry,
                status: _liveStatus(app, entry),
                deviceLabel:
                    DeviceIdentity.normalizeDeviceId(entry.deviceId) == localId
                    ? context.l10n.local
                    : _deviceName(app, entry.deviceId, entry.deviceName),
                onTap: _launching ? null : () => _launch(app, entry),
                onMenu: (at, local) => _menu(app, entry, local, at),
              ),
          ],
        ),
      );
    }

    return OsmiumPage(
      key: const ValueKey('ql-main'),
      title: context.l10n.quickLaunch,
      actions: [header],
      body: Padding(
        padding: OsmiumMacTheme.pagePadding.copyWith(bottom: 0),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: OsmiumMacTheme.pageMaxWidth,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingsGroup(
                  children: [
                    SwitchRow(
                      title: context.l10n.allowQuickLaunch,
                      value: app.settings.hostAllowQuickLaunch,
                      onChanged: app.host.streaming
                          ? null
                          : (v) => app.updateSettings(
                              app.settings.copyWith(hostAllowQuickLaunch: v),
                            ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Expanded(child: content),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

final _iconBytes = <String, Uint8List?>{};

Uint8List? _decodeIcon(String? data) {
  if (data == null || data.isEmpty || data.length > 300000) return null;
  return _iconBytes.putIfAbsent(data, () {
    if (_iconBytes.length > 200) _iconBytes.clear();
    try {
      final uri = Uri.tryParse(data)?.data;
      if (uri == null || !uri.mimeType.startsWith('image/')) return null;
      return uri.contentAsBytes();
    } on FormatException {
      return null;
    }
  });
}

const _grayscale = ColorFilter.matrix([
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0, //
  0, 0, 0, 1, 0,
]);

/// App icon inside the Windows rounded tile box, with the fallback glyph.
class _IconBox extends StatelessWidget {
  const _IconBox({
    required this.data,
    required this.box,
    required this.image,
    required this.radius,
    required this.fallbackSize,
    this.gray = false,
  });

  final String? data;
  final double box;
  final double image;
  final double radius;
  final double fallbackSize;
  final bool gray;

  @override
  Widget build(BuildContext context) {
    final dark = OsmiumMacTheme.isDark(context);
    final bytes = _decodeIcon(data);
    final fallback = Opacity(
      opacity: gray ? 0.85 : 0.72,
      child: MacosIcon(CupertinoIcons.macwindow, size: fallbackSize),
    );
    Widget child = bytes == null
        ? fallback
        : Image.memory(
            bytes,
            width: image,
            height: image,
            filterQuality: FilterQuality.high,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => fallback,
          );
    if (gray && bytes != null) {
      child = ColorFiltered(colorFilter: _grayscale, child: child);
    }
    return Container(
      width: box,
      height: box,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF2B2B2E) : const Color(0xFFFFFFFF),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: dark ? const Color(0x28FFFFFF) : const Color(0x18000000),
        ),
      ),
      child: child,
    );
  }
}

/// Windows `BuildAppIconTile`: 108-wide button, 68 icon with status dot,
/// two-line name and device label; right-click for the launch/delete menu.
class _AppTile extends StatefulWidget {
  const _AppTile({
    required this.entry,
    required this.status,
    required this.deviceLabel,
    required this.onTap,
    required this.onMenu,
  });

  final QuickLaunchAppDto entry;
  final _Live status;
  final String deviceLabel;
  final VoidCallback? onTap;
  final void Function(Offset at, bool local) onMenu;

  @override
  State<_AppTile> createState() => _AppTileState();
}

class _AppTileState extends State<_AppTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.status;
    final dark = OsmiumMacTheme.isDark(context);
    final cacheLost = !s.online && !s.cached;
    final ready =
        s.online &&
        s.allowQuickLaunch &&
        (s.local || (s.allowRemote && !s.busy));
    final dot = !s.online || !s.allowQuickLaunch
        ? const Color(0xFF8E8E93)
        : s.busy
        ? const Color(0xFFF59E0B)
        : const Color(0xFF22C55E);

    final stack = SizedBox(
      width: 96,
      child: Column(
        children: [
          SizedBox(
            width: 68,
            height: 68,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                _IconBox(
                  data: widget.entry.iconData,
                  box: 68,
                  image: steamId(widget.entry.exePath) == null ? 46 : 36,
                  radius: 18,
                  fallbackSize: 28,
                  gray: cacheLost,
                ),
                Positioned(
                  right: -2,
                  bottom: -2,
                  child: Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: dot,
                      shape: BoxShape.circle,
                      border: Border.all(
                        width: 2,
                        color: dark
                            ? const Color(0xFF202022)
                            : const Color(0xFFF6F6F8),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 92),
            child: OsmiumText(
              widget.entry.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: _text(context, 12.5, weight: FontWeight.w500),
            ),
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 92),
            child: Opacity(
              opacity: 0.62,
              child: OsmiumText(
                widget.deviceLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: _text(context, 10.5),
              ),
            ),
          ),
        ],
      ),
    );

    final tile = AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      width: 108,
      padding: const EdgeInsets.fromLTRB(6, 8, 6, 8),
      decoration: BoxDecoration(
        color: _hover && widget.onTap != null
            ? (dark ? const Color(0x0FFFFFFF) : const Color(0x0A000000))
            : const Color(0x00000000),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Opacity(opacity: cacheLost || ready ? 1 : 0.68, child: stack),
    );

    return MacosTooltip(
      message:
          '${widget.entry.name}\n${widget.deviceLabel}\n${widget.entry.exePath}',
      child: MouseRegion(
        cursor: widget.onTap == null
            ? MouseCursor.defer
            : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onSecondaryTapUp: (d) => widget.onMenu(d.globalPosition, s.local),
          child: tile,
        ),
      ),
    );
  }
}

class _BrowseItem {
  const _BrowseItem(this.name, this.path, {required this.directory});
  final String name;
  final String path;
  final bool directory;
}

/// Windows AddWizardView: stepper card, error bar, then one card holding the
/// current step and the Back / Next footer.
class _AddWizard extends StatefulWidget {
  const _AddWizard({required this.app, required this.onClose});

  final AppController app;
  final void Function(bool added) onClose;

  @override
  State<_AddWizard> createState() => _AddWizardState();
}

class _AddWizardState extends State<_AddWizard> {
  final _path = TextEditingController();
  final _name = TextEditingController();
  final _scroll = ScrollController();
  int _step = 0;
  bool _busy = false;
  String? _error;
  String _host = '';
  String _hostName = '';
  bool _windows = false;
  String _parent = '';
  List<_BrowseItem> _items = const [];
  bool _candidates = false;
  QuickLaunchValidateResult? _selection;

  @override
  void dispose() {
    _path.dispose();
    _name.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool get _self => _host == _localId(widget.app);

  List<AccountDeviceDto> get _hosts => [
    if (widget.app.settings.hostAllowQuickLaunch)
      AccountDeviceDto(
        deviceId: _localId(widget.app),
        deviceName: appStrings.localDeviceLabel(widget.app.identity.deviceName),
        osVersion: 'macOS',
        isOnline: true,
        allowQuickLaunch: true,
      ),
    ...widget.app.accountDevices.where(
      (d) =>
          DeviceIdentity.normalizeDeviceId(d.deviceId) !=
              _localId(widget.app) &&
          d.isComputerDevice &&
          d.isOnline &&
          d.allowQuickLaunch,
    ),
  ];

  Future<T> _ask<T>(
    Stream<T> stream,
    bool Function(String) send,
    bool Function(T, String) matches,
  ) async {
    final id = DeviceIdentity.generateDeviceSecret();
    final response = Completer<T>();
    final sub = stream.listen((value) {
      if (!response.isCompleted && matches(value, id)) response.complete(value);
    });
    try {
      if (!send(id)) throw StateError(appStrings.signalingServerDisconnected);
      return await response.future.timeout(const Duration(seconds: 12));
    } finally {
      await sub.cancel();
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on TimeoutException {
      if (mounted) _error = appStrings.hostTimedOut;
    } on StateError catch (e) {
      if (mounted) _error = e.message;
    } on FileSystemException {
      if (mounted) _error = appStrings.cannotReadFolder;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _selectHost(AccountDeviceDto host) {
    if (_busy) return;
    setState(() {
      _host = DeviceIdentity.normalizeDeviceId(host.deviceId);
      _hostName = host.displayName;
      _windows = host.osVersion.toLowerCase().contains('windows');
      _parent = '';
      _items = const [];
      _candidates = false;
      _selection = null;
      _path.clear();
      _error = null;
      _step = 1;
    });
    unawaited(_browse(''));
  }

  bool _matches(String requestId, String hostId, String id) =>
      requestId == id && DeviceIdentity.normalizeDeviceId(hostId) == _host;

  Future<void> _browse(String path) => _run(() async {
    final sig = widget.app.signaling;
    final result = _self
        ? QuickLaunchBrowseResult.fromJson(
            await HostAccountActions.browse(path),
          )
        : await _ask(
            sig.quickLaunchBrowseResponseStream,
            (id) => sig.sendQuickLaunchBrowseRequest(
              requestId: id,
              targetDeviceId: _host,
              path: path,
            ),
            (res, id) => _matches(res.requestId, res.hostDeviceId, id),
          );
    if (!mounted) return;
    if (!result.ok) throw StateError(_qlError(result.code, result.reason));
    _path.text = result.currentPath;
    _parent = result.parentPath;
    _candidates = false;
    _items = [
      for (final d in result.directories)
        _BrowseItem(d.name, d.path, directory: true),
      for (final f in result.executables)
        _BrowseItem(f.name, f.path, directory: false),
    ];
  });

  Future<void> _validate(String path) async {
    if (path.trim().isEmpty) {
      setState(() => _error = appStrings.chooseAppOrFolder);
      return;
    }
    await _run(() async {
      final sig = widget.app.signaling;
      final result = _self
          ? QuickLaunchValidateResult.fromJson(
              await HostAccountActions.validate(path.trim()),
            )
          : await _ask(
              sig.quickLaunchValidateResponseStream,
              (id) => sig.sendQuickLaunchValidateRequest(
                requestId: id,
                targetDeviceId: _host,
                path: path.trim(),
              ),
              (res, id) => _matches(res.requestId, res.hostDeviceId, id),
            );
      if (!mounted) return;
      if (!result.ok && !result.needsExeSelection) {
        throw StateError(_qlError(result.code, result.reason));
      }
      if (result.needsExeSelection && result.candidates.isNotEmpty) {
        _candidates = true;
        _items = [
          for (final c in result.candidates)
            _BrowseItem(c.name, c.path, directory: false),
        ];
        return;
      }
      if (result.resolvedExePath.isEmpty) {
        throw StateError(_qlError(result.code, result.reason));
      }
      _candidates = false;
      _selection = result;
      final file = result.resolvedExePath.split(RegExp(r'[\\/]')).last;
      final dot = file.lastIndexOf('.');
      final suggested = result.suggestedName.trim();
      _name.text =
          (suggested.isNotEmpty
                  ? suggested
                  : (dot > 0 ? file.substring(0, dot) : file))
              .characters
              .take(_nameLimit)
              .toString();
      _step = 2;
    });
  }

  void _open() {
    final raw = _path.text.trim();
    final lower = raw.toLowerCase();
    if (lower.endsWith('.exe') || lower.endsWith('.app')) {
      unawaited(_validate(raw));
    } else {
      unawaited(_browse(raw));
    }
  }

  static const _nameLimit = 80;

  bool get _canAdd {
    final name = _name.text.trim().characters;
    return !_busy &&
        _selection != null &&
        name.isNotEmpty &&
        name.length <= _nameLimit;
  }

  Future<void> _add() async {
    if (!_canAdd) return;
    await _run(() async {
      final result = await widget.app.accountService.addQuickLaunchApp(
        deviceId: _host,
        name: _name.text.trim(),
        exePath: _selection!.resolvedExePath,
        iconData: _selection!.iconData,
      );
      if (!mounted) return;
      if (!result.ok) throw StateError(_qlError(result.code, ''));
      widget.onClose(true);
    });
  }

  void _back() {
    if (_busy) return;
    if (_step == 0) {
      widget.onClose(false);
      return;
    }
    setState(() {
      _error = null;
      _step--;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Stepper(step: _step),
        if (_error != null) ...[
          const SizedBox(height: 10),
          _ErrorBar(
            message: _error!,
            onClose: () => setState(() => _error = null),
          ),
        ],
        const SizedBox(height: 10),
        OsmiumCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              switch (_step) {
                0 => _selectHostStep(context),
                1 => _selectPathStep(context),
                _ => _confirmStep(context),
              },
              _divider(context),
              _footer(context),
            ],
          ),
        ),
      ],
    );
  }

  Widget _selectHostStep(BuildContext context) {
    final hosts = _hosts;
    if (hosts.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: OsmiumText(
          context.l10n.quickLaunchNoDevices,
          style: _text(
            context,
            13,
          ).copyWith(color: OsmiumMacTheme.secondaryText(context)),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < hosts.length; i++) ...[
          if (i > 0) _divider(context),
          SettingsRow(
            icon: CupertinoIcons.desktopcomputer,
            title: hosts[i].displayName,
            caption: DeviceIdentity.formatDeviceId(hosts[i].deviceId),
            trailing: Icon(
              CupertinoIcons.chevron_right,
              size: 13,
              color: OsmiumMacTheme.secondaryText(context),
            ),
            onTap: _busy ? null : () => _selectHost(hosts[i]),
          ),
        ],
      ],
    );
  }

  Future<void> _steam() async {
    final client = steamControls(context, widget.app);
    final game = await openSteamLibrary(
      context,
      client,
      (id: _host, name: _hostName),
      addedSteamIds(widget.app, _host),
    );
    if (!mounted || game == null || !client.active) return;
    setState(() {
      _error = null;
      _selection = QuickLaunchValidateResult(
        ok: true,
        resolvedExePath: game.shortcut,
        suggestedName: game.name,
        iconData: game.icon,
      );
      _name.text = game.name.characters.take(_nameLimit).toString();
      _step = 2;
    });
  }

  Widget _selectPathStep(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: OsmiumText(
                  _hostName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _text(context, 13, weight: FontWeight.w600),
                ),
              ),
              if (_windows) ...[
                OsmiumButton(
                  secondary: true,
                  onPressed: _steam,
                  child: OsmiumText(context.l10n.steamLibrary),
                ),
                const SizedBox(width: 6),
              ],
              OsmiumButton(
                secondary: true,
                onPressed: _busy ? null : () => _browse(''),
                child: OsmiumText(context.l10n.drives),
              ),
              const SizedBox(width: 6),
              OsmiumButton(
                secondary: true,
                onPressed: _busy || _path.text.isEmpty
                    ? null
                    : () => _browse(_parent),
                child: OsmiumText(context.l10n.up),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OsmiumField(
                  controller: _path,
                  placeholder: context.l10n.enterAFolderOrApplicationPathExeApp,
                  enabled: !_busy,
                  inputFormatters: [LengthLimitingTextInputFormatter(520)],
                  onSubmitted: (_) => _open(),
                ),
              ),
              const SizedBox(width: 8),
              OsmiumButton(
                controlSize: ControlSize.large,
                secondary: true,
                onPressed: _busy ? null : _open,
                child: OsmiumText(context.l10n.open),
              ),
            ],
          ),
          if (_candidates) ...[
            const SizedBox(height: 10),
            OsmiumText(
              context.l10n.pickExecutable,
              style: _text(
                context,
                12.5,
                weight: FontWeight.w600,
              ).copyWith(color: OsmiumMacTheme.secondaryText(context)),
            ),
          ],
          const SizedBox(height: 10),
          Container(
            height: 260,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: OsmiumMacTheme.cardStroke(context)),
            ),
            child: Stack(
              children: [
                Opacity(
                  opacity: _busy ? 0.45 : 1,
                  child: ListView.builder(
                    controller: _scroll,
                    itemCount: _items.length,
                    itemBuilder: (context, i) {
                      final item = _items[i];
                      return _BrowserRow(
                        item: item,
                        onTap: _busy
                            ? null
                            : () {
                                if (item.directory) {
                                  _browse(item.path);
                                } else {
                                  _path.text = item.path;
                                  _validate(item.path);
                                }
                              },
                      );
                    },
                  ),
                ),
                if (_busy) const Center(child: GlassSpinner(radius: 11)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _confirmStep(BuildContext context) {
    final selection = _selection;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
          child: Row(
            children: [
              _IconBox(
                data: selection?.iconData,
                box: 60,
                image: 44,
                radius: 16,
                fallbackSize: 26,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    OsmiumText(
                      _hostName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _text(context, 13.5, weight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    OsmiumText(
                      selection?.resolvedExePath ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _text(
                        context,
                        12,
                      ).copyWith(color: OsmiumMacTheme.secondaryText(context)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        _divider(context),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          child: Row(
            children: [
              Expanded(
                child: OsmiumText(
                  context.l10n.displayName,
                  style: _text(context, 14, weight: FontWeight.w500),
                ),
              ),
              SizedBox(
                width: 280,
                child: OsmiumField(
                  controller: _name,
                  autofocus: true,
                  enabled: !_busy,
                  inputFormatters: [
                    LengthLimitingTextInputFormatter(_nameLimit),
                  ],
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _add(),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _footer(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          OsmiumButton(
            secondary: true,
            onPressed: _busy ? null : _back,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(CupertinoIcons.chevron_left, size: 11),
                SizedBox(width: 6),
                OsmiumText(context.l10n.back),
              ],
            ),
          ),
          const Spacer(),
          if (_busy) ...[
            const GlassSpinner(radius: 9),
            const SizedBox(width: 8),
          ],
          if (_step > 0)
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 124),
              child: OsmiumButton(
                onPressed: _step == 1
                    ? (_busy ? null : () => _validate(_path.text))
                    : (_canAdd ? _add : null),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    OsmiumText(_step == 1 ? context.l10n.continueLabel : context.l10n.confirm),
                    if (_step == 1) ...const [
                      SizedBox(width: 6),
                      Icon(CupertinoIcons.chevron_right, size: 11),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Windows WizardStepperCard: three numbered badges joined by connectors,
/// "n / 3" on the right.
class _Stepper extends StatelessWidget {
  const _Stepper({required this.step});

  final int step;

  static List<String> get _labels => [appStrings.selectPc, appStrings.chooseFolder, appStrings.confirm];

  @override
  Widget build(BuildContext context) {
    final dark = OsmiumMacTheme.isDark(context);
    final accent = MacosTheme.of(context).primaryColor;
    final onAccent = dark ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
    final secondary = OsmiumMacTheme.secondaryText(context);
    final primary = MacosTheme.of(context).typography.body.color;
    final subtle = dark ? const Color(0x1FFFFFFF) : const Color(0x14000000);

    Widget node(int i) {
      final done = step > i;
      final active = step == i;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: done || active ? accent : subtle,
              shape: BoxShape.circle,
            ),
            child: done
                ? Icon(CupertinoIcons.checkmark, size: 11, color: onAccent)
                : OsmiumText(
                    '${i + 1}',
                    style: _text(
                      context,
                      12,
                      weight: FontWeight.w600,
                    ).copyWith(color: active ? onAccent : secondary),
                  ),
          ),
          const SizedBox(width: 8),
          OsmiumText(
            _labels[i],
            style: _text(
              context,
              13,
              weight: active ? FontWeight.w600 : FontWeight.w400,
            ).copyWith(color: done || active ? primary : secondary),
          ),
        ],
      );
    }

    return OsmiumCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          for (var i = 0; i < 3; i++) ...[
            if (i > 0)
              Container(
                width: 28,
                height: 2,
                margin: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: step >= i ? accent : OsmiumMacTheme.divider(context),
                  borderRadius: BorderRadius.circular(1),
                ),
              ),
            node(i),
          ],
          const Spacer(),
          OsmiumText(
            '${step + 1} / 3',
            style: _text(
              context,
              12,
            ).copyWith(color: secondary, fontFeatures: OsmiumMacTheme.tabular),
          ),
        ],
      ),
    );
  }
}

/// Windows error InfoBar (closable).
class _ErrorBar extends StatelessWidget {
  const _ErrorBar({required this.message, required this.onClose});

  final String message;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    const red = OsmiumMacTheme.danger;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: red.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: red.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          const Icon(CupertinoIcons.xmark_circle_fill, size: 16, color: red),
          const SizedBox(width: 10),
          Expanded(child: OsmiumText(message, style: _text(context, 13))),
          MacosIconButton(
            icon: MacosIcon(
              CupertinoIcons.xmark,
              size: 12,
              color: OsmiumMacTheme.secondaryText(context),
            ),
            backgroundColor: const Color(0x00000000),
            onPressed: onClose,
          ),
        ],
      ),
    );
  }
}

class _BrowserRow extends StatefulWidget {
  const _BrowserRow({required this.item, required this.onTap});

  final _BrowseItem item;
  final VoidCallback? onTap;

  @override
  State<_BrowserRow> createState() => _BrowserRowState();
}

class _BrowserRowState extends State<_BrowserRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final drive =
        item.directory && item.path.length <= 3 && item.path.endsWith(':\\');
    final icon = drive
        ? const MacosIcon(CupertinoIcons.tray, size: 17)
        : item.directory
        ? const Icon(
            CupertinoIcons.folder_fill,
            size: 17,
            color: Color(0xFFE5A93C),
          )
        : const MacosIcon(CupertinoIcons.macwindow, size: 17);
    return MouseRegion(
      cursor: widget.onTap == null
          ? MouseCursor.defer
          : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
          decoration: BoxDecoration(
            color: _hover && widget.onTap != null
                ? OsmiumMacTheme.divider(context)
                : null,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: [
              icon,
              const SizedBox(width: 10),
              Expanded(
                child: OsmiumText(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _text(context, 13),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
