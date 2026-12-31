import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/account_models.dart';
import 'package:osmium_mobile/core/models/device_identity.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_text_field.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';

bool supportsQuickApp(AccountDeviceDto device) {
  final os = device.osVersion.toLowerCase();
  return device.isOnline &&
      device.allowQuickLaunch &&
      device.supportsRemoteHost &&
      (os.contains('windows') || os.startsWith('macos'));
}

Future<void> addQuickApp(
  BuildContext context,
  AppController app, {
  AccountDeviceDto? host,
}) async {
  final generation = app.accountGeneration;
  if (app.accountService.steamUserId == null) return;
  final devices = app.accountDevices
      .where(
        (item) =>
            supportsQuickApp(item) &&
            (host == null || host.deviceId == item.deviceId),
      )
      .toList();
  if (devices.isEmpty) {
    showMiuixToast(
      context,
      app.deviceListError ??
          (app.hasDeviceList
              ? context.l10n.quickAppNoDevices
              : context.l10n.loading),
    );
    return;
  }
  final selected = devices.length == 1
      ? devices.single
      : await showMiuixModalSheet<AccountDeviceDto>(
          context: context,
          title: context.l10n.quickAppPickDevice,
          builder: (ctx) => ListView.builder(
            shrinkWrap: true,
            itemCount: devices.length,
            itemBuilder: (_, index) {
              final device = devices[index];
              return MobileListTile(
                title: device.displayName,
                subtitle: device.deviceId,
                icon: Icons.desktop_windows_outlined,
                onTap: () => Navigator.pop(ctx, device),
              );
            },
          ),
        );
  if (!context.mounted ||
      selected == null ||
      generation != app.accountGeneration) {
    return;
  }
  final saved = await Navigator.of(context).push<bool>(
    MaterialPageRoute(builder: (_) => _AppBrowser(app, selected, generation)),
  );
  if (saved == true && context.mounted && generation == app.accountGeneration) {
    showMiuixToast(context, context.l10n.quickAppSaved);
  }
}

Future<void> removeQuickApp(
  BuildContext context,
  AppController app,
  QuickLaunchAppDto item,
) async {
  final generation = app.accountGeneration;
  final confirmed = await showMiuixConfirmDialog(
    context: context,
    title: context.l10n.quickAppRemoveTitle,
    message: [
      item.name,
      item.deviceName,
      context.l10n.quickAppRemoveNote,
    ].join('\n'),
    confirmLabel: context.l10n.actionDelete,
    destructive: true,
  );
  if (!confirmed ||
      generation != app.accountGeneration ||
      app.accountService.steamUserId == null ||
      !app.quickLaunchApps.any(
        (x) => x.id == item.id && x.deviceId == item.deviceId,
      )) {
    return;
  }
  final result = await app.accountService.deleteQuickLaunchApp(item.id);
  if (generation != app.accountGeneration) return;
  if (result.ok) await app.refreshQuickLaunchApps();
  if (context.mounted && generation == app.accountGeneration) {
    showMiuixToast(
      context,
      result.ok
          ? context.l10n.quickAppRemoved
          : context.l10n.quickAppDeleteError,
    );
  }
}

class _AppBrowser extends StatefulWidget {
  const _AppBrowser(this.app, this.target, this.generation);
  final AppController app;
  final AccountDeviceDto target;
  final int generation;

  @override
  State<_AppBrowser> createState() => _AppBrowserState();
}

class _AppBrowserState extends State<_AppBrowser> {
  final _path = TextEditingController();
  List<QuickLaunchBrowseEntry> _folders = const [], _files = const [];
  String _parent = '', _location = '';
  bool _busy = false, _candidates = false;
  String? _error;
  AppController get app => widget.app;
  String get id => DeviceIdentity.normalizeDeviceId(widget.target.deviceId);
  bool get _active =>
      mounted &&
      app.accountGeneration == widget.generation &&
      app.accountService.steamUserId != null &&
      app.findAccountDevice(id) != null;
  StreamSubscription<Object?>? _pending;
  void Function()? _abort;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _browse('');
    });
  }

  @override
  void dispose() {
    _abort?.call();
    _pending?.cancel();
    _path.dispose();
    super.dispose();
  }

  Future<T> _request<T>(
    Stream<T> events,
    bool Function(String id) send,
    bool Function(T result, String id) matches,
  ) async {
    final request = DeviceIdentity.generateDeviceSecret();
    final response = Completer<T>();
    final subscription = events.listen((result) {
      if (!response.isCompleted && matches(result, request)) {
        response.complete(result);
      }
    });
    _pending = subscription;
    _abort = () {
      if (!response.isCompleted) {
        response.completeError(const FormatException());
      }
    };
    try {
      if (!_active || !app.signaling.isAccountAuthenticated || !send(request)) {
        throw const FormatException();
      }
      return await response.future.timeout(const Duration(seconds: 14));
    } finally {
      _abort = null;
      _pending = null;
      await subscription.cancel();
    }
  }

  Future<void> _perform(Future<void> Function() task) async {
    if (!_active || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await task();
    } on TimeoutException {
      if (mounted && _active) {
        _error = context.l10n.connectionTimedOutMakeSureTheTargetDeviceIsOnlin;
      }
    } catch (_) {
      if (mounted && _active) _error = context.l10n.quickAppFailed;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _matches(String from, String received, String expected) =>
      received == expected && DeviceIdentity.normalizeDeviceId(from) == id;

  Future<void> _browse(String path) => _perform(() async {
    final result = await _request(
      app.signaling.quickLaunchBrowseResponseStream,
      (request) => app.signaling.sendQuickLaunchBrowseRequest(
        targetDeviceId: id,
        requestId: request,
        path: path,
      ),
      (res, request) => _matches(res.hostDeviceId, res.requestId, request),
    );
    if (!mounted || !_active) return;
    if (!result.ok) throw const FormatException();
    _candidates = false;
    _path.text = _location = result.currentPath;
    _parent = result.parentPath;
    _folders = result.directories;
    _files = result.executables;
  });

  Future<void> _pick(String path) => _perform(() async {
    final value = path.trim();
    if (value.isEmpty || value.length > 520) throw const FormatException();
    final result = await _request(
      app.signaling.quickLaunchValidateResponseStream,
      (request) => app.signaling.sendQuickLaunchValidateRequest(
        targetDeviceId: id,
        requestId: request,
        path: value,
      ),
      (res, request) => _matches(res.hostDeviceId, res.requestId, request),
    );
    if (!mounted || !_active) return;
    if (result.needsExeSelection && result.candidates.isNotEmpty) {
      _files = result.candidates;
      _folders = const [];
      _candidates = true;
      _path.text = result.directoryPath;
      return;
    }
    if (!result.ok ||
        result.resolvedExePath.isEmpty ||
        result.resolvedExePath.length > 520) {
      throw const FormatException();
    }
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final l = context.l10n;
    final name = await showMiuixInputDialog(
      context: context,
      title: l.quickAppLabel,
      summary: result.resolvedExePath,
      initialValue: result.suggestedName,
      validator: (value) => value.trim().isEmpty || value.trim().length > 80
          ? l.quickAppLabelLimit
          : null,
    );
    if (name == null || !_active) return;
    final saved = await app.accountService.addQuickLaunchApp(
      deviceId: id,
      name: name,
      exePath: result.resolvedExePath,
      iconData: result.iconData,
    );
    if (!mounted || !_active) return;
    if (!saved.ok) {
      _error = l.quickAppSaveFailed;
      return;
    }
    await app.refreshQuickLaunchApps();
    if (mounted && _active) Navigator.pop(context, true);
  });

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: OsmiumColors.pageBg(dark),
      body: Column(
        children: [
          MobileTopBar(
            title: l.quickAppBrowser,
            onBack: () => Navigator.pop(context),
          ),
          Expanded(
            child: SafeArea(
              top: false,
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                itemCount: 1 + _folders.length + _files.length,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        MobileCard(
                          child: MobileListTile(
                            title: widget.target.displayName,
                            subtitle: widget.target.deviceId,
                            icon: Icons.computer_rounded,
                            showChevron: false,
                          ),
                        ),
                        const SizedBox(height: 12),
                        OsmiumTextField(
                          controller: _path,
                          hintText: l.quickAppPath,
                          enabled: !_busy,
                          textInputAction: TextInputAction.done,
                          onSubmitted: _pick,
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            MobilePillButton(
                              label: l.quickAppRoot,
                              icon: Icons.home_outlined,
                              onTap: () => _browse(''),
                            ),
                            if (_location.isNotEmpty || _candidates)
                              MobilePillButton(
                                label: l.quickAppUp,
                                icon: Icons.arrow_upward_rounded,
                                onTap: () =>
                                    _browse(_candidates ? _location : _parent),
                              ),
                            MobilePillButton(
                              label: l.quickAppVerify,
                              active: true,
                              onTap: () => _pick(_path.text),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        if (_busy)
                          const MiuixLinearProgressIndicator(height: 3)
                        else if (_error != null ||
                            (_folders.isEmpty && _files.isEmpty))
                          Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(_error ?? l.quickAppNoFiles),
                          ),
                      ],
                    );
                  }
                  final isFolder = index <= _folders.length;
                  final entry = isFolder
                      ? _folders[index - 1]
                      : _files[index - 1 - _folders.length];
                  return MobileListTile(
                    title: entry.name,
                    enabled: !_busy,
                    icon: isFolder ? Icons.folder_outlined : Icons.apps_rounded,
                    onTap: () =>
                        isFolder ? _browse(entry.path) : _pick(entry.path),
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
