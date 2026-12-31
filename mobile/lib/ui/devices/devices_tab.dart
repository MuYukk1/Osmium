import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/account_models.dart';
import 'package:osmium_mobile/core/models/device_identity.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/services/session/remote_session_controller.dart';
import 'package:osmium_mobile/state/app_controller.dart';
import 'package:osmium_mobile/ui/auth/login_page.dart';
import 'package:osmium_mobile/ui/devices/device_detail_page.dart';
import 'package:osmium_mobile/ui/devices/device_annotations.dart';
import 'package:osmium_mobile/ui/devices/lan_devices_page.dart';
import 'package:osmium_mobile/ui/shared/home_widgets.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';
import 'package:osmium_mobile/ui/shared/session_launcher.dart';
import 'package:osmium_network/lan_network.dart';

part 'lan_devices_tab.dart';

enum _DeviceSortMode {
  onlineFirst,
  nameAsc,
  nameDesc;

  String get label => switch (this) {
    _DeviceSortMode.onlineFirst => OsmiumI18n.current.onlineFirst,
    _DeviceSortMode.nameAsc => 'A-Z',
    _DeviceSortMode.nameDesc => 'Z-A',
  };
}

class DevicesTab extends ConsumerStatefulWidget {
  const DevicesTab({
    super.key,
    required this.onConnect,
    required this.onOpenConnect,
    this.onOpenMe,
    this.messageEntry,
    required this.bottomInset,
  });

  final SessionLauncher onConnect;
  final VoidCallback onOpenConnect;
  final VoidCallback? onOpenMe;
  final Widget? messageEntry;
  final double bottomInset;

  @override
  ConsumerState<DevicesTab> createState() => _DevicesTabState();
}

class _DevicesTabState extends ConsumerState<DevicesTab> {
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  bool _gridMode = true;
  bool _onlineOnly = false;
  bool _onlineExpanded = true;
  bool _offlineExpanded = true;
  bool _searchVisible = false;
  _DeviceSortMode _sortMode = _DeviceSortMode.onlineFirst;

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _openLogin() async {
    await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => const LoginPage()));
  }

  void _openDeviceDetail(AccountDeviceDto device) {
    OsmiumHaptics.selection();
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => DeviceDetailPage(
          deviceId: device.deviceId,
          onConnect: widget.onConnect,
        ),
      ),
    );
  }

  void _toggleSearch() {
    OsmiumHaptics.selection();
    setState(() {
      _searchVisible = !_searchVisible;
      if (!_searchVisible) {
        _searchCtrl.clear();
        _searchFocus.unfocus();
      }
    });
    if (_searchVisible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _searchVisible) _searchFocus.requestFocus();
      });
    }
  }

  Future<void> _openFilterSheet() async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final app = ref.read(appControllerProvider);
    await showMiuixModalSheet<void>(
      context: context,
      title: context.l10n.allDevices,
      builder: (ctx) {
        Future<void> select(VoidCallback apply) async {
          final sheet = ModalRoute.of(ctx);
          Navigator.of(ctx).pop();
          if (!OsmiumMotion.reduced(context)) await sheet?.completed;
          if (mounted) apply();
        }

        return SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              MobileListTile(
                icon: Icons.devices_outlined,
                title: context.l10n.allDevices,
                showChevron: false,
                trailing: !_onlineOnly
                    ? Icon(
                        Icons.check_rounded,
                        size: 20,
                        color: OsmiumColors.brand(isDark),
                      )
                    : null,
                onTap: () => select(() => setState(() => _onlineOnly = false)),
              ),
              const MobileDivider(indent: 52),
              MobileListTile(
                icon: Icons.check_circle_outline_rounded,
                title: context.l10n.onlineDevices,
                showChevron: false,
                trailing: _onlineOnly
                    ? Icon(
                        Icons.check_rounded,
                        size: 20,
                        color: OsmiumColors.brand(isDark),
                      )
                    : null,
                onTap: () => select(() => setState(() => _onlineOnly = true)),
              ),
              const MobileDivider(indent: 0, endIndent: 0),
              for (final mode in _DeviceSortMode.values) ...[
                MobileListTile(
                  icon: Icons.sort_rounded,
                  title: mode.label,
                  showChevron: false,
                  trailing: _sortMode == mode
                      ? Icon(
                          Icons.check_rounded,
                          size: 20,
                          color: OsmiumColors.brand(isDark),
                        )
                      : null,
                  onTap: () => select(() => setState(() => _sortMode = mode)),
                ),
                if (mode != _DeviceSortMode.values.last)
                  const MobileDivider(indent: 52),
              ],
              const MobileDivider(indent: 0, endIndent: 0),
              if (app.isLoggedIn) ...[
                MobileListTile(
                  icon: Icons.search_rounded,
                  title: context.l10n.searchDevices,
                  onTap: () => select(_toggleSearch),
                ),
                const MobileDivider(indent: 52),
              ],
              MobileListTile(
                icon: Icons.qr_code_scanner_rounded,
                title: context.l10n.scanQrCode,
                onTap: () => select(() => LanDevicesPage.openScanner(
                  context,
                  localName: app.identity.deviceName,
                  onConnect: widget.onConnect,
                )),
              ),
            ],
          ),
        );
      },
    );
  }

  List<AccountDeviceDto> _filteredAndSorted(Iterable<AccountDeviceDto> source) {
    final query = _searchCtrl.text.trim().toLowerCase();
    final digitsQuery = DeviceIdentity.normalizeDeviceId(query);

    final list = source.where((d) {
      if (_onlineOnly && !d.isOnline) return false;
      if (query.isEmpty) return true;
      if (d.displayName.toLowerCase().contains(query)) return true;
      if (digitsQuery.isNotEmpty && d.deviceId.contains(digitsQuery)) {
        return true;
      }
      return false;
    }).toList();

    list.sort((a, b) {
      switch (_sortMode) {
        case _DeviceSortMode.onlineFirst:
          if (a.isOnline != b.isOnline) return a.isOnline ? -1 : 1;
          return b.lastActiveAt.compareTo(a.lastActiveAt);
        case _DeviceSortMode.nameAsc:
          return a.displayName.toLowerCase().compareTo(
            b.displayName.toLowerCase(),
          );
        case _DeviceSortMode.nameDesc:
          return b.displayName.toLowerCase().compareTo(
            a.displayName.toLowerCase(),
          );
      }
    });
    return list;
  }

  Widget _buildDeviceResults(BuildContext context, AppController app) {
    final devices = app.settings.showControllerOnlyDevices
        ? app.accountDevices
        : app.accountDevices.where((device) => device.supportsRemoteHost);
    final error = app.deviceListError;
    final failure = error == null
        ? null
        : _DeviceListErrorCard(
            message: error,
            refreshing: app.refreshingDevices,
            onRetry: () {
              app.signaling.ensureAlive();
              app.refreshAccountDevices();
            },
          );
    if (devices.isEmpty) {
      if (failure != null) return failure;
      if (!app.hasDeviceList || app.refreshingDevices) {
        return _DeviceListSkeleton(gridMode: _gridMode);
      }
      return _EmptyDevicesCard(onOpenConnect: widget.onOpenConnect);
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final visibleDevices = _filteredAndSorted(devices);
    final onlineDevices = visibleDevices.where((d) => d.isOnline).toList();
    final offlineDevices = visibleDevices.where((d) => !d.isOnline).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _FilterSection(
          key: const ValueKey('device-list-error'),
          child: failure == null
              ? null
              : Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: failure,
                ),
        ),
        _FilterSection(
          key: const ValueKey('empty-filter'),
          child: visibleDevices.isEmpty
              ? MobileCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 28,
                  ),
                  child: Column(
                    children: [
                      Text(
                        context.l10n.noMatchingDevices,
                        style: TextStyle(
                          fontFamily: OsmiumTheme.fontFamily,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600,
                          color: OsmiumColors.textPrimary(isDark),
                        ),
                      ),
                      const SizedBox(height: 14),
                      MobilePillButton(
                        label: context.l10n.resetFilters,
                        active: true,
                        onTap: () {
                          setState(() {
                            _onlineOnly = false;
                            _searchCtrl.clear();
                          });
                        },
                      ),
                    ],
                  ),
                )
              : null,
        ),
        _FilterSection(
          key: ValueKey((app.account?.userId, 'online')),
          child: onlineDevices.isEmpty
              ? null
              : _DeviceGroup(
                  label: context.l10n.onlineDevices,
                  count: onlineDevices.length,
                  expanded: _onlineExpanded,
                  expandedBottomGap: 20,
                  collapsedBottomGap: 8,
                  onTap: () {
                    OsmiumHaptics.selection();
                    setState(() => _onlineExpanded = !_onlineExpanded);
                  },
                  child: _AnimatedDeviceGroupLayout(
                    devices: [
                      for (final device in onlineDevices)
                        _DeviceCardData.account(
                          device,
                          () => _openDeviceDetail(device),
                        ),
                    ],
                    gridMode: _gridMode,
                  ),
                ),
        ),
        _FilterSection(
          key: ValueKey((app.account?.userId, 'offline')),
          child: offlineDevices.isEmpty
              ? null
              : _DeviceGroup(
                  label: context.l10n.offlineDevices,
                  count: offlineDevices.length,
                  expanded: _offlineExpanded,
                  expandedBottomGap: 14,
                  onTap: () {
                    OsmiumHaptics.selection();
                    setState(() => _offlineExpanded = !_offlineExpanded);
                  },
                  child: _AnimatedDeviceGroupLayout(
                    devices: [
                      for (final device in offlineDevices)
                        _DeviceCardData.account(
                          device,
                          () => _openDeviceDetail(device),
                        ),
                    ],
                    gridMode: _gridMode,
                  ),
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appControllerProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final topPad = MediaQuery.paddingOf(context).top;
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final scrollBottom = keyboardInset > 0 ? 20.0 : widget.bottomInset + 24;

    return SizedBox.expand(
      child: Padding(
        padding: EdgeInsets.only(bottom: keyboardInset),
        child: MobilePullToRefresh(
          topInset: topPad,
          refreshFailed: app.deviceListError != null || !app.hasDeviceList,
          onRefresh: () async {
            if (app.isLoggedIn) {
              app.signaling.ensureAlive();
              await Future.wait([
                app.refreshAccountProfile(),
                app.refreshAccountDevices(),
              ]);
            }
          },
          child: LayoutBuilder(
            builder: (context, constraints) {
              final hPad = responsiveHorizontalPadding(constraints.maxWidth);
              return ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                physics: MobilePullToRefresh.physics,
                padding: EdgeInsets.fromLTRB(
                  hPad,
                  topPad + 8,
                  hPad,
                  scrollBottom,
                ),
                children: [
                  // Top bold title + view toggle & soft pill filter button
                  MobilePageHeader(
                    title: isZh ? '可控设备' : context.l10n.tabDevices,
                    padding: const EdgeInsets.fromLTRB(0, 10, 0, 16),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (app.isLoggedIn) ...[
                          _ViewModeToggleButton(
                            gridMode: _gridMode,
                            onTap: () {
                              OsmiumHaptics.selection();
                              setState(() => _gridMode = !_gridMode);
                            },
                          ),
                          const SizedBox(width: 8),
                          AnimatedCrossFade(
                            duration: OsmiumMotion.durationOr(
                              context,
                              OsmiumMotion.small,
                            ),
                            alignment: Alignment.centerRight,
                            layoutBuilder: (top, topKey, bottom, bottomKey) => Stack(
                              clipBehavior: Clip.none,
                              alignment: Alignment.centerRight,
                              children: [
                                Positioned(key: bottomKey, right: 0, child: bottom),
                                Positioned(key: topKey, child: top),
                              ],
                            ),
                            sizeCurve: MiuixMotion.standardDecelerate,
                            crossFadeState: _onlineOnly
                                ? CrossFadeState.showSecond
                                : CrossFadeState.showFirst,
                            firstChild: MobilePillButton(
                              icon: Icons.devices_outlined,
                              label: context.l10n.allDevices,
                              onTap: _openFilterSheet,
                            ),
                            secondChild: MobilePillButton(
                              icon: Icons.devices_outlined,
                              label: context.l10n.onlineDevices,
                              active: true,
                              onTap: _openFilterSheet,
                            ),
                          ),
                        ],
                        ?widget.messageEntry,
                      ],
                    ),
                  ),

                  AnimatedCrossFade(
                    duration: OsmiumMotion.durationOr(
                      context,
                      OsmiumMotion.small,
                    ),
                    sizeCurve: MiuixMotion.standardDecelerate,
                    alignment: Alignment.topCenter,
                    crossFadeState: _searchVisible && app.isLoggedIn
                        ? CrossFadeState.showSecond
                        : CrossFadeState.showFirst,
                    firstChild: LanDevicesEntry(
                      localName: app.identity.deviceName,
                      onConnect: widget.onConnect,
                    ),
                    secondChild: Container(
                      height: 42,
                      padding: const EdgeInsets.only(left: 14, right: 6),
                      decoration: BoxDecoration(
                        color: OsmiumColors.cardBg(isDark),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.search_rounded,
                            size: 19,
                            color: OsmiumColors.textMuted(isDark),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: _searchCtrl,
                              focusNode: _searchFocus,
                              onChanged: (_) => setState(() {}),
                              style: TextStyle(
                                fontFamily: OsmiumTheme.fontFamily,
                                fontSize: 14.5,
                                color: OsmiumColors.textPrimary(isDark),
                              ),
                              decoration: InputDecoration(
                                border: InputBorder.none,
                                isDense: true,
                                hintText: context.l10n.searchDevices,
                                hintStyle: TextStyle(
                                  fontFamily: OsmiumTheme.fontFamily,
                                  fontSize: 14.5,
                                  color: OsmiumColors.textMuted(isDark),
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: _toggleSearch,
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              Icons.close_rounded,
                              size: 18,
                              color: OsmiumColors.textMuted(isDark),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  if (!app.isLoggedIn)
                    _UnloggedDevicesCard(
                      onLogin: _openLogin,
                      onOpenConnect: widget.onOpenConnect,
                    )
                  else
                    _DeviceResultsTransition(
                      key: ValueKey(app.account?.userId),
                      child: _buildDeviceResults(context, app),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _DeviceResultsTransition extends StatelessWidget {
  const _DeviceResultsTransition({super.key, required this.child});

  final Widget child;

  static Widget _layoutResults(Widget? current, List<Widget> outgoing) {
    return Stack(
      alignment: Alignment.topCenter,
      clipBehavior: Clip.none,
      children: [
        for (final layer in [...outgoing, ?current])
          TickerMode(
            key: layer.key,
            enabled: layer == current,
            child: IgnorePointer(
              ignoring: layer != current,
              child: ExcludeSemantics(
                excluding: layer != current,
                child: ExcludeFocus(excluding: layer != current, child: layer),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: OsmiumMotion.durationOr(context, OsmiumMotion.pagePush),
      switchInCurve: Curves.easeInOutSine,
      switchOutCurve: Curves.easeInOutSine,
      layoutBuilder: _layoutResults,
      child: child,
    );
  }
}

class _FilterSection extends StatefulWidget {
  const _FilterSection({required super.key, required this.child});

  final Widget? child;

  @override
  State<_FilterSection> createState() => _FilterSectionState();
}

class _FilterSectionState extends State<_FilterSection> {
  Widget? _outgoing;

  @override
  void didUpdateWidget(_FilterSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.child != null || OsmiumMotion.reduced(context)) {
      _outgoing = null;
    } else {
      _outgoing ??= oldWidget.child;
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = widget.child != null;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: visible ? 1.0 : 0.0),
      duration: OsmiumMotion.durationOr(context, OsmiumMotion.tabSwitch),
      curve: Curves.easeInOutCubic,
      onEnd: () {
        if (widget.child == null && _outgoing != null) {
          setState(() => _outgoing = null);
        }
      },
      child: IgnorePointer(
        ignoring: !visible,
        child: ExcludeSemantics(
          excluding: !visible,
          child: ExcludeFocus(
            excluding: !visible,
            child: widget.child ?? _outgoing ?? const SizedBox.shrink(),
          ),
        ),
      ),
      builder: (context, progress, child) => ClipRect(
        clipBehavior: progress == 1 ? Clip.none : Clip.hardEdge,
        child: Align(
          alignment: Alignment.topCenter,
          heightFactor: progress,
          child: Opacity(opacity: progress, child: child),
        ),
      ),
    );
  }
}

double _deviceCardHeight(BuildContext context, double width, bool compact) {
  if (MediaQuery.sizeOf(context).height < 500) return compact ? 136 : 152;
  return compact
      ? (width * 0.92).clamp(156.0, 184.0)
      : (width / 1.62).clamp(192.0, 232.0);
}

class _DeviceCardData {
  _DeviceCardData.account(
    AccountDeviceDto device,
    this.onTap,
  ) : deviceId = device.deviceId,
      displayName = device.displayName,
      isOnline = device.isOnline,
      isBeingControlled = device.isBeingControlled,
      supportsRemoteHost = device.supportsRemoteHost,
      osVersion = device.osVersion,
      tagColor = device.tagColor,
      endpoint = null,
      onForget = null;

  _DeviceCardData.lan(
    LanPeer peer,
    this.isOnline,
    this.onTap,
    this.onForget,
  ) : deviceId = peer.id,
      displayName = peer.name,
      endpoint = peer.endpoint,
      isBeingControlled = false,
      supportsRemoteHost = true,
      osVersion = '',
      tagColor = null;

  final String deviceId;
  final String displayName;
  final bool isOnline;
  final bool isBeingControlled;
  final bool supportsRemoteHost;
  final String osVersion;
  final String? tagColor;
  final String? endpoint;
  final VoidCallback? onTap;
  final VoidCallback? onForget;

  String subtitle(BuildContext context, bool compact) {
    if (endpoint case final address?) return address;
    final id = DeviceIdentity.formatDeviceId(deviceId);
    if (!isOnline) return context.l10n.deviceIdOffline(id);
    if (isBeingControlled) return context.l10n.deviceIdControlled(id);
    return osVersion.isNotEmpty && !compact ? '$id - $osVersion' : id;
  }
}

/// Morphs device cards smoothly between the 2-column grid view and the
/// 1-column list view, animating each card's position, size, and group height
/// along the shared critically damped spring.
class _AnimatedDeviceGroupLayout extends StatefulWidget {
  const _AnimatedDeviceGroupLayout({
    required this.devices,
    required this.gridMode,
  });

  final List<_DeviceCardData> devices;
  final bool gridMode;

  @override
  State<_AnimatedDeviceGroupLayout> createState() =>
      _AnimatedDeviceGroupLayoutState();
}

class _AnimatedDeviceGroupLayoutState extends State<_AnimatedDeviceGroupLayout> {
  final _leaving = <String, (int, _DeviceCardData)>{};
  Set<String> _entering = const {};

  @override
  void didUpdateWidget(_AnimatedDeviceGroupLayout oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (OsmiumMotion.reduced(context)) {
      _leaving.clear();
      _entering = const {};
      return;
    }
    final nextIds = widget.devices.map((device) => device.deviceId).toSet();
    _leaving.removeWhere((id, _) => nextIds.contains(id));
    _entering = {...nextIds};
    for (final (index, device) in oldWidget.devices.indexed) {
      if (!_entering.remove(device.deviceId)) {
        _leaving[device.deviceId] = (index, device);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final devices = widget.devices;
    final gridMode = widget.gridMode;
    final duration = OsmiumMotion.durationOr(context, OsmiumMotion.pagePush);
    final curve = OsmiumMotion.curveOr(context, OsmiumMotion.pushCurve);

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth;
        final double gap = gridMode ? 12.0 : 14.0;
        final double itemWidth = gridMode
            ? ((availableWidth - gap) / 2).clamp(1.0, double.infinity)
            : availableWidth;
        final itemHeight = _deviceCardHeight(context, itemWidth, gridMode);
        final int cols = gridMode ? 2 : 1;
        final int rows = (devices.length + cols - 1) ~/ cols;
        final double totalHeight = rows * itemHeight + (rows - 1) * gap;

        Widget card(int index, _DeviceCardData device, {bool leaving = false}) {
          final id = device.deviceId;
          return AnimatedPositioned(
            key: ValueKey(id),
            duration: duration,
            curve: curve,
            left: (index % cols) * (itemWidth + gap),
            top: (index ~/ cols) * (itemHeight + gap),
            width: itemWidth,
            height: itemHeight,
            child: TweenAnimationBuilder<double>(
              duration: OsmiumMotion.durationOr(
                context,
                leaving ? OsmiumMotion.quick : OsmiumMotion.small,
              ),
              curve: MiuixMotion.standardDecelerate,
              tween: Tween(
                begin: _entering.contains(id) ? 0.0 : 1.0,
                end: leaving ? 0.0 : 1.0,
              ),
              onEnd: () {
                if (_leaving.containsKey(id)) {
                  setState(() => _leaving.remove(id));
                }
              },
              builder: (context, progress, child) => Opacity(
                opacity: progress,
                child: Transform.scale(scale: 0.96 + 0.04 * progress, child: child),
              ),
              child: IgnorePointer(
                ignoring: leaving,
                child: ExcludeSemantics(
                  excluding: leaving,
                  child: ExcludeFocus(
                    excluding: leaving,
                    child: _DeviceWallpaperCard(
                      device: device,
                      compact: gridMode,
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        return AnimatedContainer(
          duration: duration,
          curve: curve,
          height: totalHeight,
          width: availableWidth,
          child: Stack(
            clipBehavior: _leaving.isEmpty ? Clip.none : Clip.hardEdge,
            children: [
              for (final (index, device) in _leaving.values)
                card(index, device, leaving: true),
              for (final (index, device) in devices.indexed) card(index, device),
            ],
          ),
        );
      },
    );
  }
}

class _ViewModeToggleButton extends StatelessWidget {
  const _ViewModeToggleButton({
    required this.gridMode,
    required this.onTap,
  });

  final bool gridMode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final duration = OsmiumMotion.durationOr(context, OsmiumMotion.small);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Tooltip(
        message: gridMode ? context.l10n.list : context.l10n.grid,
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: OsmiumColors.pillBg(isDark),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: AnimatedSwitcher(
            duration: duration,
            switchInCurve: MiuixMotion.standardDecelerate,
            switchOutCurve: MiuixMotion.standardAccelerate,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.78, end: 1.0).animate(animation),
                child: child,
              ),
            ),
            child: Icon(
              gridMode ? Icons.view_agenda_outlined : Icons.grid_view_rounded,
              key: ValueKey(gridMode),
              size: 17.5,
              color: OsmiumColors.textPrimary(isDark),
            ),
          ),
        ),
      ),
    );
  }
}

class _DeviceGroup extends StatelessWidget {
  const _DeviceGroup({
    super.key,
    required this.label,
    required this.count,
    required this.expanded,
    required this.expandedBottomGap,
    this.collapsedBottomGap = 0,
    required this.onTap,
    required this.child,
  });

  final String label;
  final int count;
  final bool expanded;
  final double expandedBottomGap;
  final double collapsedBottomGap;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: expanded ? 1.0 : 0.0),
      duration: OsmiumMotion.durationOr(context, OsmiumMotion.tabSwitch),
      curve: Curves.easeInOutCubic,
      child: IgnorePointer(
        ignoring: !expanded,
        child: ExcludeSemantics(
          excluding: !expanded,
          child: ExcludeFocus(excluding: !expanded, child: child),
        ),
      ),
      builder: (context, progress, content) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: expanded,
            child: _DeviceGroupHeader(
              label: label,
              count: count,
              expansion: progress,
              onTap: onTap,
            ),
          ),
          if (progress > 0)
            ClipRect(
              clipBehavior: progress == 1 ? Clip.none : Clip.hardEdge,
              child: Align(
                alignment: Alignment.topCenter,
                heightFactor: progress,
                child: Opacity(opacity: progress, child: content),
              ),
            ),
          SizedBox(
            height:
                collapsedBottomGap +
                (expandedBottomGap - collapsedBottomGap) * progress,
          ),
        ],
      ),
    );
  }
}

class _DeviceGroupHeader extends StatelessWidget {
  const _DeviceGroupHeader({
    required this.label,
    required this.count,
    required this.expansion,
    required this.onTap,
  });

  final String label;
  final int count;
  final double expansion;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(2, 6, 2, 12),
        child: Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: OsmiumTheme.fontFamily,
                        fontSize: 16.5,
                        fontWeight: FontWeight.w600,
                        color: OsmiumColors.textPrimary(isDark),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '$count',
                    style: OsmiumTheme.monoStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: OsmiumColors.textSecondary(isDark),
                    ),
                  ),
                ],
              ),
            ),
            Transform.rotate(
              angle: (expansion - 1) * math.pi / 2,
              child: Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 22,
                color: OsmiumColors.textSecondary(isDark),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Full-bleed wallpaper device card styled after P2 with smooth online/offline
/// color-to-B&W transition and a tinted frosted-glass footer bar (light/dark).
class _DeviceWallpaperCard extends ConsumerWidget {
  const _DeviceWallpaperCard({
    required this.device,
    required this.compact,
  });

  final _DeviceCardData device;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final online = device.isOnline;
    final controlled = device.isBeingControlled;
    final wallpaperPath = ref.watch(
      appControllerProvider.select((app) => app.wallpaperPathFor(device.deviceId)),
    );
    final hasWallpaper = wallpaperPath != null && wallpaperPath.isNotEmpty;

    final subtitle = device.subtitle(context, compact);

    final layoutDuration = OsmiumMotion.durationOr(
      context,
      OsmiumMotion.pagePush,
    );
    final layoutCurve = OsmiumMotion.curveOr(context, OsmiumMotion.pushCurve);

    // Keep base wallpaper in full color so the outer saturation transition
    // smoothly morphs both the crisp wallpaper and the frosted footer
    // between color (online) and black & white (offline).
    final defaultWallpaper = MobileWallpaperBackdrop(
      online: true,
      controlled: online && controlled,
      isDesktop: device.supportsRemoteHost,
    );
    final Widget rawWallpaper = hasWallpaper
        ? Image.file(
            File(wallpaperPath),
            fit: BoxFit.cover,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, _, _) => defaultWallpaper,
          )
        : defaultWallpaper;

    final Color titleBase = OsmiumColors.textPrimary(isDark);
    final Color titleColor = online
        ? titleBase
        : titleBase.withValues(alpha: isDark ? 0.68 : 0.64);
    final Color subtitleBase = isDark
        ? OsmiumColors.textSecondaryDark
        : const Color(0xFF4F5664);
    final Color subtitleColor = online
        ? subtitleBase
        : subtitleBase.withValues(alpha: 0.78);
    final Color chevronColor = online
        ? subtitleBase.withValues(alpha: 0.85)
        : subtitleBase.withValues(alpha: 0.58);

    return LayoutBuilder(
      builder: (context, constraints) {
        final double cardWidth = constraints.maxWidth;
        final double cardHeight = constraints.hasBoundedHeight
            ? constraints.maxHeight
            : _deviceCardHeight(context, cardWidth, compact);

        return TweenAnimationBuilder<double>(
          tween: Tween<double>(end: compact ? 1.0 : 0.0),
          duration: layoutDuration,
          curve: layoutCurve,
          builder: (context, rawCompactT, _) {
            final double t = rawCompactT.clamp(0.0, 1.0);
            final double radius = 16.0 - 2.0 * t;
            final br = BorderRadius.circular(radius);
            final double chevronFactor = 1.0 - t;

            return MiuixPressable(
              onPressed: device.onTap,
              borderRadius: br,
              feedbackType: MiuixPressFeedbackType.sink,
              sinkAmount: 0.985,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: OsmiumColors.cardBg(isDark),
                  borderRadius: br,
                  boxShadow: isDark
                      ? const [
                          BoxShadow(
                            color: Color(0x4A000000),
                            blurRadius: 18,
                            offset: Offset(0, 6),
                          ),
                        ]
                      : const [
                          BoxShadow(
                            color: Color(0x160C1829),
                            blurRadius: 16,
                            offset: Offset(0, 5),
                          ),
                          BoxShadow(
                            color: Color(0x0A000000),
                            blurRadius: 4,
                            offset: Offset(0, 1),
                          ),
                        ],
                ),
                child: ClipRRect(
                  borderRadius: br,
                  child: SizedBox(
                    width: cardWidth,
                    height: cardHeight,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween<double>(end: online ? 1.0 : 0.0),
                      duration: OsmiumMotion.durationOr(
                        context,
                        OsmiumMotion.small,
                      ),
                      curve: MiuixMotion.standardDecelerate,
                      builder: (context, saturation, _) {
                        final Widget backdrop = saturation >= 0.999
                            ? rawWallpaper
                            : ColorFiltered(
                                colorFilter: OsmiumColors.saturationFilter(
                                  saturation,
                                ),
                                child: rawWallpaper,
                              );

                        return Stack(
                          fit: StackFit.expand,
                          children: [
                            Positioned.fill(child: backdrop),
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              child: Stack(
                                children: [
                                  Positioned.fill(
                                    child: RepaintBoundary(
                                      child: ClipRect(
                                        child: OverflowBox(
                                          alignment: Alignment.bottomCenter,
                                          minWidth: cardWidth,
                                          maxWidth: cardWidth,
                                          minHeight: cardHeight,
                                          maxHeight: cardHeight,
                                          child: ImageFiltered(
                                            imageFilter: OsmiumGlass.filter(
                                              20,
                                              saturation: online ? 1.5 : 1.0,
                                            ),
                                            child: backdrop,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  Container(
                                    padding: EdgeInsets.fromLTRB(
                                      16.0 - 4.0 * t,
                                      13.0 - 3.0 * t,
                                      12.0 - 2.0 * t,
                                      14.0 - 3.0 * t,
                                    ),
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          online
                                              ? OsmiumColors.frostedOverlay(
                                                  isDark,
                                                )
                                              : OsmiumColors
                                                    .frostedOverlayOffline(
                                                      isDark,
                                                    ),
                                          online
                                              ? OsmiumColors
                                                    .frostedOverlayBottom(
                                                      isDark,
                                                    )
                                              : OsmiumColors
                                                    .frostedOverlayOfflineBottom(
                                                      isDark,
                                                    ),
                                        ],
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                device.displayName,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontFamily:
                                                      OsmiumTheme.fontFamily,
                                                  fontSize: 17.0 - 2.5 * t,
                                                  fontWeight: FontWeight.w600,
                                                  height: 1.22,
                                                  color: deviceAnnotationTint(device.tagColor, isDark) ?? titleColor,
                                                ),
                                              ),
                                              SizedBox(height: 5.0 - 1.0 * t),
                                              Row(
                                                children: [
                                                  if (device.endpoint != null)
                                                    Icon(
                                                      Icons.lan_outlined,
                                                      size: 17.0 - 2.0 * t,
                                                      color: subtitleColor,
                                                    )
                                                  else
                                                    MobileOsBadge(
                                                      osVersion: device.osVersion,
                                                      online: online,
                                                      size: 17.0 - 2.0 * t,
                                                    ),
                                                  const SizedBox(width: 6),
                                                  Expanded(
                                                    child: Text(
                                                      subtitle,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style:
                                                          OsmiumTheme.monoStyle(
                                                            fontSize:
                                                                13.0 - 1.5 * t,
                                                            fontWeight:
                                                                FontWeight.w500,
                                                            color:
                                                                subtitleColor,
                                                          ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ],
                                          ),
                                        ),
                                        if (chevronFactor > 0.01)
                                          ClipRect(
                                            child: SizedBox(
                                              width: 26.0 * chevronFactor,
                                              child: Opacity(
                                                opacity: chevronFactor,
                                                child: Align(
                                                  alignment:
                                                      Alignment.centerRight,
                                                  child: Icon(
                                                    Icons.chevron_right_rounded,
                                                    size: 20,
                                                    color: chevronColor,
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
                            if (device.onForget != null)
                              Positioned(
                                top: 2,
                                right: 2,
                                child: IconButton.filledTonal(
                                  tooltip: context.l10n.lanForget,
                                  onPressed: device.onForget,
                                  icon: const Icon(Icons.link_off_rounded, size: 18),
                                ),
                              ),
                            Positioned.fill(
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    borderRadius: br,
                                    border: Border.all(
                                      color: isDark
                                          ? Colors.white.withValues(alpha: 0.14)
                                          : Colors.black.withValues(
                                              alpha: 0.07,
                                            ),
                                      width: 0.75,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _DeviceListSkeleton extends StatefulWidget {
  const _DeviceListSkeleton({required this.gridMode});

  final bool gridMode;

  @override
  State<_DeviceListSkeleton> createState() => _DeviceListSkeletonState();
}

class _DeviceListSkeletonState extends State<_DeviceListSkeleton>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 850),
    value: 0.5,
  );
  late final _opacity = _pulse
      .drive(CurveTween(curve: Curves.easeInOutSine))
      .drive(Tween<double>(begin: 0.32, end: 1));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (OsmiumMotion.reduced(context)) {
      _pulse.value = 0.5;
    } else if (!_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final compact = widget.gridMode;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ink = OsmiumColors.textPrimary(isDark);
    final fill = ink.withValues(alpha: isDark ? 0.18 : 0.16);
    final strong = ink.withValues(alpha: isDark ? 0.25 : 0.22);

    Widget bar(double width, double height, Color color) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(6),
      ),
    );

    final card = LayoutBuilder(
      builder: (context, constraints) => MobileCard(
        radius: compact ? 14 : 16,
        child: SizedBox(
          height: _deviceCardHeight(context, constraints.maxWidth, compact),
          child: FadeTransition(
            opacity: _opacity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: ColoredBox(color: fill)),
                Padding(
                  padding: compact
                      ? const EdgeInsets.fromLTRB(12, 10, 12, 11)
                      : const EdgeInsets.fromLTRB(16, 13, 16, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      bar(compact ? 88 : 144, compact ? 14 : 16, strong),
                      SizedBox(height: compact ? 6 : 8),
                      bar(compact ? 68 : 108, compact ? 11 : 12, fill),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 10, 2, 16),
          child: Align(
            alignment: Alignment.centerLeft,
            child: FadeTransition(
              opacity: _opacity,
              child: bar(86, 14, strong),
            ),
          ),
        ),
        if (compact)
          Row(
            children: [
              Expanded(child: card),
              const SizedBox(width: 12),
              Expanded(child: card),
            ],
          )
        else ...[
          card,
          const SizedBox(height: 14),
          card,
        ],
      ],
    );
  }
}

class _UnloggedDevicesCard extends StatelessWidget {
  const _UnloggedDevicesCard({
    required this.onLogin,
    required this.onOpenConnect,
  });

  final VoidCallback onLogin;
  final VoidCallback onOpenConnect;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return MobileCard(
      radius: 16,
      padding: const EdgeInsets.fromLTRB(22, 28, 22, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: Image.asset(
                'assets/images/osmium_logo.png',
                width: 56,
                height: 56,
                fit: BoxFit.cover,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            context.l10n.appTitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: OsmiumTheme.fontFamily,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: OsmiumColors.textPrimary(isDark),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            context.l10n.signInToSyncDevices,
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
            height: 48,
            child: GestureDetector(
              onTap: onLogin,
              child: Container(
                decoration: BoxDecoration(
                  color: isDark
                      ? OsmiumColors.brandDark
                      : OsmiumColors.brandLight,
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Text(
                  context.l10n.signIn2,
                  style: TextStyle(
                    fontFamily: OsmiumTheme.fontFamily,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    color: OsmiumColors.onBrandFor(isDark),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          GestureDetector(
            onTap: onOpenConnect,
            child: Container(
              height: 44,
              alignment: Alignment.center,
              child: Text(
                context.l10n.connectWithDeviceCode,
                style: TextStyle(
                  fontFamily: OsmiumTheme.fontFamily,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: OsmiumColors.brand(isDark),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DeviceListErrorCard extends StatelessWidget {
  const _DeviceListErrorCard({
    required this.message,
    required this.refreshing,
    required this.onRetry,
  });

  final String message;
  final bool refreshing;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return MobileCard(
      radius: 16,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.cloud_off_rounded,
                size: 22,
                color: OsmiumColors.dangerFg(isDark),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SelectableText(
                  message,
                  style: TextStyle(
                    fontFamily: OsmiumTheme.fontFamily,
                    fontSize: 14.5,
                    height: 1.5,
                    color: OsmiumColors.textPrimary(isDark),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          MiuixTextButton(
            refreshing ? context.l10n.refreshing : context.l10n.actionRetry,
            onPressed: refreshing ? null : onRetry,
          ),
        ],
      ),
    );
  }
}

class _EmptyDevicesCard extends StatelessWidget {
  const _EmptyDevicesCard({required this.onOpenConnect});

  final VoidCallback onOpenConnect;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return MobileCard(
      radius: 16,
      padding: const EdgeInsets.fromLTRB(22, 32, 22, 24),
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: OsmiumColors.directBg(isDark),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.devices_outlined,
              size: 28,
              color: OsmiumColors.brand(isDark),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            context.l10n.noDevicesYet,
            style: TextStyle(
              fontFamily: OsmiumTheme.fontFamily,
              fontSize: 16.5,
              fontWeight: FontWeight.w600,
              color: OsmiumColors.textPrimary(isDark),
            ),
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            height: 46,
            child: GestureDetector(
              onTap: onOpenConnect,
              child: Container(
                decoration: BoxDecoration(
                  color: isDark
                      ? OsmiumColors.brandDark
                      : OsmiumColors.brandLight,
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Text(
                  context.l10n.connectWithDeviceCode,
                  style: TextStyle(
                    fontFamily: OsmiumTheme.fontFamily,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: OsmiumColors.onBrandFor(isDark),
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
