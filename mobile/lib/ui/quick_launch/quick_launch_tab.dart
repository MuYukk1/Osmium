import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/account_models.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/services/session/remote_session_controller.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/auth/login_page.dart';
import 'package:osmium_mobile/ui/shared/home_widgets.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/session_launcher.dart';
import 'package:osmium_mobile/ui/quick_launch/steam_controls.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';

class QuickLaunchTab extends ConsumerStatefulWidget {
  const QuickLaunchTab({
    super.key,
    required this.onConnect,
    required this.bottomInset,
  });

  final SessionLauncher onConnect;
  final double bottomInset;

  @override
  ConsumerState<QuickLaunchTab> createState() => _QuickLaunchTabState();
}

class _QuickLaunchTabState extends ConsumerState<QuickLaunchTab> {
  final Map<String, GlobalKey> _tileKeys = {};

  GlobalKey _tileKey(String id) => _tileKeys.putIfAbsent(id, GlobalKey.new);

  Future<void> _openLogin() async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const LoginPage()),
    );
  }

  Future<void> _handleAppTap(QuickLaunchAppDto item) async {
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
      sourceKey: _tileKey(item.id),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appControllerProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final topPad = MediaQuery.paddingOf(context).top;
    final apps = app.quickLaunchApps;

    return SizedBox.expand(
      child: Stack(
        children: [
          MobilePullToRefresh(
            topInset: topPad,
            onRefresh: () async {
              if (app.isLoggedIn) {
                await Future.wait([
                  app.refreshAccountDevices(),
                  app.refreshQuickLaunchApps(),
                ]);
              }
            },
            child: LayoutBuilder(
              builder: (context, constraints) {
                final hPad = responsiveHorizontalPadding(constraints.maxWidth);
                return CustomScrollView(
                  physics: MobilePullToRefresh.physics,
                  slivers: [
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        hPad,
                        topPad + 8,
                        hPad,
                        widget.bottomInset + 24,
                      ),
                      sliver: SliverList(
                        delegate: SliverChildListDelegate([
                          MobilePageHeader(
                            title: context.l10n.quickLaunch,
                            padding: const EdgeInsets.fromLTRB(0, 10, 0, 16),
                            trailing: app.isLoggedIn
                                ? MobilePillButton(
                                    label: context.l10n.refreshList,
                                    icon: Icons.refresh_rounded,
                                    onTap: () {
                                      if (app.refreshingQuickLaunch) return;
                                      unawaited(app.refreshAccountDevices());
                                      unawaited(app.refreshQuickLaunchApps());
                                    },
                                  )
                                : null,
                          ),
                          if (app.isLoggedIn)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 14),
                              child: MobileCard(
                                child: MobileListTile(
                                  title: context.l10n.steamLibrary,
                                  subtitle: context.l10n.steamLibraryHint,
                                  onTap: () => addSteamGame(context, app),
                                ),
                              ),
                            ),
                          if (!app.isLoggedIn)
                            _EmptyQuickLaunchCard(
                              title: context.l10n.signInToUseQuickLaunch,
                              subtitle: context
                                  .l10n
                                  .onceYouReSignedInToTheSameAccountLaunchTheGamesA,
                              actionLabel: context.l10n.signIn,
                              onAction: _openLogin,
                            )
                          else if (apps.isEmpty && app.refreshingQuickLaunch)
                            const Padding(
                              padding: EdgeInsets.only(top: 88),
                              child: Center(
                                child: MiuixCircularProgressIndicator(
                                  size: 28,
                                  strokeWidth: 2.5,
                                ),
                              ),
                            )
                          else if (apps.isEmpty)
                            MobileDashedEmptyBox(
                              minHeight: 300,
                              label: context.l10n.noQuickLaunchAppsYet,
                              onTap: () {
                                showMiuixModalDialog<void>(
                                  context: context,
                                  title: context.l10n.noQuickLaunchAppsYet,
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
                              padding: const EdgeInsets.fromLTRB(12, 18, 12, 16),
                              child: LayoutBuilder(
                                builder: (context, gridBox) {
                                  final w = gridBox.maxWidth;
                                  final cols = w >= 540
                                      ? 6
                                      : (w >= 400 ? 5 : 4);
                                  return GridView.builder(
                                    shrinkWrap: true,
                                    physics:
                                        const NeverScrollableScrollPhysics(),
                                    gridDelegate:
                                        SliverGridDelegateWithFixedCrossAxisCount(
                                          crossAxisCount: cols,
                                          mainAxisSpacing: 18,
                                          crossAxisSpacing: 8,
                                          childAspectRatio: 0.72,
                                        ),
                                    itemCount: apps.length,
                                    itemBuilder: (context, index) {
                                      final item = apps[index];
                                      final liveDev = app.findAccountDevice(
                                        item.deviceId,
                                      );
                                      final isCached =
                                          liveDev != null ||
                                          (app.refreshingDevices &&
                                              item.deviceCached);
                                      final online =
                                          liveDev?.isOnline ??
                                          (isCached && item.deviceOnline);
                                      final enabled =
                                          liveDev?.allowQuickLaunch ??
                                          (isCached && item.allowQuickLaunch);
                                      final allowRemote =
                                          liveDev?.allowRemote ??
                                          (isCached && item.allowRemote);
                                      final busy =
                                          liveDev?.isBeingControlled ?? false;
                                      final deviceName =
                                          liveDev?.displayName ??
                                          item.deviceName;
                                      return QuickLaunchAppTile(
                                        key: _tileKey(item.id),
                                        app: item,
                                        deviceName: deviceName,
                                        isCached: isCached,
                                        isOnline: online,
                                        isEnabled: enabled,
                                        allowRemote: allowRemote,
                                        isBusy: busy,
                                        isDark: isDark,
                                        onTap: () => _handleAppTap(item),
                                      );
                                    },
                                  );
                                },
                              ),
                            ),
                        ]),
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

/// Reusable Quick Launch app icon tile shared by [QuickLaunchTab] and
/// [DeviceDetailPage].
class QuickLaunchAppTile extends StatelessWidget {
  const QuickLaunchAppTile({
    super.key,
    required this.app,
    required this.deviceName,
    required this.isCached,
    required this.isOnline,
    required this.isEnabled,
    required this.allowRemote,
    required this.isBusy,
    required this.isDark,
    required this.onTap,
    this.showDeviceName = true,
  });

  final QuickLaunchAppDto app;
  final String deviceName;
  final bool isCached;
  final bool isOnline;
  final bool isEnabled;
  final bool allowRemote;
  final bool isBusy;
  final bool isDark;
  final VoidCallback onTap;
  final bool showDeviceName;

  @override
  Widget build(BuildContext context) {
    final iconBytes = decodeAvatarDataUri(app.iconData);
    final isCacheLost = !isOnline && !isCached;
    final ready = isOnline && isEnabled && allowRemote && !isBusy;

    final Color dotColor;
    if (!isOnline || !isEnabled) {
      dotColor = OsmiumColors.offlineDot;
    } else if (isBusy) {
      dotColor = OsmiumColors.busyDot;
    } else {
      dotColor = OsmiumColors.onlineDot;
    }

    Widget iconVisual = iconBytes != null
        ? ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.memory(
              iconBytes,
              width: 40,
              height: 40,
              fit: BoxFit.contain,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => Icon(
                Icons.apps_rounded,
                size: 26,
                color: OsmiumColors.brand(isDark),
              ),
            ),
          )
        : Icon(
            Icons.apps_rounded,
            size: 26,
            color: OsmiumColors.brand(isDark),
          );

    if (isCacheLost) {
      iconVisual = ColorFiltered(
        colorFilter: OsmiumColors.grayscaleFilter,
        child: iconVisual,
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Opacity(
        opacity: isCacheLost ? 0.85 : (ready ? 1.0 : 0.62),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 56,
              height: 56,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: OsmiumColors.inputFill(isDark),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    alignment: Alignment.center,
                    child: iconVisual,
                  ),
                  Positioned(
                    right: -2,
                    bottom: -2,
                    child: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: dotColor,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: OsmiumColors.cardBg(isDark),
                          width: 2,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 7),
            Text(
              app.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: OsmiumTheme.fontFamily,
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: OsmiumColors.textPrimary(isDark),
              ),
            ),
            if (showDeviceName) ...[
              const SizedBox(height: 2),
              Text(
                deviceName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: OsmiumTheme.fontFamily,
                  fontSize: 10,
                  color: OsmiumColors.textSecondary(isDark),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EmptyQuickLaunchCard extends StatelessWidget {
  const _EmptyQuickLaunchCard({
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onAction,
  });

  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return MobileCard(
      radius: 16,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Image.asset(
              'assets/images/osmium_logo.png',
              width: 56,
              height: 56,
              fit: BoxFit.cover,
              excludeFromSemantics: true,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: OsmiumTheme.fontFamily,
              fontSize: 16.5,
              fontWeight: FontWeight.w600,
              color: OsmiumColors.textPrimary(isDark),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: OsmiumTheme.fontFamily,
              fontSize: 13.5,
              height: 1.5,
              color: OsmiumColors.textSecondary(isDark),
            ),
          ),
          const SizedBox(height: 22),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: GestureDetector(
              onTap: onAction,
              child: Container(
                decoration: BoxDecoration(
                  color: OsmiumColors.brand(isDark),
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Text(
                  actionLabel,
                  style: const TextStyle(
                    fontFamily: OsmiumTheme.fontFamily,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
