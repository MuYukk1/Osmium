import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:osmium_message_center/osmium_message_center.dart';
import 'package:osmium_network/feedback_webview.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/services/update/mobile_update_service.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/auth/account_picker.dart';
import 'package:osmium_mobile/ui/auth/login_page.dart';
import 'package:osmium_mobile/ui/devices/lan_devices_page.dart';
import 'package:osmium_mobile/ui/layouts/layout_exchange_page.dart';
import 'package:osmium_mobile/ui/me/account_manage_page.dart';
import 'package:osmium_mobile/ui/me/avatar_preview_page.dart';
import 'package:osmium_mobile/ui/me/feedback_page.dart';
import 'package:osmium_mobile/ui/me/feedback_webview_page.dart';
import 'package:osmium_mobile/ui/me/settings_page.dart';
import 'package:osmium_mobile/ui/shared/home_widgets.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';
import 'package:osmium_mobile/ui/shared/session_launcher.dart';
import 'package:osmium_mobile/ui/shared/update_dialog.dart';

class MeTab extends ConsumerStatefulWidget {
  const MeTab({super.key, required this.bottomInset, required this.onConnect, this.messageEntry});

  final double bottomInset;
  final SessionLauncher onConnect;
  final Widget? messageEntry;

  @override
  ConsumerState<MeTab> createState() => _MeTabState();
}

class _MeTabState extends ConsumerState<MeTab> {
  bool _checkingUpdate = false;
  String? _updateCheckResult;
  bool _hasUpdateAvailable = false;

  Future<void> _openLogin() async {
    await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => const LoginPage()));
  }

  void _openAccountPage(AppController app) {
    OsmiumHaptics.selection();
    if (!app.isLoggedIn) {
      unawaited(_openLogin());
      return;
    }
    Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => const AccountManagePage()));
  }

  void _openQrScanner(AppController app) {
    OsmiumHaptics.selection();
    unawaited(LanDevicesPage.openScanner(
      context,
      localName: app.identity.deviceName,
      onConnect: widget.onConnect,
    ));
  }

  void _openLayoutExchange(AppController app) {
    OsmiumHaptics.selection();
    final account = ref.read(accountServiceProvider);
    final scope = app.isLoggedIn ? account.requestScope : null;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => TouchLayoutExchangePage(account: account, scope: scope),
      ),
    );
  }

  Future<void> _editSelfName(String currentName) async {
    final saved = await showMiuixInputDialog(
      context: context,
      title: context.l10n.thisDeviceSName,
      initialValue: currentName,
      hintText: context.l10n.name,
      confirmLabel: context.l10n.actionSave,
    );
    if (saved != null && saved.isNotEmpty && mounted) {
      await ref.read(appControllerProvider).renameSelf(saved);
    }
  }

  Future<void> _checkForUpdate() async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    final bridge = ref.read(platformBridgeProvider);
    MobileUpdate? update;
    try {
      final baseUrl = ref.read(accountServiceProvider).apiBaseUrl;
      final installed = await bridge.getAppVersionCode();
      if (installed == null) throw StateError('Missing installed version');
      update = await MobileUpdateService.check(
        installed,
        baseUrl: baseUrl,
        isIos: Platform.isIOS,
      );
    } catch (error) {
      if (mounted) {
        setState(() {
          _checkingUpdate = false;
          _updateCheckResult = error is IosUpdateUnavailable
              ? context.l10n.thisServerHasnTPublishedAnIosBuildYet
              : context.l10n.checkFailedPleaseTryAgain;
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _checkingUpdate = false;
      _hasUpdateAvailable = update != null;
      _updateCheckResult = update == null
          ? context.l10n.youReOnTheLatestVersion
          : OsmiumI18n.current.newVersionAvailable(update.version);
    });
    if (update == null) return;
    final download = update.downloadUri;
    if (await showMobileUpdateDialog(context, update) && download != null) {
      final opened = await bridge.openExternalUrl(download.toString());
      if (!opened && mounted) {
        setState(
          () => _updateCheckResult = context.l10n.unableToOpenTheDownloadLink,
        );
      }
    }
  }

  void _push(Widget page) {
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appControllerProvider);
    final acct = app.account;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final topPad = MediaQuery.paddingOf(context).top;
    final avatar = ref.watch(accountAvatarProvider);

    final displayName = app.isLoggedIn && acct != null
        ? (acct.username.isNotEmpty
              ? acct.username
              : (acct.hasEmail && acct.email.isNotEmpty
                    ? acct.email
                    : context.l10n.osmiumUser))
        : (isZh ? '登录 Osmium' : context.l10n.signIn2);

    return SizedBox.expand(
      child: MobilePullToRefresh(
        topInset: topPad,
        onRefresh: () async {
          if (app.isLoggedIn) {
            await app.refreshAccountProfile();
          }
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            final hPad = responsiveHorizontalPadding(constraints.maxWidth);
            return ListView(
              physics: MobilePullToRefresh.physics,
              padding: EdgeInsets.fromLTRB(
                hPad,
                topPad + 16,
                hPad,
                widget.bottomInset + 24,
              ),
              children: [
                // Top Profile Header (matching Image 2)
                Row(
                  children: [
                    GestureDetector(
                      onTap: () => app.isLoggedIn
                          ? showAvatarPreview(context, app)
                          : _openAccountPage(app),
                      child: Container(
                        width: 64,
                        height: 64,
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          color: OsmiumColors.profileCircle(isDark),
                          shape: BoxShape.circle,
                        ),
                        child: AvatarReviewOverlay(
                          review: acct?.avatarReview ?? AvatarReview.none,
                          label: context.l10n.avatarReviewPending,
                          child: avatar != null
                              ? Image.memory(
                                  avatar.bytes,
                                  key: ValueKey(avatar.scope),
                                  gaplessPlayback: true,
                                  width: 64,
                                  height: 64,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) =>
                                      const _DefaultAvatarSilhouette(),
                                )
                              : const _DefaultAvatarSilhouette(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _openAccountPage(app),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: OsmiumTheme.fontFamily,
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                height: 1.2,
                                color: OsmiumColors.textPrimary(isDark),
                              ),
                            ),
                            const SizedBox(height: 5),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  app.isLoggedIn
                                      ? (isZh ? '我的账号' : 'My Account')
                                      : (isZh
                                            ? '点击登录同步设备'
                                            : 'Sign in to sync devices'),
                                  style: TextStyle(
                                    fontFamily: OsmiumTheme.fontFamily,
                                    fontSize: 13.5,
                                    color: OsmiumColors.textSecondary(isDark),
                                  ),
                                ),
                                const SizedBox(width: 2),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  size: 16,
                                  color: OsmiumColors.textSecondary(isDark),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    ?widget.messageEntry,
                    IconButton(
                      onPressed: () => _openQrScanner(app),
                      tooltip: context.l10n.scanQrCode,
                      icon: Icon(
                        Icons.qr_code_scanner_rounded,
                        size: 23,
                        color: OsmiumColors.textPrimary(isDark),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 20),

                // Two side-by-side white quick-access cards
                Row(
                  children: [
                    Expanded(
                      child: _MiniFeatureCard(
                        icon: Icons.keyboard_outlined,
                        title: isZh ? '键位工坊' : 'Key Layouts',
                        actionLabel: isZh ? '前往管理' : 'Manage',
                        watermarkIcon: Icons.gamepad_outlined,
                        onTap: () => _openLayoutExchange(app),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _MiniFeatureCard(
                        icon: Icons.devices_rounded,
                        title: app.identity.deviceName,
                        actionLabel: isZh ? '修改名称' : 'Rename',
                        watermarkIcon: Icons.smartphone_rounded,
                        onTap: () => _editSelfName(app.identity.deviceName),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 14),

                // Single grouped white menu card (matching Image 2)
                MobileCard(
                  radius: 14,
                  child: Column(
                    children: [
                      MobileListTile(
                        icon: Icons.touch_app_outlined,
                        title: context.l10n.control,
                        onTap: () => _push(const ControlSettingsPage()),
                      ),
                      const MobileDivider(indent: 52),
                      MobileListTile(
                        icon: Icons.tune_rounded,
                        title: context.l10n.picturePerformance,
                        onTap: () => _push(const VideoSettingsPage()),
                      ),
                      const MobileDivider(indent: 52),
                      MobileListTile(
                        icon: Icons.volume_up_outlined,
                        title: context.l10n.audioTransfer2,
                        onTap: () => _push(const AudioTransferSettingsPage()),
                      ),
                      const MobileDivider(indent: 52),
                      MobileListTile(
                        icon: Icons.palette_outlined,
                        title: context.l10n.appearance,
                        trailing: Container(
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(
                            color: Color(OsmiumColors.accent.seedArgb),
                            gradient: OsmiumColors.usesTiffanyCream
                                ? OsmiumAccentPalette.swatch
                                : null,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.22)
                                  : Colors.black.withValues(alpha: 0.10),
                              width: 0.7,
                            ),
                          ),
                        ),
                        onTap: () => _push(const AppearanceSettingsPage()),
                      ),
                      const MobileDivider(indent: 52),
                      MobileListTile(
                        icon: Icons.verified_user_outlined,
                        title: isZh ? '账号与安全' : 'Account & Security',
                        badgeCount:
                            app.isLoggedIn && !app.isProfileComplete ? 1 : 0,
                        onTap: () => _openAccountPage(app),
                      ),
                      const MobileDivider(indent: 52),
                      MobileListTile(
                        icon: Icons.switch_account_outlined,
                        title: context.l10n.accountPickerTitle,
                        onTap: () => showAccountPicker(context, app, openLogin: _openLogin),
                      ),
                      const MobileDivider(indent: 52),
                      MobileListTile(
                        icon: Icons.system_update_alt_outlined,
                        title: context.l10n.checkForUpdates,
                        trailingText: _checkingUpdate
                            ? context.l10n.checking
                            : _updateCheckResult,
                        showBadgeDot: _hasUpdateAvailable,
                        trailing: _checkingUpdate
                            ? const MiuixCircularProgressIndicator(
                                size: 16,
                                strokeWidth: 2,
                              )
                            : null,
                        onTap: _checkingUpdate ? null : _checkForUpdate,
                      ),
                      const MobileDivider(indent: 52),
                      MobileListTile(
                        icon: Icons.feedback_outlined,
                        title: context.l10n.feedbackTitle,
                        onTap: () => _push(const FeedbackPage()),
                      ),
                      const MobileDivider(indent: 52),
                      FeedbackSuggestionAction(
                        account: app.accountService,
                        present: openFeedbackWebView,
                        onFailure: () => ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(context.l10n.feedbackOpenFailed)),
                        ),
                        builder: (busy, open) => MobileListTile(
                          icon: Icons.lightbulb_outline_rounded,
                          title: context.l10n.feedbackSuggest,
                          enabled: !busy,
                          onTap: open,
                        ),
                      ),
                      const MobileDivider(indent: 52),
                      MobileListTile(
                        icon: Icons.settings_outlined,
                        title: isZh ? '设置' : 'Settings',
                        onTap: () => _push(const SettingsPage()),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _DefaultAvatarSilhouette extends StatelessWidget {
  const _DefaultAvatarSilhouette();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return CustomPaint(
      size: const Size(64, 64),
      painter: _AvatarSilhouettePainter(color: OsmiumColors.onBrandFor(isDark)),
    );
  }
}

class _AvatarSilhouettePainter extends CustomPainter {
  const _AvatarSilhouettePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final silhouette = Paint()..color = color;
    // Head
    canvas.drawCircle(
      Offset(size.width * 0.5, size.height * 0.42),
      size.width * 0.21,
      silhouette,
    );
    // Shoulders arc clipped by parent circle
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(size.width * 0.5, size.height * 0.96),
        width: size.width * 0.86,
        height: size.height * 0.56,
      ),
      silhouette,
    );
  }

  @override
  bool shouldRepaint(covariant _AvatarSilhouettePainter oldDelegate) =>
      oldDelegate.color != color;
}

class _MiniFeatureCard extends StatelessWidget {
  const _MiniFeatureCard({
    required this.icon,
    required this.title,
    required this.actionLabel,
    required this.watermarkIcon,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String actionLabel;
  final IconData watermarkIcon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return MobileCard(
      radius: 14,
      onTap: onTap,
      child: SizedBox(
        height: 86,
        child: Stack(
          children: [
            Positioned(
              right: -8,
              bottom: -10,
              child: Icon(
                watermarkIcon,
                size: 56,
                color: OsmiumColors.brand(isDark).withValues(
                  alpha: isDark ? 0.12 : 0.08,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 15, 12, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: OsmiumColors.brand(isDark),
                          borderRadius: BorderRadius.circular(7),
                        ),
                        alignment: Alignment.center,
                        child: Icon(icon, size: 14.5, color: Colors.white),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: OsmiumTheme.fontFamily,
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                            color: OsmiumColors.textPrimary(isDark),
                          ),
                        ),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        actionLabel,
                        style: TextStyle(
                          fontFamily: OsmiumTheme.fontFamily,
                          fontSize: 13,
                          color: OsmiumColors.textSecondary(isDark),
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 15,
                        color: OsmiumColors.textSecondary(isDark),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
