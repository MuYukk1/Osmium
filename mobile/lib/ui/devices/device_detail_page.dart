import 'dart:async';
import 'dart:io';

import 'package:osmium_mobile/ui/quick_launch/steam_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/account_models.dart';
import 'package:osmium_mobile/core/models/device_identity.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/ui/shared/app_background.dart';
import 'package:osmium_mobile/services/session/remote_session_controller.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/devices/device_annotations.dart';
import 'package:osmium_mobile/ui/devices/device_more_tools_page.dart';
import 'package:osmium_mobile/ui/quick_launch/quick_launch_tab.dart';
import 'package:osmium_mobile/ui/shared/extended_display_invite_dialog.dart';
import 'package:osmium_mobile/ui/shared/home_widgets.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';
import 'package:osmium_mobile/ui/shared/session_launcher.dart';

/// Device Detail Page pushed when tapping any device card from [DevicesTab].
/// Includes status badge header, optional permission/offline alert card,
/// large desktop preview card with "进入桌面 >" CTA + 4 quick tool buttons,
/// and per-device Quick Launch section with dashed empty container.
class DeviceDetailPage extends ConsumerStatefulWidget {
  const DeviceDetailPage({
    super.key,
    required this.deviceId,
    required this.onConnect,
  });

  final String deviceId;
  final SessionLauncher onConnect;

  @override
  ConsumerState<DeviceDetailPage> createState() => _DeviceDetailPageState();
}

class _DeviceDetailPageState extends ConsumerState<DeviceDetailPage> {
  final GlobalKey _previewKey = GlobalKey();
  AccountDeviceDto? _resolveDevice(AppController app) {
    for (final d in app.accountDevices) {
      if (d.deviceId == widget.deviceId) return d;
    }
    return null;
  }

  void _connectDesktop(AccountDeviceDto device, {bool viewOnly = false}) {
    if (!device.canViewDesktop) return;
    widget.onConnect(
      SessionConnectRequest(
        targetDeviceId: device.deviceId,
        targetDeviceName: device.displayName,
        sameAccount: true,
        viewOnly: viewOnly || !device.allowInput,
      ),
      sourceKey: _previewKey,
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
    widget.onConnect(request, sourceKey: _previewKey);
  }

  Future<void> _openMoreTools() async {
    final removed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => DeviceMoreToolsPage(
          deviceId: widget.deviceId,
          onConnect: widget.onConnect,
        ),
      ),
    );
    if (removed == true && mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _handleWakeTap(AccountDeviceDto device) async {
    final app = ref.read(appControllerProvider);
    if (!app.isProfileComplete) {
      await _showAlert(
        context.l10n.completeYourAccountSecurity,
        context.l10n.toProtectYourDevicesBindAnEmailAndSetASignInPass,
      );
      return;
    }
    if (!device.allowRemotePower) {
      await _showAlert(
        context.l10n.remotePowerIsOff,
        context.l10n.remotePowerRequiredBody(device.displayName),
      );
      return;
    }
    if (device.wolMacs.isEmpty) {
      await _showAlert(
        context.l10n.canTWakeTheDevice,
        context.l10n.wakeNoMacBody(device.displayName),
      );
      return;
    }
    OsmiumHaptics.confirm();
    final res = await app.executeRemotePowerAction(device, 'wake');
    if (!mounted) return;
    await _showAlert(
      res.ok ? context.l10n.wake : context.l10n.failureTitle(context.l10n.wake),
      res.message,
    );
  }

  Future<void> _showAlert(String title, String message) {
    return showMiuixAlertDialog(
      context: context,
      title: title,
      message: message,
    );
  }

  Future<void> _openQuickMenu(AccountDeviceDto device) async {
    final app = ref.read(appControllerProvider);
    await showMiuixModalSheet<void>(
      context: context,
      title: device.displayName,
      builder: (ctx) {
        return SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              MobileListTile(
                icon: Icons.edit_outlined,
                title: context.l10n.rename,
                onTap: () {
                  Navigator.of(ctx).pop();
                  _renameDevice(device);
                },
              ),
              const MobileDivider(indent: 52),
              MobileListTile(
                icon: Icons.label_outline,
                title: context.l10n.editDeviceAnnotations,
                onTap: () {
                  Navigator.of(ctx).pop();
                  editDeviceAnnotations(context, app, device);
                },
              ),
              const MobileDivider(indent: 52),
              MobileListTile(
                icon: Icons.copy_rounded,
                title: context.l10n.copyDeviceCode,
                trailingText: DeviceIdentity.formatDeviceId(device.deviceId),
                onTap: () {
                  Clipboard.setData(ClipboardData(text: device.deviceId));
                  Navigator.of(ctx).pop();
                  showMiuixToast(context, context.l10n.copied);
                },
              ),
              if (device.isBeingControlled) ...[
                const MobileDivider(indent: 52),
                MobileListTile(
                  icon: Icons.link_off_rounded,
                  title: context.l10n.forceDisconnect,
                  onTap: () {
                    Navigator.of(ctx).pop();
                    app.forceDisconnectDevice(device);
                  },
                ),
              ],
              const MobileDivider(indent: 52),
              MobileListTile(
                icon: Icons.delete_outline_rounded,
                title: context.l10n.removeDevice,
                danger: true,
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await app.removeRemoteDevice(device.deviceId);
                  if (mounted) Navigator.of(context).pop();
                },
              ),
            ],
          ),
        );
      },
    );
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

  Future<void> _launchQuickApp(QuickLaunchAppDto item) async {
    OsmiumHaptics.selection();
    final app = ref.read(appControllerProvider);
    if (steamId(item.exePath) != null) {
      final selection = await chooseSteamAction(context, app, item);
      if (!mounted || selection == null) return;
      item = selection;
    }
    final device = app.findAccountDevice(item.deviceId);
    widget.onConnect(
      SessionConnectRequest.forQuickLaunch(item, device),
      sourceKey: _previewKey,
    );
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
            MobileTopBar(title: context.l10n.tabDevices),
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

    final wallpaperPath = app.wallpaperPathFor(device.deviceId);
    final hasWallpaper = wallpaperPath != null && wallpaperPath.isNotEmpty;
    final canView = device.canViewDesktop;
    final desktopLabel = device.allowInput
        ? (isZh ? '进入桌面' : context.l10n.remoteControl)
        : context.l10n.startViewing;
    final supportsExtended =
        device.isComputerDevice &&
        (device.osVersion.toLowerCase().contains('windows') ||
            device.osVersion.toLowerCase().contains('macos'));
    final deviceApps = app.quickLaunchApps
        .where((a) => a.deviceId == device.deviceId)
        .toList();

    final String? alertTitle;
    final String? alertBody;
    if (!device.supportsRemoteHost) {
      alertTitle = isZh ? '该设备不支持被控' : 'Host mode unavailable';
      alertBody = isZh
          ? '当前设备类型为移动端或网页端，仅电脑端设备支持远程控制。'
          : 'Only desktop hosts can accept incoming remote control sessions.';
    } else if (device.isOnline && !device.allowRemote) {
      alertTitle = isZh ? '该设备不允许被控' : 'Remote control disabled';
      alertBody = isZh
          ? '请在该设备的 Osmium【设置】-【安全】中进行权限设置。'
          : 'Enable remote control in Osmium Settings > Security on this device.';
    } else if (!device.isOnline) {
      alertTitle = isZh ? '该设备当前离线' : 'Device is offline';
      alertBody = isZh
          ? '请确认目标电脑已开机并登录 Osmium，或通过下方「远程开机」唤醒设备。'
          : 'Make sure the host is powered on and signed into Osmium, or use Wake-on-LAN below.';
    } else if (!device.allowInput) {
      alertTitle = context.l10n.viewOnly;
      alertBody = context.l10n.hostInputNotAllowed;
    } else {
      alertTitle = null;
      alertBody = null;
    }

    final defaultWallpaper = MobileWallpaperBackdrop(
      online: device.isOnline,
      controlled: device.isBeingControlled,
      isDesktop: device.supportsRemoteHost,
    );
    Widget previewImage = hasWallpaper
        ? Image.file(
            File(wallpaperPath),
            fit: BoxFit.cover,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, _, _) => defaultWallpaper,
          )
        : defaultWallpaper;

    if (!canView) {
      previewImage = Stack(
        fit: StackFit.expand,
        children: [
          if (!device.isOnline)
            ColorFiltered(
              colorFilter: OsmiumColors.grayscaleFilter,
              child: previewImage,
            )
          else
            previewImage,
          ColoredBox(
            color: (isDark ? Colors.black : Colors.white).withValues(
              alpha: 0.24,
            ),
          ),
        ],
      );
    }

    return AppBackgroundScaffold(
      backgroundColor: OsmiumColors.pageBg(isDark),
      body: Stack(
        children: [
          Column(
            children: [
              MobileTopBar(
                title: device.displayName,
                centerTitle: false,
                leadingBadge: MobileOnlineBadge(
                  online: device.isOnline,
                  controlled: device.isBeingControlled,
                ),
                trailing: IconButton(
                  onPressed: () {
                    OsmiumHaptics.selection();
                    _openQuickMenu(device);
                  },
                  icon: Icon(
                    Icons.more_vert_rounded,
                    size: 22,
                    color: OsmiumColors.textPrimary(isDark),
                  ),
                ),
              ),
              Expanded(
                child: MobilePullToRefresh(
                  onRefresh: () async {
                    await Future.wait([
                      app.refreshAccountDevices(),
                      app.refreshQuickLaunchApps(),
                    ]);
                  },
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final hPad = responsiveHorizontalPadding(
                        constraints.maxWidth,
                      );
                      return ListView(
                        physics: MobilePullToRefresh.physics,
                        padding: EdgeInsets.fromLTRB(
                          hPad,
                          10,
                          hPad,
                          bottomPad + 28,
                        ),
                        children: [
                          // Optional permission/offline alert card (matching Image 11)
                          if (alertTitle != null && alertBody != null) ...[
                            MobileCard(
                              radius: 14,
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Icon(
                                        Icons.info_rounded,
                                        size: 19,
                                        color: OsmiumColors.brand(isDark),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          alertTitle,
                                          style: TextStyle(
                                            fontFamily: OsmiumTheme.fontFamily,
                                            fontSize: 15,
                                            fontWeight: FontWeight.w600,
                                            color: OsmiumColors.textPrimary(
                                              isDark,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Padding(
                                    padding: const EdgeInsets.only(left: 27),
                                    child: Text(
                                      alertBody,
                                      style: TextStyle(
                                        fontFamily: OsmiumTheme.fontFamily,
                                        fontSize: 13.5,
                                        height: 1.5,
                                        color: OsmiumColors.textSecondary(
                                          isDark,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 14),
                          ],

                          // Main hero preview + 4-button action strip (matching Images 9 & 11)
                          MobileCard(
                            key: _previewKey,
                            radius: 16,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: canView
                                      ? () => _connectDesktop(device)
                                      : null,
                                  child: AspectRatio(
                                    aspectRatio: 16 / 10,
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        previewImage,
                                        if (canView)
                                          Positioned(
                                            left: 0,
                                            right: 0,
                                            bottom: 0,
                                            height: 84,
                                            child: DecoratedBox(
                                              decoration: const BoxDecoration(
                                                gradient: LinearGradient(
                                                  begin: Alignment.topCenter,
                                                  end: Alignment.bottomCenter,
                                                  colors: [
                                                    Colors.transparent,
                                                    Color(0xA8000000),
                                                  ],
                                                ),
                                              ),
                                              child: Align(
                                                alignment:
                                                    const Alignment(0, 0.45),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Text(
                                                      desktopLabel,
                                                      style: const TextStyle(
                                                        fontFamily: OsmiumTheme
                                                            .fontFamily,
                                                        fontSize: 16.5,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        color: Colors.white,
                                                      ),
                                                    ),
                                                    const SizedBox(width: 4),
                                                    const Icon(
                                                      Icons
                                                          .chevron_right_rounded,
                                                      size: 20,
                                                      color: Colors.white,
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                                Container(
                                  height: 82,
                                  color: OsmiumColors.cardBg(isDark),
                                  child: Row(
                                    children: [
                                      _DetailActionSlot(
                                        icon: supportsExtended
                                            ? Icons.connected_tv_rounded
                                            : Icons.copy_rounded,
                                        label: supportsExtended
                                            ? (isZh ? '扩展屏' : 'Extend')
                                            : (isZh ? '设备码' : 'Copy ID'),
                                        enabled: supportsExtended
                                            ? canView
                                            : true,
                                        onTap: () {
                                          if (supportsExtended) {
                                            _connectExtendedDisplay(device);
                                          } else {
                                            Clipboard.setData(
                                              ClipboardData(
                                                text: device.deviceId,
                                              ),
                                            );
                                            showMiuixToast(
                                              context,
                                              context.l10n.copied,
                                            );
                                          }
                                        },
                                      ),
                                      _DetailActionSlot(
                                        icon: Icons.smart_display_outlined,
                                        label: isZh
                                            ? '观看模式'
                                            : context.l10n.viewOnly,
                                        enabled: canView,
                                        onTap: () => _connectDesktop(
                                          device,
                                          viewOnly: true,
                                        ),
                                      ),
                                      _DetailActionSlot(
                                        icon: device.isOnline
                                            ? Icons.copy_rounded
                                            : Icons.settings_power_rounded,
                                        label: device.isOnline
                                            ? (isZh ? '复制码' : 'Copy ID')
                                            : context.l10n.wake,
                                        enabled: device.isOnline
                                            ? true
                                            : device.isComputerDevice,
                                        onTap: () {
                                          if (device.isOnline) {
                                            Clipboard.setData(
                                              ClipboardData(
                                                text: device.deviceId,
                                              ),
                                            );
                                            showMiuixToast(
                                              context,
                                              context.l10n.copied,
                                            );
                                          } else {
                                            _handleWakeTap(device);
                                          }
                                        },
                                      ),
                                      _DetailActionSlot(
                                        icon: Icons.grid_view_outlined,
                                        label: context.l10n.more,
                                        enabled: true,
                                        onTap: _openMoreTools,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),

                          if (device.note case final note? when note.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 8, left: 2, right: 2),
                              child: Text(
                                note,
                                style: TextStyle(color: OsmiumColors.textSecondary(isDark)),
                              ),
                            ),
                          const SizedBox(height: 24),
                          Padding(
                            padding: const EdgeInsets.only(left: 2, bottom: 14),
                            child: Text(
                              context.l10n.quickLaunch,
                              style: TextStyle(
                                fontFamily: OsmiumTheme.fontFamily,
                                fontSize: 17.5,
                                fontWeight: FontWeight.w600,
                                color: OsmiumColors.textPrimary(isDark),
                              ),
                            ),
                          ),
                          if (steamHost(device))
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: MobilePillButton(
                                label: context.l10n.steamLibrary,
                                icon: Icons.sports_esports_rounded,
                                onTap: () => addSteamGame(context, app, host: device),
                              ),
                            ),
                          if (deviceApps.isEmpty)
                            MobileDashedEmptyBox(
                              minHeight: 260,
                              label: isZh ? '添加应用' : 'Add app',
                              onTap: () {
                                showMiuixModalDialog<void>(
                                  context: context,
                                  title: context.l10n.quickLaunch,
                                  summary: context
                                      .l10n
                                      .onYourPcOpenQuickLaunchPickAComputerWithTheFeatu,
                                  contentBuilder: (ctx) => Row(
                                    children: [
                                      Expanded(
                                        child: MiuixTextButton(
                                          ctx.l10n.refreshList,
                                          onPressed: () {
                                            Navigator.of(ctx).pop();
                                            unawaited(
                                              app.refreshQuickLaunchApps(),
                                            );
                                          },
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: MiuixTextButton(
                                          ctx.l10n.gotIt,
                                          onPressed: () =>
                                              Navigator.of(ctx).pop(),
                                          colors: MiuixButtonDefaults
                                              .buttonColorsPrimary(ctx),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            )
                          else
                            MobileCard(
                              padding: const EdgeInsets.fromLTRB(
                                12,
                                18,
                                12,
                                16,
                              ),
                              child: GridView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                gridDelegate:
                                    const SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: 4,
                                      mainAxisSpacing: 16,
                                      crossAxisSpacing: 8,
                                      childAspectRatio: 0.82,
                                    ),
                                itemCount: deviceApps.length,
                                itemBuilder: (_, i) {
                                  final item = deviceApps[i];
                                  return QuickLaunchAppTile(
                                    app: item,
                                    deviceName: device.displayName,
                                    isCached: true,
                                    isOnline: device.isOnline,
                                    isEnabled: device.allowQuickLaunch,
                                    allowRemote: device.allowRemote,
                                    isBusy: device.isBeingControlled,
                                    isDark: isDark,
                                    showDeviceName: false,
                                    onTap: () => _launchQuickApp(item),
                                  );
                                },
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DetailActionSlot extends StatelessWidget {
  const _DetailActionSlot({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fg = enabled
        ? OsmiumColors.textPrimary(isDark)
        : OsmiumColors.textMuted(isDark);

    return Expanded(
      child: InkWell(
        onTap: enabled
            ? () {
                OsmiumHaptics.selection();
                onTap();
              }
            : null,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 22, color: fg),
            const SizedBox(height: 7),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: OsmiumTheme.fontFamily,
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
