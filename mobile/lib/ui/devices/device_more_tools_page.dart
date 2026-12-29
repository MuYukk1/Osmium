import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/account_models.dart';
import 'package:osmium_mobile/core/models/device_identity.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/ui/shared/app_background.dart';
import 'package:osmium_mobile/services/session/remote_session_controller.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/shared/extended_display_invite_dialog.dart';
import 'package:osmium_mobile/ui/shared/home_widgets.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';
import 'package:osmium_mobile/ui/shared/session_launcher.dart';

/// More Tools page opened from [DeviceDetailPage], presenting session modes,
/// remote power actions (Wake-on-LAN, Restart, Shut Down), and device
/// management in a clean grouped white card.
class DeviceMoreToolsPage extends ConsumerStatefulWidget {
  const DeviceMoreToolsPage({
    super.key,
    required this.deviceId,
    required this.onConnect,
  });

  final String deviceId;
  final SessionLauncher onConnect;

  @override
  ConsumerState<DeviceMoreToolsPage> createState() =>
      _DeviceMoreToolsPageState();
}

class _DeviceMoreToolsPageState extends ConsumerState<DeviceMoreToolsPage> {
  bool _busy = false;

  AccountDeviceDto? _resolveDevice(AppController app) {
    for (final d in app.accountDevices) {
      if (d.deviceId == widget.deviceId) return d;
    }
    return null;
  }

  Future<void> _showResult(String title, String message) async {
    if (!mounted) return;
    await showMiuixAlertDialog(
      context: context,
      title: title,
      message: message,
    );
  }

  Future<bool> _confirmDialog({
    required String title,
    required String body,
    required String confirmLabel,
    bool danger = false,
  }) {
    return showMiuixConfirmDialog(
      context: context,
      title: title,
      message: body,
      confirmLabel: confirmLabel,
      destructive: danger,
    );
  }

  Future<void> _executePowerAction(
    AccountDeviceDto device,
    String action,
  ) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await ref
          .read(appControllerProvider)
          .executeRemotePowerAction(device, action);
      if (!mounted) return;
      final title = action == 'wake'
          ? context.l10n.wake
          : (action == 'restart'
                ? context.l10n.restart2
                : context.l10n.shutDown2);
      await _showResult(
        result.ok ? title : context.l10n.failureTitle(title),
        result.message,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handlePowerTap(AccountDeviceDto device, String action) async {
    final app = ref.read(appControllerProvider);
    if (!app.isProfileComplete) {
      await _showResult(
        context.l10n.completeYourAccountSecurity,
        context.l10n.toProtectYourDevicesBindAnEmailAndSetASignInPass,
      );
      return;
    }
    if (!device.allowRemotePower) {
      await _showResult(
        context.l10n.remotePowerIsOff,
        context.l10n.remotePowerRequiredBody(device.displayName),
      );
      return;
    }
    if (action == 'wake' && device.wolMacs.isEmpty) {
      await _showResult(
        context.l10n.canTWakeTheDevice,
        context.l10n.wakeNoMacBody(device.displayName),
      );
      return;
    }
    if (action == 'wake') {
      OsmiumHaptics.confirm();
      await _executePowerAction(device, 'wake');
      return;
    }
    final ok = await _confirmDialog(
      title: action == 'restart'
          ? context.l10n.confirmRemoteRestart
          : context.l10n.confirmRemoteShutdown,
      body: action == 'restart'
          ? context.l10n.confirmRemoteRestartBody(device.displayName)
          : context.l10n.confirmRemoteShutdownBody(device.displayName),
      confirmLabel: action == 'restart'
          ? context.l10n.restartNow
          : context.l10n.shutDownNow,
      danger: true,
    );
    if (ok && mounted) {
      OsmiumHaptics.confirm();
      await _executePowerAction(device, action);
    }
  }

  Future<void> _handleRemoteUpdate(AccountDeviceDto device) async {
    if (_busy) return;
    final l10n = context.l10n;
    final ok = await _confirmDialog(
      title: l10n.remoteUpdate,
      body: l10n.confirmRemoteUpdateBody(device.displayName),
      confirmLabel: l10n.remoteUpdate,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      final app = ref.read(appControllerProvider);
      final status = await app.accountService.requestDeviceUpdate(
        device.deviceId,
      );
      if (!mounted) return;
      await _showResult(l10n.remoteUpdate, switch (status) {
        'started' => l10n.remoteUpdateStarted,
        'current' => l10n.remoteUpdateCurrent,
        'busy' => l10n.remoteUpdateBusy,
        'unavailable' => l10n.remoteUpdateUnavailable,
        'unconfirmed' => l10n.remoteUpdateUnconfirmed,
        _ => l10n.remoteUpdateFailed,
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _renameDevice(AccountDeviceDto device) async {
    final saved = await showMiuixInputDialog(
      context: context,
      title: context.l10n.renameDevice,
      initialValue: device.displayName,
      hintText: context.l10n.deviceName,
      confirmLabel: context.l10n.actionConfirm,
    );
    if (saved != null && saved.isNotEmpty && mounted) {
      await ref
          .read(appControllerProvider)
          .renameRemoteDevice(device.deviceId, saved);
    }
  }

  Future<void> _removeDevice(AccountDeviceDto device) async {
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final ok = await _confirmDialog(
      title: context.l10n.removeDevice,
      body: isZh
          ? '确定将「${device.displayName}」从账号设备列表中移除吗？'
          : 'Remove "${device.displayName}" from your account?',
      confirmLabel: context.l10n.removeDevice,
      danger: true,
    );
    if (!ok || !mounted) return;
    OsmiumHaptics.confirm();
    await ref.read(appControllerProvider).removeRemoteDevice(device.deviceId);
    if (mounted) {
      Navigator.of(context).pop(true);
    }
  }

  void _connect(AccountDeviceDto device, {bool viewOnly = false, bool terminal = false}) {
    if (!device.canViewDesktop || (!viewOnly && !device.allowInput)) return;
    widget.onConnect(
      SessionConnectRequest(
        targetDeviceId: device.deviceId,
        targetDeviceName: device.displayName,
        sameAccount: true,
        viewOnly: viewOnly,
        openTerminal: terminal,
      ),
    );
  }

  Future<void> _connectExtendedDisplay(AccountDeviceDto device) async {
    if (!device.isOnline || !device.isComputerDevice || !device.allowRemote) {
      return;
    }
    final request = await chooseExtendedDisplaySession(
      context,
      app: ref.read(appControllerProvider),
      platformBridge: ref.read(platformBridgeProvider),
      deviceId: device.deviceId,
      deviceName: device.displayName,
    );
    if (!mounted || request == null) return;
    widget.onConnect(request);
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appControllerProvider);
    final device = _resolveDevice(app);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    if (device == null) {
      return AppBackgroundScaffold(
        backgroundColor: OsmiumColors.pageBg(isDark),
        body: Column(
          children: [
            MobileTopBar(title: isZh ? '更多工具' : 'More tools'),
            Expanded(
              child: Center(
                child: Text(
                  isZh ? '设备不存在或已移除' : 'Device not found',
                  style: TextStyle(
                    fontFamily: OsmiumTheme.fontFamily,
                    color: OsmiumColors.textSecondary(isDark),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final canView = device.canViewDesktop;
    final supportsExtended =
        device.isComputerDevice &&
        (device.osVersion.toLowerCase().contains('windows') ||
            device.osVersion.toLowerCase().contains('macos'));
    final canRemoteUpdate =
        device.isOnline &&
        device.supportsRemoteUpdate &&
        device.deviceId != app.identity.deviceId &&
        app.account?.locked == false;

    final canWake =
        device.isComputerDevice &&
        !device.isOnline &&
        app.isProfileComplete &&
        device.allowRemotePower &&
        device.wolMacs.isNotEmpty;
    final canPowerOnline =
        device.isComputerDevice &&
        device.isOnline &&
        app.isProfileComplete &&
        device.allowRemotePower;

    return AppBackgroundScaffold(
      backgroundColor: OsmiumColors.pageBg(isDark),
      body: Column(
        children: [
          MobileTopBar(
            title: isZh ? '更多工具' : 'More tools',
            trailing: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                OsmiumHaptics.selection();
                _renameDevice(device);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Text(
                  context.l10n.rename,
                  style: TextStyle(
                    fontFamily: OsmiumTheme.fontFamily,
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: OsmiumColors.brand(isDark),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final hPad = responsiveHorizontalPadding(constraints.maxWidth);
                return ListView(
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: BouncingScrollPhysics(),
                  ),
                  padding: EdgeInsets.fromLTRB(
                    hPad,
                    12,
                    hPad,
                    bottomPad + 24,
                  ),
                  children: [
                    // Primary grouped tool card matching Image 10
                    MobileCard(
                      radius: 14,
                      child: Column(
                        children: [
                          Container(
                            color: OsmiumColors.cardSubtleBg(isDark),
                            child: Column(
                              children: [
                                MobileListTile(
                                  icon: Icons.desktop_windows_outlined,
                                  title: context.l10n.remoteControl,
                                  subtitle: canView && !device.allowInput
                                      ? context.l10n.hostInputNotAllowed
                                      : null,
                                  enabled: device.canControlDesktop,
                                  onTap: () => _connect(device),
                                ),
                                const MobileDivider(indent: 52),
                                MobileListTile(
                                  icon: Icons.terminal_rounded,
                                  title: context.l10n.termTitle,
                                  enabled: device.canControlDesktop,
                                  onTap: () => _connect(device, terminal: true),
                                ),
                                const MobileDivider(indent: 52),
                                MobileListTile(
                                  icon: Icons.smart_display_outlined,
                                  title: isZh ? '观看模式' : context.l10n.viewOnly,
                                  enabled: canView,
                                  onTap: () => _connect(device, viewOnly: true),
                                ),
                                if (supportsExtended) ...[
                                  const MobileDivider(indent: 52),
                                  MobileListTile(
                                    icon: Icons.connected_tv_rounded,
                                    title: context.l10n.useAsExtendedDisplay2,
                                    enabled: canView,
                                    onTap: () =>
                                        _connectExtendedDisplay(device),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const MobileDivider(indent: 0, endIndent: 0),
                          MobileListTile(
                            icon: Icons.settings_power_rounded,
                            title: context.l10n.wake,
                            enabled: !device.isOnline && device.isComputerDevice,
                            trailingText: !device.isOnline && !canWake
                                ? (!app.isProfileComplete
                                      ? context.l10n.finishAccountSetup
                                      : (!device.allowRemotePower
                                            ? context.l10n.off2
                                            : context.l10n.noMac))
                                : null,
                            onTap: () => _handlePowerTap(device, 'wake'),
                          ),
                          const MobileDivider(indent: 52),
                          MobileListTile(
                            icon: Icons.refresh_rounded,
                            title: context.l10n.restart,
                            enabled: device.isOnline && device.isComputerDevice,
                            trailingText: device.isOnline && !canPowerOnline
                                ? (!app.isProfileComplete
                                      ? context.l10n.finishAccountSetup
                                      : context.l10n.off2)
                                : null,
                            onTap: () => _handlePowerTap(device, 'restart'),
                          ),
                          const MobileDivider(indent: 52),
                          MobileListTile(
                            icon: Icons.power_settings_new_rounded,
                            title: context.l10n.shutDown,
                            enabled: device.isOnline && device.isComputerDevice,
                            trailingText: device.isOnline && !canPowerOnline
                                ? (!app.isProfileComplete
                                      ? context.l10n.finishAccountSetup
                                      : context.l10n.off2)
                                : null,
                            onTap: () => _handlePowerTap(device, 'shutdown'),
                          ),
                          if (canRemoteUpdate) ...[
                            const MobileDivider(indent: 52),
                            MobileListTile(
                              icon: Icons.system_update_alt_rounded,
                              title: context.l10n.remoteUpdate,
                              onTap: () => _handleRemoteUpdate(device),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Device management card
                    MobileCard(
                      radius: 14,
                      child: Column(
                        children: [
                          MobileListTile(
                            icon: Icons.copy_rounded,
                            title: context.l10n.copyDeviceCode,
                            trailingText: DeviceIdentity.formatDeviceId(
                              device.deviceId,
                            ),
                            onTap: () {
                              Clipboard.setData(
                                ClipboardData(text: device.deviceId),
                              );
                              showMiuixToast(context, context.l10n.copied);
                            },
                          ),
                          if (device.isBeingControlled) ...[
                            const MobileDivider(indent: 52),
                            MobileListTile(
                              icon: Icons.link_off_rounded,
                              title: context.l10n.forceDisconnect,
                              onTap: () {
                                OsmiumHaptics.confirm();
                                app.forceDisconnectDevice(device);
                              },
                            ),
                          ],
                          const MobileDivider(indent: 52),
                          MobileListTile(
                            icon: Icons.delete_outline_rounded,
                            title: context.l10n.removeDevice,
                            danger: true,
                            onTap: () => _removeDevice(device),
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
