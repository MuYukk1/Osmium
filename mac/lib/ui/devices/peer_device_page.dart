import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:macos_ui/macos_ui.dart';

import '../../core/strings.dart';
import '../theme/osmium_typography.dart';
import '../../core/models/account_models.dart';
import '../../core/models/device_identity.dart';
import '../../services/session/remote_session_controller.dart';
import '../../services/signaling/signaling_client.dart' show PeerSessionResult;
import '../../state/app_controller.dart';
import '../shell/shell_scope.dart';
import '../theme/osmium_mac_theme.dart';
import '../widgets/osmium_card.dart';
import '../widgets/osmium_dialogs.dart';
import '../widgets/osmium_page.dart';
import 'device_hero.dart';
import 'device_annotations.dart';

/// Mirrors the Windows PeerDevicePage: header, active-session banner,
/// wallpaper hero with action dock, and the OS / IP / last-active strip.
class PeerDevicePage extends ConsumerStatefulWidget {
  const PeerDevicePage({super.key, required this.deviceId});

  final String deviceId;

  @override
  ConsumerState<PeerDevicePage> createState() => _PeerDevicePageState();
}

class _PeerDevicePageState extends ConsumerState<PeerDevicePage> {
  bool _applyingPeerAction = false;
  bool _invitingExtDisplay = false;
  bool _requestingRemoteUpdate = false;

  String get deviceId => widget.deviceId;

  bool _canDisconnect(AppController app, AccountDeviceDto device) =>
      app.isLoggedIn &&
      app.signaling.supportsPeerSessionActions &&
      device.isOnline &&
      device.isBeingControlled &&
      device.activeSessionId?.isNotEmpty == true &&
      device.controllerDeviceId?.isNotEmpty == true;

  bool _sameSession(AppController app, AccountDeviceDto device) {
    final current = app.findAccountDevice(deviceId);
    return current != null &&
        _canDisconnect(app, current) &&
        current.deviceId == device.deviceId &&
        current.activeSessionId == device.activeSessionId &&
        current.controllerDeviceId == device.controllerDeviceId &&
        current.controllerUserId == device.controllerUserId;
  }

  bool _canBlockController(AppController app, AccountDeviceDto device) {
    final account = app.account;
    final controllerId = device.controllerUserId;
    return _canDisconnect(app, device) &&
        device.isComputerDevice &&
        account != null &&
        !account.locked &&
        controllerId != null &&
        controllerId.isNotEmpty &&
        controllerId.toLowerCase() != account.userId.toLowerCase();
  }

  Future<void> _applyPeerAction(
    AppController app,
    AccountDeviceDto device, {
    required bool blacklist,
  }) async {
    final userId = app.account?.userId;
    if (_applyingPeerAction) return;
    _applyingPeerAction = true;
    try {
      final PeerSessionResult result;
      if (!_sameSession(app, device)) {
        result = PeerSessionResult.changed;
      } else if (blacklist && !_canBlockController(app, device)) {
        result = PeerSessionResult.failed;
      } else {
        result = await app.signaling.sendPeerSessionAction(
          device,
          blacklist: blacklist,
        );
      }
      if (app.account?.userId != userId) return;
      if (mounted && deviceId == device.deviceId) {
        final message = switch (result) {
          PeerSessionResult.applied => null,
          PeerSessionResult.changed => appStrings.sessionNoLongerActive,
          PeerSessionResult.failed => appStrings.refreshDevicesAfterFailure,
          PeerSessionResult.unconfirmed => appStrings.sessionResponseTimeout,
        };
        if (message != null) OsmiumToast.show(context, message);
      }
      await app.refreshAccountDevices();
    } finally {
      _applyingPeerAction = false;
    }
  }

  Future<void> _blockController(
    AppController app,
    AccountDeviceDto device,
  ) async {
    final userId = app.account?.userId;
    if (!_sameSession(app, device) || !_canBlockController(app, device)) return;
    final confirmed = await showOsmiumConfirm(
      context,
      title: appStrings.blockTheCurrentController,
      message: appStrings.disconnectAndBlockHint,
      confirmLabel: appStrings.block,
      destructive: true,
    );
    if (!confirmed ||
        !mounted ||
        deviceId != device.deviceId ||
        app.account?.userId != userId) {
      return;
    }

    await _applyPeerAction(app, device, blacklist: true);
  }

  Future<void> _inviteAsLocalExtendedDisplay(
    BuildContext context,
    AppController app,
    AccountDeviceDto device,
  ) async {
    if (_invitingExtDisplay) return;
    setState(() => _invitingExtDisplay = true);
    OsmiumToast.show(
      context,
      appStrings.displayInviteSent(device.displayName),
    );
    try {
      final res = await app.inviteDeviceAsExtendedDisplay(device);
      if (!context.mounted) return;
      if (res.ok) {
        if (res.code == 'ALREADY_CONNECTED') {
          OsmiumToast.show(context, appStrings.displayAlreadyConnectedLabel(device.displayName));
        } else {
          OsmiumToast.show(
            context,
            appStrings.displayInviteAccepted(device.displayName),
          );
        }
      } else {
        OsmiumToast.show(context, res.message);
      }
    } finally {
      if (mounted) setState(() => _invitingExtDisplay = false);
    }
  }

  Future<void> _power(
    BuildContext context,
    AppController app,
    AccountDeviceDto device,
    String action,
    String label,
  ) async {
    if (action != 'wake' &&
        !await showOsmiumConfirm(
          context,
          title: context.l10n.confirmTargetAction(label, device.displayName),
          confirmLabel: label,
          destructive: true,
        )) {
      return;
    }
    final res = await app.executeRemotePowerAction(device, action);
    if (context.mounted) {
      OsmiumToast.show(context, res.ok ? appStrings.remoteCommandSent(label) : res.message);
    }
  }

  Future<void> _remoteUpdate(AppController app, AccountDeviceDto device) async {
    final userId = app.account?.userId;
    if (_requestingRemoteUpdate || userId == null) return;
    setState(() => _requestingRemoteUpdate = true);
    try {
      final confirmed = await showOsmiumConfirm(
        context,
        title: appStrings.remoteUpdate,
        message: appStrings.remoteUpdatePrompt(device.displayName),
        confirmLabel: appStrings.update,
      );
      if (!mounted || !confirmed || app.account?.userId != userId) return;
      final status = await app.accountService.requestDeviceUpdate(
        device.deviceId,
        userId,
      );
      if (!mounted || app.account?.userId != userId) return;
      OsmiumToast.show(context, switch (status) {
        'started' => appStrings.remoteUpdateStarted,
        'current' => appStrings.remoteUpdateCurrent,
        'busy' => appStrings.remoteUpdateBusy,
        'unavailable' => appStrings.remoteUpdateUnavailable,
        'unconfirmed' => appStrings.remoteUpdateUnconfirmed,
        _ => appStrings.remoteUpdateFailed,
      });
    } finally {
      if (mounted) setState(() => _requestingRemoteUpdate = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appControllerProvider);
    final d = app.findAccountDevice(deviceId);
    if (d == null) {
      return OsmiumPage(
        title: context.l10n.device,
        children: [
          EmptyState(icon: CupertinoIcons.desktopcomputer, title: context.l10n.deviceRemoved),
        ],
      );
    }
    return ListenableBuilder(
      listenable: app.host,
      builder: (context, _) => _buildContent(context, app, d),
    );
  }

  Widget _buildContent(
    BuildContext context,
    AppController app,
    AccountDeviceDto d,
  ) {
    final hostStreaming = app.host.streaming;
    final canConnect = d.isOnline && d.allowRemote;
    final viewOnly = canConnect && !d.allowInput;
    final canInviteExtClient =
        app.isLoggedIn && AppController.canBeExtendedDisplayClient(d);
    final extDisplayActive = app.host.isDeviceExtendedDisplayActive(deviceId);
    final canConnectAsExtDisplay =
        app.isLoggedIn &&
        AppController.canBeExtendedDisplayHost(d) &&
        d.isOnline;
    final controlled = d.isBeingControlled;
    final viewingOnly = ShellScope.of(context).viewingOnly(d);
    final uid = app.account?.userId ?? '';
    final selfController =
        uid.isNotEmpty &&
        (d.controllerUserId ?? '').toLowerCase() == uid.toLowerCase();
    final supportsPower = d.isComputerDevice && d.allowRemotePower;
    final canPower = !hostStreaming && app.isLoggedIn;
    final canUpdate =
        d.isOnline &&
        d.supportsRemoteUpdate &&
        d.deviceId != app.identity.deviceId &&
        app.isLoggedIn &&
        app.account?.locked == false;

    void connect({required bool viewOnly, bool terminal = false}) {
      final current = app.findAccountDevice(d.deviceId);
      if (!mounted ||
          deviceId != d.deviceId ||
          current == null ||
          !current.isOnline ||
          !current.allowRemote ||
          (!viewOnly && !current.allowInput)) {
        return;
      }
      ShellScope.of(context).openSession(
        SessionConnectRequest(
          targetDeviceId: d.deviceId,
          targetDeviceName: current.displayName,
          sameAccount: true,
          viewOnly: viewOnly,
          openTerminal: terminal,
        ),
      );
    }

    final startViewing = canConnect ? () => connect(viewOnly: true) : null;
    final startRemoteControl = canConnect && d.allowInput
        ? () => connect(viewOnly: false)
        : null;

    Future<void> openFiles() => ShellScope.of(context).openSession(
      SessionConnectRequest(
        targetDeviceId: deviceId,
        targetDeviceName: d.displayName,
        targetOsVersion: d.osVersion,
        sameAccount: true,
        fileTransferOnly: true,
      ),
    );

    void connectAsExtendedDisplay() {
      final spec = RemoteSessionController.resolveNativeExtendedDisplaySpec();
      ShellScope.of(context).openSession(
        SessionConnectRequest(
          targetDeviceId: deviceId,
          targetDeviceName: d.displayName,
          sameAccount: true,
          extendedDisplay: true,
          extendedDisplayWidth: spec.width,
          extendedDisplayHeight: spec.height,
          extendedDisplayRefreshRate: spec.refreshRate,
        ),
      );
    }

    Future<void> rename() async {
      final name = await showOsmiumTextInput(
        context,
        title: appStrings.renameDevice,
        initial: d.displayName,
        maxLength: 32,
      );
      if (name == null || name.isEmpty) return;
      final ok = await app.renameRemoteDevice(deviceId, name);
      if (!ok && context.mounted) OsmiumToast.show(context, appStrings.renameFailed);
    }

    void copyId() => Clipboard.setData(
      ClipboardData(text: DeviceIdentity.formatDeviceId(deviceId)),
    );

    String? title;
    if (controlled && viewingOnly != true) {
      String pick(List<String?> names, String fallback) => names
          .map((n) => n?.trim() ?? '')
          .firstWhere((n) => n.isNotEmpty, orElse: () => fallback);
      final controllerId = d.controllerDeviceId ?? '';
      final who = selfController
          ? pick([
              app.findAccountDevice(controllerId)?.displayName,
              d.controllerDeviceName,
            ], DeviceIdentity.formatDeviceId(controllerId))
          : pick([d.controllerUserName, d.controllerDeviceName], context.l10n.remoteUser);
      final whom = selfController
          ? d.displayName
          : pick([d.hostDisplayName], d.displayName);
      title = context.l10n.controllerAndHost(who, whom);
    }

    return OsmiumPage(
      title: '',
      spacing: 18,
      children: [
        DeviceHeader(
          name: d.displayName,
          subtitle: DeviceIdentity.formatDeviceId(deviceId),
          online: d.isOnline,
          controlled: controlled,
          viewingOnly: viewingOnly,
          menu: [
            MacosPulldownMenuItem(
              title: viewOnly
                  ? MacosTooltip(
                      message: context.l10n.inputControlNotAllowed,
                      child: OsmiumText(context.l10n.remoteControl),
                    )
                  : OsmiumText(context.l10n.remoteControl),
              enabled: startRemoteControl != null,
              onTap: startRemoteControl,
            ),
            MacosPulldownMenuItem(
              title: OsmiumText(context.l10n.viewOnlyLabel),
              enabled: canConnect,
              onTap: startViewing,
            ),
            MacosPulldownMenuItem(
              title: OsmiumText(context.l10n.termTitle),
              enabled: canConnect && d.allowInput,
              onTap: canConnect && d.allowInput ? () => connect(viewOnly: false, terminal: true) : null,
            ),
            if (canConnectAsExtDisplay)
              MacosPulldownMenuItem(
                title: OsmiumText(context.l10n.useAsExtendedDisplay),
                onTap: connectAsExtendedDisplay,
              ),
            if (extDisplayActive || (canInviteExtClient && d.isOnline))
              MacosPulldownMenuItem(
                title: OsmiumText(
                  extDisplayActive ? context.l10n.disconnectDisplay : context.l10n.extendThisScreen,
                ),
                enabled:
                    extDisplayActive ||
                    (app.host.isVirtualDisplaySupported &&
                        !_invitingExtDisplay),
                onTap: extDisplayActive
                    ? () => app.host.disconnectExtendedDisplayByDevice(deviceId)
                    : () => _inviteAsLocalExtendedDisplay(context, app, d),
              ),
            if (canUpdate)
              MacosPulldownMenuItem(
                title: OsmiumText(context.l10n.remoteUpdate),
                enabled: !_requestingRemoteUpdate,
                onTap: () => _remoteUpdate(app, d),
              ),
            if (_canBlockController(app, d))
              MacosPulldownMenuItem(
                title: OsmiumText(context.l10n.blockController),
                onTap: () => _blockController(app, d),
              ),
            const MacosPulldownMenuDivider(),
            MacosPulldownMenuItem(
              title: OsmiumText(context.l10n.renameDevice),
              enabled: !hostStreaming,
              onTap: rename,
            ),
            MacosPulldownMenuItem(
              title: OsmiumText(context.l10n.editDeviceAnnotations),
              enabled: !hostStreaming && app.account?.locked == false,
              onTap: () => editDeviceAnnotations(context, app, d),
            ),
            MacosPulldownMenuItem(
              title: OsmiumText(context.l10n.copyDeviceId),
              onTap: copyId,
            ),
            MacosPulldownMenuItem(
              title: OsmiumText(context.l10n.refresh),
              onTap: app.refreshAccountDevices,
            ),
          ],
        ),
        if (title != null && d.isOnline && app.isLoggedIn)
          _PeerControlBanner(
            title: title,
            onDisconnect: _canDisconnect(app, d)
                ? () => _applyPeerAction(app, d, blacklist: false)
                : null,
          ),
        DeviceHero(
          wallpaper: app.wallpaperPathFor(deviceId),
          wallpaperAction: DockAction(
            CupertinoIcons.desktopcomputer,
            viewOnly ? context.l10n.startViewing : context.l10n.startRemoteControl,
            viewOnly ? startViewing : startRemoteControl,
          ),
          overlayTitle: title,
          overlaySince: d.sessionStartedAt > 0
              ? DateTime.fromMillisecondsSinceEpoch(d.sessionStartedAt)
              : null,
          actions: [
            if (app.isLoggedIn && d.isComputerDevice)
              DockAction(
                CupertinoIcons.folder,
                context.l10n.fileTransfer,
                d.isOnline ? openFiles : null,
              ),
            DockAction(CupertinoIcons.eye, context.l10n.viewOnlyLabel, startViewing),
            if (app.isLoggedIn && AppController.canBeExtendedDisplayHost(d))
              DockAction(
                CupertinoIcons.rectangle_on_rectangle,
                context.l10n.useAsExtendedDisplay,
                canConnectAsExtDisplay ? connectAsExtendedDisplay : null,
              ),
            if (extDisplayActive || canInviteExtClient)
              DockAction(
                extDisplayActive
                    ? CupertinoIcons.xmark_rectangle
                    : CupertinoIcons.plus_rectangle_on_rectangle,
                extDisplayActive
                    ? context.l10n.disconnectDisplay
                    : (_invitingExtDisplay ? context.l10n.inviting : context.l10n.extendThisScreen),
                extDisplayActive
                    ? () => app.host.disconnectExtendedDisplayByDevice(deviceId)
                    : (d.isOnline &&
                              app.host.isVirtualDisplaySupported &&
                              !_invitingExtDisplay
                          ? () => _inviteAsLocalExtendedDisplay(context, app, d)
                          : null),
              ),
            if (supportsPower && !d.isOnline)
              DockAction(
                CupertinoIcons.power,
                context.l10n.wakeUpWol,
                canPower && d.wolMacs.isNotEmpty
                    ? () => _power(context, app, d, 'wake', context.l10n.wakeUpWol)
                    : null,
              ),
            if (supportsPower && d.isOnline) ...[
              DockAction(
                CupertinoIcons.arrow_clockwise,
                context.l10n.powerRestart,
                canPower
                    ? () => _power(context, app, d, 'restart', context.l10n.powerRestart)
                    : null,
              ),
              DockAction(
                CupertinoIcons.power,
                context.l10n.shutDownLabel,
                canPower
                    ? () => _power(context, app, d, 'shutdown', context.l10n.shutDownLabel)
                    : null,
                danger: true,
              ),
            ],
          ],
          more: [
            MacosPulldownMenuItem(
              title: OsmiumText(context.l10n.renameDevice),
              enabled: !hostStreaming,
              onTap: rename,
            ),
            MacosPulldownMenuItem(
              title: OsmiumText(context.l10n.copyDeviceId),
              onTap: copyId,
            ),
            MacosPulldownMenuItem(
              title: OsmiumText(context.l10n.refresh),
              onTap: app.refreshAccountDevices,
            ),
            const MacosPulldownMenuDivider(),
            MacosPulldownMenuItem(
              title: OsmiumText(context.l10n.loggedInDevices),
              onTap: () =>
                  ShellScope.of(context).navigate(ShellDestination.account),
            ),
          ],
        ),
        if (d.note case final note? when note.isNotEmpty)
          OsmiumText(
            note,
            style: TextStyle(color: OsmiumMacTheme.secondaryText(context)),
          ),
        OsmiumCard(
          child: Row(
            children: [
              _Meta(context.l10n.operatingSystem, d.osVersion.isEmpty ? '-' : d.osVersion),
              _Meta(context.l10n.lastLoginIp, d.lastIp.isEmpty ? '-' : d.lastIp),
              _Meta(context.l10n.lastActiveTime, _formatTime(d.lastActiveAt)),
            ],
          ),
        ),
      ],
    );
  }
}

String _formatTime(int raw) {
  if (raw <= 0) return '-';
  // The server sends milliseconds; ISO strings are parsed to seconds.
  final t = DateTime.fromMillisecondsSinceEpoch(
    raw < 100000000000 ? raw * 1000 : raw,
  );
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} '
      '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

class _Meta extends StatelessWidget {
  const _Meta(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          OsmiumText(
            label,
            style: TextStyle(
              fontSize: 12,
              color: OsmiumMacTheme.secondaryText(context),
            ),
          ),
          OsmiumText(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
          ),
        ],
      ),
    );
  }
}

class _PeerControlBanner extends StatelessWidget {
  const _PeerControlBanner({required this.title, required this.onDisconnect});

  final String title;
  final VoidCallback? onDisconnect;

  @override
  Widget build(BuildContext context) => OsmiumCard(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    child: Row(
      spacing: 12,
      children: [
        Expanded(
          child: OsmiumText(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: MacosTheme.of(context).typography.headline,
          ),
        ),
        OsmiumButton(
          secondary: true,
          onPressed: onDisconnect,
          child: OsmiumText(context.l10n.disconnectRemoteControl),
        ),
      ],
    ),
  );
}
