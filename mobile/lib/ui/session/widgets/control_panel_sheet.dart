import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:osmium_mobile/ui/session/mobile_terminal.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_miuix/miuix.dart';

import 'package:osmium_mobile/core/constants/osmium_constants.dart';
import 'package:osmium_mobile/core/constants/osmium_strings.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/mobile_platform.dart';
import 'package:osmium_mobile/core/models/host_status.dart';
import 'package:osmium_mobile/core/models/osmium_settings.dart';
import 'package:osmium_mobile/core/models/stream_display_options.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/services/engine/harmony_platform.dart';
import 'package:osmium_mobile/services/permissions/file_permission_service.dart';
import 'package:osmium_mobile/services/session/aux_channel.dart';
import 'package:osmium_mobile/services/session/lock_pin.dart';
import 'package:osmium_mobile/services/session/remote_session_controller.dart';
import 'package:osmium_mobile/ui/session/widgets/session_panel_widgets.dart';
import 'package:osmium_mobile/ui/session/widgets/session_signals.dart';
import 'package:osmium_mobile/ui/session/widgets/super_screen_dialog.dart';
import 'package:osmium_mobile/ui/session/widgets/virtual_keyboard_overlay.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';

/// Docked dark charcoal session control drawer flush beside [SessionRail].
/// Supports two in-panel pages:
/// - Main page (Image 8): status banner, horizontal square quick tiles,
///   Key Mapping card, split "屏幕触控 | 鼠标指针" mode card, and Display card.
/// - More page (Image 7): stacked dark rounded action cards (File Transfer,
///   Network Status with live ms, Relay/Encryption toggle, Port Mapping,
///   Clipboard, Audio/Mic, and System actions).
class ControlPanelSheet extends StatefulWidget {
  static const Key surfaceKey = ValueKey('control-panel-surface');

  const ControlPanelSheet({
    super.key,
    required this.controller,
    required this.signals,
    required this.settings,
    required this.onSettingsChanged,
    this.onChangeExtendedDisplayResolution,
    this.onToggleExtendedDisplayOrientation,
    required this.onOpenKeyboard,
    required this.onClose,
    required this.onDisconnect,
    this.onOpenPortMapping,
    this.onPowerAction,
    this.touchEnabled = false,
    this.activeTouchPresetName,
    this.onTouchEnabledChanged,
    this.onOpenTouchSchemePicker,
    this.onOpenTouchEditor,
    this.railInset = 0,
    this.visible = true,
  });

  final RemoteSessionController controller;
  final SessionSignals signals;
  final double railInset;
  final bool visible;
  final OsmiumSettings settings;
  final ValueChanged<OsmiumSettings> onSettingsChanged;
  final VoidCallback? onChangeExtendedDisplayResolution;
  final VoidCallback? onToggleExtendedDisplayOrientation;
  final ValueChanged<KeyboardOverlayMode> onOpenKeyboard;
  final VoidCallback onClose;
  final VoidCallback onDisconnect;
  final VoidCallback? onOpenPortMapping;
  final ValueChanged<String>? onPowerAction;
  final bool touchEnabled;
  final String? activeTouchPresetName;
  final ValueChanged<bool>? onTouchEnabledChanged;
  final VoidCallback? onOpenTouchSchemePicker;
  final VoidCallback? onOpenTouchEditor;

  @override
  State<ControlPanelSheet> createState() => _ControlPanelSheetState();
}

enum _PanelPage { main, more, networkDetail }

class _ControlPanelSheetState extends State<ControlPanelSheet>
    with TickerProviderStateMixin {
  late final AnimationController _slide;
  late final AnimationController _dragSpring;
  double _dragExtent = 0;

  _PendingPower? _confirm;
  bool _openingFloatingWindow = false;
  bool _volumeOpen = false;
  _PanelPage _page = _PanelPage.main;
  _PanelPage _networkDetailOrigin = _PanelPage.more;

  @override
  void initState() {
    super.initState();
    _slide =
        AnimationController(
          vsync: this,
          duration: OsmiumMotion.pagePush,
          reverseDuration: OsmiumMotion.pagePop,
          value: widget.visible ? 1 : 0,
        )..addStatusListener((status) {
          if (status == AnimationStatus.dismissed &&
              mounted &&
              _dragExtent > 0) {
            setState(() => _dragExtent = 0);
          }
        });
    _dragSpring = AnimationController.unbounded(vsync: this, value: 0)
      ..addListener(() {
        if (mounted) setState(() => _dragExtent = _dragSpring.value);
      });
  }

  @override
  void didUpdateWidget(covariant ControlPanelSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible == oldWidget.visible) return;
    _confirm = null;
    _volumeOpen = false;
    if (!widget.visible) {
      _page = _PanelPage.main;
    }
    if (widget.visible) {
      _dragSpring.stop();
      setState(() => _dragExtent = 0);
      if (OsmiumMotion.reduced(context)) {
        _slide.value = 1;
      } else {
        _slide.forward();
      }
    } else if (OsmiumMotion.reduced(context)) {
      setState(() => _dragExtent = 0);
      _slide.value = 0;
    } else {
      _slide.reverse();
    }
  }

  @override
  void dispose() {
    _slide.dispose();
    _dragSpring.dispose();
    super.dispose();
  }

  double _panelWidth(Size size) =>
      math.min(336.0, math.max(256.0, size.width - widget.railInset - 40));

  double _portraitMaxHeight(Size size, EdgeInsets pad) => math.min(
    size.height * 0.74,
    math.max(220.0, size.height - widget.railInset - pad.top - 16),
  );

  double get _dismissExtent {
    final size = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    return size.width > size.height
        ? _panelWidth(size)
        : _portraitMaxHeight(size, pad);
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final delta = details.primaryDelta ?? 0;
    setState(() {
      _dragExtent = _dragExtent + delta > 0 ? _dragExtent + delta : 0;
    });
  }

  void _onDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (_dragExtent > _dismissExtent * 0.24 || velocity > 700) {
      widget.onClose();
      return;
    }
    if (OsmiumMotion.reduced(context)) {
      setState(() => _dragExtent = 0);
      return;
    }
    _dragSpring.animateWith(
      SpringSimulation(OsmiumMotion.sheetExit, _dragExtent, 0, velocity * 0.35),
    );
  }

  Future<void> _exportReceivedFile() async {
    final text = context.l10n;
    try {
      final files = await HarmonyPlatform.receivedFiles();
      if (!mounted) return;
      if (files.isEmpty) {
        widget.controller.showToast(text.noReceivedFiles);
        return;
      }
      final file = await showMiuixModalDialog<File>(
        context: context,
        title: text.exportReceivedFile,
        scrollContent: false,
        contentBuilder: (dialog) => SizedBox(
          height: MediaQuery.sizeOf(dialog).height * 0.48,
          child: ListView.builder(
            itemCount: files.length,
            itemBuilder: (context, index) {
              final file = files[index];
              return ListTile(
                title: Text(file.uri.pathSegments.last, maxLines: 2, overflow: TextOverflow.ellipsis),
                trailing: const Icon(Icons.download_outlined),
                onTap: () => Navigator.of(dialog).pop(file),
              );
            },
          ),
        ),
      );
      if (!mounted || file == null) return;
      final saved = await HarmonyPlatform.exportFile(file);
      if (mounted && saved) widget.controller.showToast(text.receivedFileSaved);
    } catch (_) {
      if (mounted) widget.controller.showToast(text.receivedFileExportFailed);
    }
  }

  Future<void> _pickAndSendFile() async {
    if (!widget.controller.canSendFiles) return;
    await FilePermissionService.ensureFilePickerAccess(
      platformBridge: widget.controller.platformBridge,
    );
    if (!mounted || !widget.controller.canSendFiles) return;
    FilePickerResult? result;
    try {
      result = await FilePicker.platform.pickFiles();
    } catch (_) {
      widget.controller.showToast(OsmiumI18n.current.grantStorageAccess);
      return;
    }
    if (!mounted) return;
    final picked = result?.files.firstOrNull;
    if (picked == null) return;
    final path = picked.path;
    bool started = false;
    if (path != null && path.isNotEmpty) {
      started = await widget.controller.sendFile(
        File(path),
        fileName: picked.name,
      );
    } else if (picked.bytes != null) {
      started = widget.controller.sendFileBytes(picked.bytes!, picked.name);
    } else {
      widget.controller.showToast(OsmiumI18n.current.couldnTReadSelectedFile);
      return;
    }
    if (mounted && started) widget.onClose();
  }

  void _openPortMapping() {
    widget.onClose();
    widget.onOpenPortMapping?.call();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    final isLandscape = size.width > size.height;
    final panelWidth = _panelWidth(size);
    final portraitMaxHeight = _portraitMaxHeight(size, pad);
    final extent = isLandscape ? panelWidth : portraitMaxHeight;

    return AnimatedBuilder(
      animation: Listenable.merge([_slide, _dragSpring]),
      builder: (context, child) {
        final t = _slide.value.clamp(0.0, 1.0);
        if (t == 0 && _dragExtent <= 0) return const SizedBox.shrink();
        final curve = _slide.status == AnimationStatus.reverse
            ? OsmiumMotion.exitCurve
            : OsmiumMotion.pushCurve;
        final eased = curve.transform(t).clamp(0.0, 1.0);
        final offset = (1 - eased) * extent;
        final dx = isLandscape ? offset + _dragExtent : 0.0;
        final dy = isLandscape ? 0.0 : offset + _dragExtent;
        return IgnorePointer(
          ignoring: t < 0.02 && _dragExtent <= 0,
          child: Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onClose,
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: 0.34 * eased),
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: isLandscape ? widget.railInset : 0,
                bottom: isLandscape ? 0 : widget.railInset,
                child: ClipRect(
                  child: Align(
                    alignment: isLandscape
                        ? Alignment.centerRight
                        : Alignment.bottomCenter,
                    child: Transform.translate(
                      offset: Offset(dx, dy),
                      child: GestureDetector(
                        onTap: () {},
                        onHorizontalDragUpdate: isLandscape
                            ? _onDragUpdate
                            : null,
                        onHorizontalDragEnd: isLandscape ? _onDragEnd : null,
                        onVerticalDragUpdate: isLandscape
                            ? null
                            : _onDragUpdate,
                        onVerticalDragEnd: isLandscape ? null : _onDragEnd,
                        child: child,
                      ),
                    ),
                  ),
                ),
              ),
              AnimatedSwitcher(
                duration: OsmiumMotion.durationOr(context, OsmiumMotion.small),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(
                    scale: Tween<double>(begin: 0.94, end: 1).animate(animation),
                    child: child,
                  ),
                ),
                child: switch (_confirm) {
                  null => const SizedBox.shrink(),
                  final pending => _PowerConfirm(
                    key: ValueKey(pending),
                    pending: pending,
                    hostName: widget.signals.hostName.value,
                    onCancel: () => setState(() => _confirm = null),
                    onConfirm: () {
                      if (_confirm != pending) return;
                      OsmiumHaptics.confirm();
                      widget.onPowerAction?.call(pending.name);
                      setState(() => _confirm = null);
                      widget.onClose();
                    },
                  ),
                },
              ),
            ],
          ),
        );
      },
      child: ListenableBuilder(
        listenable: widget.signals.revision,
        builder: (context, _) {
          return SizedBox(
            width: isLandscape ? panelWidth : double.infinity,
            height: isLandscape ? double.infinity : null,
            child: ConstrainedBox(
              constraints: isLandscape
                  ? const BoxConstraints.expand()
                  : BoxConstraints(maxHeight: portraitMaxHeight),
              child: SessionPanelShell(
                surfaceKey: ControlPanelSheet.surfaceKey,
                docked: true,
                isLandscape: isLandscape,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    isLandscape ? pad.top + 12 : 8,
                    16,
                    0,
                  ),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    child: switch (_page) {
                      _PanelPage.main => _buildMainPage(isLandscape, pad),
                      _PanelPage.more => _buildMorePage(isLandscape, pad),
                      _PanelPage.networkDetail => _NetworkDetailPage(
                        key: const ValueKey('panel-network-detail'),
                        controller: widget.controller,
                        signals: widget.signals,
                        settings: widget.settings,
                        isLandscape: isLandscape,
                        pad: pad,
                        onBack: () =>
                            setState(() => _page = _networkDetailOrigin),
                      ),
                    },
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// Main page (matching Image 8).
  Widget _buildMainPage(bool isLandscape, EdgeInsets pad) {
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final scrollView = SingleChildScrollView(
      padding: EdgeInsets.only(
        top: 6,
        bottom: (isLandscape ? pad.bottom : 0) + 18,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildQuickTilesRow(),
          if (_volumeOpen && widget.controller.audioAvailable) ...[
            const SizedBox(height: 10),
            _buildVolumeGroup(),
          ],
          if (!widget.controller.viewOnlyLocked) ...[
            SessionSectionTitle(context.l10n.controls),
            SessionGroupButton(
              icon: Icons.keyboard_alt_outlined,
              label: context.l10n.floatingKeyboard,
              onTap: () =>
                  widget.onOpenKeyboard(KeyboardOverlayMode.floatingIme),
            ),
            const SizedBox(height: 12),
            _buildKeyMappingCard(isZh),
            const SizedBox(height: 12),
            _buildControlModeCard(isZh),
          ],
          SessionSectionTitle(context.l10n.display),
          _buildDisplayGroup(),
        ],
      ),
    );

    return Column(
      key: const ValueKey('panel-main'),
      mainAxisSize: isLandscape ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!isLandscape) ...[
          Center(
            child: Container(
              width: 34,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.24),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        _buildStatusHeader(isZh),
        const SizedBox(height: 10),
        if (isLandscape)
          Expanded(child: scrollView)
        else
          Flexible(child: scrollView),
      ],
    );
  }

  Widget _buildStatusHeader(bool isZh) {
    final encrypted = widget.settings.enableEncryption;
    final privacyActive = widget.controller.hostStatus.privacyScreenActive;
    final tint = privacyActive
        ? const Color(0xFF4ADE80)
        : (encrypted ? const Color(0xFFF5A623) : OsmiumColors.dangerFgDark);

    return Row(
      children: [
        Icon(
          privacyActive
              ? Icons.verified_user_outlined
              : Icons.shield_outlined,
          size: 16,
          color: tint,
        ),
        const SizedBox(width: 6),
        Expanded(
          child: ValueListenableBuilder<String>(
            valueListenable: widget.signals.hostName,
            builder: (_, name, _) => Text(
              privacyActive
                  ? (isZh ? '隐私屏保护已开启 | $name' : 'Privacy screen on | $name')
                  : (encrypted
                        ? (isZh
                              ? '端到端加密连接 | $name'
                              : 'Encrypted | $name')
                        : (isZh
                              ? '未启用端到端加密 | $name'
                              : 'Unencrypted | $name')),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: OsmiumTheme.fontFamily,
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: tint,
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Horizontal scrollable row of square quick-action tiles matching Image 8
  /// ("退出远控", "旋转屏幕", "声音", "仅观看", "刷新画面", "更多").
  Widget _buildQuickTilesRow() {
    final ctrl = widget.controller;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final items = <Widget>[
      SizedBox(
        width: 72,
        child: SessionQuickTile(
          icon: Icons.logout_rounded,
          label: context.l10n.endSession,
          danger: true,
          onTap: widget.onDisconnect,
        ),
      ),
      if (Platform.isAndroid)
        SizedBox(
          width: 72,
          child: SessionQuickTile(
            icon: Icons.picture_in_picture_alt_rounded,
            label: context.l10n.remoteFloatWindow,
            active: _openingFloatingWindow,
            onTap: ctrl.canOpenFloatingWindow && !_openingFloatingWindow
                ? _openFloatingWindow
                : null,
          ),
        ),
      SizedBox(
        width: 72,
        child: SessionQuickTile(
          icon: Icons.screen_rotation_rounded,
          label: switch (ctrl.orientationMode) {
            1 => context.l10n.portrait,
            2 => context.l10n.landscape,
            _ => isZh ? '旋转屏幕' : context.l10n.languageSystem,
          },
          active: ctrl.orientationMode != 0,
          onTap: ctrl.cycleOrientation,
        ),
      ),
      SizedBox(
        width: 72,
        child: SessionQuickTile(
          icon: ctrl.audioMuted
              ? Icons.volume_off_rounded
              : Icons.volume_up_rounded,
          label: context.l10n.sound,
          active: !ctrl.audioMuted,
          onTap: ctrl.audioAvailable ? ctrl.toggleMute : null,
          onLongPress: ctrl.audioAvailable
              ? () => setState(() => _volumeOpen = !_volumeOpen)
              : null,
        ),
      ),
      SizedBox(
        width: 72,
        child: SessionQuickTile(
          icon: ctrl.viewOnly
              ? Icons.visibility_rounded
              : Icons.visibility_outlined,
          label: context.l10n.viewOnly,
          active: ctrl.viewOnly,
          onTap: ctrl.viewOnlyLocked ? null : ctrl.toggleViewOnly,
        ),
      ),
      if (!ctrl.viewOnlyLocked)
        SizedBox(
          width: 72,
          child: SessionQuickTile(
            icon: Icons.terminal_rounded,
            label: context.l10n.termTitle,
            onTap: ctrl.terminalLink == null ? null : () {
              final navigator = Navigator.of(context);
              widget.onClose();
              unawaited(openMobileTerminal(navigator.context, ctrl));
            },
          ),
        ),
      SizedBox(
        width: 72,
        child: SessionQuickTile(
          icon: Icons.draw_outlined,
          label: context.l10n.inkMode,
          active: ctrl.inkBoard.active,
          onTap: () {
            widget.onClose();
            ctrl.inkBoard.start();
          },
        ),
      ),
      SizedBox(
        width: 72,
        child: SessionQuickTile(
          icon: Icons.refresh_rounded,
          label: context.l10n.refreshPicture,
          onTap: () {
            ctrl.requestIdr();
            widget.onClose();
          },
        ),
      ),
      SizedBox(
        width: 72,
        child: SessionQuickTile(
          icon: Icons.more_horiz_rounded,
          label: context.l10n.more,
          onTap: () => setState(() => _page = _PanelPage.more),
        ),
      ),
    ];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      child: Row(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(width: 9),
            items[i],
          ],
        ],
      ),
    );
  }

  Widget _buildVolumeGroup() {
    final ctrl = widget.controller;
    return SessionGroup(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
      children: [
        SessionSliderRow(
          label: OsmiumStrings.volume,
          valueText: ctrl.audioMuted
              ? OsmiumStrings.muted
              : '${(ctrl.audioVolume * 100).round()}%',
          value: ctrl.audioVolume,
          min: 0,
          max: 1,
          onChanged: ctrl.setAudioVolume,
        ),
      ],
    );
  }

  /// Key Mapping toggle card matching Image 8 ("[A] 启用按键映射  [switch]").
  /// Tapping opens the hot-switch Control Scheme overlay.
  Widget _buildKeyMappingCard(bool isZh) {
    final presetName = widget.activeTouchPresetName?.trim() ?? '';
    final change = widget.onTouchEnabledChanged;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      decoration: BoxDecoration(
        color: OsmiumColors.sessionCardFill.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: change == null ? null : () => change(!widget.touchEnabled),
            child: SessionToggleRow(
              label: isZh ? '启用按键映射' : context.l10n.touchLayoutTitle,
              value: widget.touchEnabled,
              onChanged: change ?? (_) {},
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 190),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: widget.touchEnabled
                ? Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: SessionGroupButton(
                      icon: Icons.swap_horiz,
                      label: [context.l10n.switchMapping, if (presetName.isNotEmpty) presetName].join(' - '),
                      onTap: () {
                        OsmiumHaptics.selection();
                        widget.onClose();
                        (widget.onOpenTouchSchemePicker ?? widget.onOpenTouchEditor)?.call();
                      },
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  Widget _inputBackendSelector(RemoteSessionController ctrl) {
    return ValueListenableBuilder<HostSessionStatusDto>(
      valueListenable: widget.signals.hostStatus,
      builder: (context, host, _) {
        final input = host.inputBackend;
        if (input == null || host.extendedDisplay) return const SizedBox.shrink();
        final text = context.l10n;
        final showMaestro =
            ctrl.supportsHidMaestro && input.hidMaestroAvailable != null;
        String label(RemoteInputBackend mode) => switch (mode) {
          RemoteInputBackend.user => text.inputSystem,
          RemoteInputBackend.usbIp => text.inputDriver,
          RemoteInputBackend.hidMaestro => text.inputHidMaestro,
        };
        final restriction = switch (input) {
          _ when !input.allowed => text.inputDriverNotAllowed,
          _ when input.restricted => text.inputDriverRestricted,
          _ => null,
        };
        final hint = restriction ?? switch (input.status) {
          1 => text.inputDriverPreparing,
          2 when input.failedBackend == RemoteInputBackend.hidMaestro.wireValue =>
            text.inputHidMaestroFallback,
          3 => text.inputDriverUnavailable,
          _ when !input.installed && input.hidMaestroAvailable != true =>
            text.inputDriverMissing,
          _ => null,
        };
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _LabeledRow(
              label: text.inputBackend,
              labelWidth: 72,
              help: text.inputModeHelp,
              child: MobileOptionDropdown<RemoteInputBackend>(
                options: [
                  RemoteInputBackend.user,
                  if (showMaestro) RemoteInputBackend.hidMaestro,
                  RemoteInputBackend.usbIp,
                ],
                value: input.selected,
                labelFor: label,
                darkPopup: true,
                anchorBuilder: (open) => SessionGroupButton(
                  icon: Icons.expand_more_rounded,
                  label: label(input.selected),
                  onTap: open,
                ),
                onSelected: (backend) {
                  if (backend != RemoteInputBackend.user && restriction != null) {
                    ctrl.showToast(restriction);
                    return;
                  }
                  if (backend == RemoteInputBackend.hidMaestro &&
                      input.hidMaestroAvailable != true) {
                    ctrl.showToast(text.inputHidMaestroDisabled);
                    return;
                  }
                  if (backend == RemoteInputBackend.usbIp && !input.installed) {
                    ctrl.showToast(text.inputDriverMissing);
                    return;
                  }
                  ctrl.selectInputBackend(backend);
                },
              ),
            ),
            if (hint != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  hint,
                  style: TextStyle(
                    fontFamily: OsmiumTheme.fontFamily,
                    fontSize: 12,
                    color: Colors.white.withValues(alpha: 0.78),
                  ),
                ),
              ),
            _panelDivider(),
          ],
        );
      },
    );
  }

  /// Split-tab Control Mode card matching Image 8 ("屏幕触控" | "鼠标指针").
  Widget _buildControlModeCard(bool isZh) {
    final s = widget.settings;
    final ctrl = widget.controller;
    final isDirect = s.controlMode == ControlMode.directTouch;

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: OsmiumColors.sessionCardFill.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top split full-bleed blue/dark header tabs (exact Image 8 look)
          SizedBox(
            height: 48,
            child: Row(
              children: [
                Expanded(
                  child: _SplitCardTab(
                    label: context.l10n.screenTouch,
                    selected: isDirect,
                    onTap: () {
                      if (!isDirect) {
                        widget.onSettingsChanged(
                          s.copyWith(controlMode: ControlMode.directTouch),
                        );
                      }
                    },
                  ),
                ),
                Expanded(
                  child: _SplitCardTab(
                    label: context.l10n.mousePointer,
                    selected: !isDirect,
                    onTap: () {
                      if (isDirect) {
                        widget.onSettingsChanged(
                          s.copyWith(controlMode: ControlMode.precisionMouse),
                        );
                      }
                    },
                  ),
                ),
              ],
            ),
          ),

          // Inner controls
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SessionToggleRow(
                  label: context.l10n.touchRipples,
                  value: s.touchRipples,
                  onChanged: (value) => widget.onSettingsChanged(s.copyWith(touchRipples: value)),
                ),
                if (ctrl.supportsInputBackendSelection) _inputBackendSelector(ctrl),
                if (isDirect) ...[
                  SessionToggleRow(
                    label: context.l10n.pinchToZoom,
                    subtitle: isZh
                        ? '支持双指捏合缩放与滚动画面，便捷定位桌面细节。'
                        : 'Pinch to zoom and scroll smoothly with two fingers.',
                    value: s.pinchZoomEnabled,
                    onChanged: (v) => widget.onSettingsChanged(
                      s.copyWith(pinchZoomEnabled: v),
                    ),
                  ),
                  _panelDivider(),
                  SessionToggleRow(
                    label: isZh ? '虚拟鼠标' : context.l10n.bottomMouseBar,
                    value: s.precisionDockEnabled,
                    onChanged: (v) => widget.onSettingsChanged(
                      s.copyWith(
                        precisionDockEnabled: v,
                        controlMode: v
                            ? ControlMode.precisionMouse
                            : s.controlMode,
                      ),
                    ),
                  ),
                  _panelDivider(),
                  SessionToggleRow(
                    label: context.l10n.autoShowKeyboard,
                    value: s.autoShowIme,
                    onChanged: (v) =>
                        widget.onSettingsChanged(s.copyWith(autoShowIme: v)),
                  ),
                ] else ...[
                  SessionToggleRow(
                    label: isZh ? '虚拟鼠标' : context.l10n.bottomMouseBar,
                    value: s.precisionDockEnabled,
                    onChanged: (v) => widget.onSettingsChanged(
                      s.copyWith(precisionDockEnabled: v),
                    ),
                  ),
                  _panelDivider(),
                  SessionToggleRow(
                    label: context.l10n.magnifier,
                    value: s.precisionMagnifierEnabled,
                    onChanged: (v) => widget.onSettingsChanged(
                      s.copyWith(precisionMagnifierEnabled: v),
                    ),
                  ),
                  _panelDivider(),
                  SessionToggleRow(
                    label: context.l10n.precisionMouseAcceleration,
                    value: s.precisionMouseAccelerationEnabled,
                    onChanged: (v) => widget.onSettingsChanged(
                      s.copyWith(precisionMouseAccelerationEnabled: v),
                    ),
                  ),
                  _panelDivider(),
                  SessionSliderRow(
                    label: context.l10n.pointerSpeed,
                    valueText: '${s.cursorSensitivity.toStringAsFixed(2)}x',
                    value: s.cursorSensitivity,
                    min: 0.4,
                    max: 2.5,
                    onChanged: (v) => widget.onSettingsChanged(
                      s.copyWith(cursorSensitivity: v),
                    ),
                  ),
                  if (ctrl.canChooseCursorSize)
                    _LabeledRow(
                      label: context.l10n.pointerSizeSource,
                      child: SessionSegmented(
                        labels: [
                          context.l10n.pointerSizeHost,
                          context.l10n.pointerSizeController,
                        ],
                        selected: s.cursorSizeMode.index,
                        onSelect: (index) => widget.onSettingsChanged(
                          s.copyWith(
                            cursorSizeMode: CursorSizeMode.values[index],
                          ),
                        ),
                      ),
                    ),
                  if (ctrl.canChooseCursorSize &&
                      s.cursorSizeMode == CursorSizeMode.controller)
                    SessionSliderRow(
                      label: context.l10n.pointerSize,
                      valueText: '${(s.cursorScale * 100).round()}%',
                      value: s.cursorScale,
                      min: OsmiumSettings.minCursorScale,
                      max: OsmiumSettings.maxCursorScale,
                      onChanged: (v) => widget.onSettingsChanged(
                        s.copyWith(cursorScale: v),
                      ),
                    ),
                  _panelDivider(),
                  SessionToggleRow(
                    label: context.l10n.captureExternalMouse,
                    value: ctrl.pointerCaptureActive,
                    onChanged: (_) => ctrl.togglePointerCapture(),
                  ),
                  if (ctrl.pointerCaptureActive)
                    SessionSliderRow(
                      label: context.l10n.externalMouseSensitivity,
                      valueText:
                          '${s.capturedMouseSensitivity.toStringAsFixed(2)}x',
                      value: s.capturedMouseSensitivity,
                      min: 0.4,
                      max: 2.5,
                      onChanged: (v) => widget.onSettingsChanged(
                        s.copyWith(capturedMouseSensitivity: v),
                      ),
                    ),
                ],
                _panelDivider(),
                SessionSliderRow(
                  label: context.l10n.externalScrollSensitivity,
                  valueText: '${(s.externalScrollSensitivity * 100).round()}%',
                  value: s.externalScrollSensitivity,
                  min: OsmiumSettings.minExternalScrollSensitivity,
                  max: OsmiumSettings.maxExternalScrollSensitivity,
                  onChanged: (v) => widget.onSettingsChanged(
                    s.copyWith(externalScrollSensitivity: v),
                  ),
                ),
                _panelDivider(),
                SessionSliderRow(
                  label: OsmiumStrings.lookSpeed,
                  valueText: '${s.gameLookSpeed.toStringAsFixed(2)}x',
                  value: s.gameLookSpeed,
                  min: 0.4,
                  max: 3.0,
                  onChanged: (v) =>
                      widget.onSettingsChanged(s.copyWith(gameLookSpeed: v)),
                ),
                SessionSliderRow(
                  label: OsmiumStrings.lookSensitivity,
                  valueText: '${s.gameLookSensitivity.toStringAsFixed(2)}x',
                  value: s.gameLookSensitivity,
                  min: 0.4,
                  max: 2.5,
                  onChanged: (v) => widget.onSettingsChanged(
                    s.copyWith(gameLookSensitivity: v),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _streamDisplayRow<T extends Object>({
    required String label,
    required StreamDisplayOptions<T> options,
    required String Function(T) fixedLabel,
    required ValueChanged<StreamDisplayOption<T>> onSelect,
  }) => _LabeledRow(
    label: label,
    child: MobileOptionDropdown<StreamDisplayOption<T>>(
      options: options.choices,
      value: options.selected,
      labelFor: (option) => streamDisplayOptionLabel(context, option, fixedLabel),
      onSelected: onSelect,
      darkPopup: true,
      anchorBuilder: (open) => SessionGroupButton(
        icon: Icons.expand_more_rounded,
        label: streamDisplayOptionLabel(context, options.selected, fixedLabel),
        onTap: open,
      ),
    ),
  );

  Future<void> _configureSuperScreen() async {
    final ctrl = widget.controller;
    final display = ctrl.superScreen;
    if (display == null || !ctrl.canChangeSuperScreen) return;
    if (!display.ready || ctrl.hostStatus.requiresSecureDesktopInput) {
      ctrl.showToast(!display.ready ? context.l10n.superScreenDriver : context.l10n.superScreenRestricted);
      return;
    }
    final request = ctrl.request;
    final mode = await showSuperScreenDialog(context, display);
    if (!mounted || mode == null || request != ctrl.request) return;
    ctrl.setSuperScreen(mode.width, mode.height, mode.hz);
  }

  Widget _buildDisplayGroup() {
    final s = widget.settings;
    final ctrl = widget.controller;
    final displays = ctrl.hostStatus.displays;
    final screen = ctrl.superScreen;
    final extendedDisplay = widget.onChangeExtendedDisplayResolution != null;
    final applyVideo = widget.onSettingsChanged;

    return SessionGroup(
      children: [
        if (screen != null) ...[
          _LabeledRow(
            label: context.l10n.superScreen,
            labelWidth: 82,
            child: SessionGroupButton(
              icon: Icons.desktop_windows_outlined,
              label: ctrl.superScreenPending
                  ? context.l10n.superScreenPending
                  : screen.exclusive
                      ? '${screen.width}×${screen.height} - ${screen.refreshRate} Hz'
                      : context.l10n.superScreenStart,
              onTap: ctrl.canChangeSuperScreen ? _configureSuperScreen : null,
            ),
          ),
          if (screen.exclusive)
            SessionGroupButton(
              icon: Icons.close_rounded,
              label: context.l10n.superScreenExit,
              onTap: ctrl.canChangeSuperScreen ? () => ctrl.setSuperScreen(0, 0, 0) : null,
            ),
          _panelDivider(),
        ],
        if (displays.length > 1)
          _LabeledRow(
            label: context.l10n.display2,
            child: ValueListenableBuilder<DisplaySwitchState?>(
              valueListenable: ctrl.displaySwitch,
              builder: (_, change, _) => SessionSegmented(
                labels: [for (final d in displays) '${d.index + 1}'],
                selected: displays.indexWhere(
                  (d) => d.index == (change != null && !change.ready
                      ? change.target
                      : ctrl.hostStatus.activeDisplayIndex),
                ),
                onSelect: (i) => ctrl.switchDisplay(displays[i].index),
              ),
            ),
          ),
        if (ctrl.hostDisplayScale case final display?)
          _LabeledRow(
            label: context.l10n.hostDisplayScale,
            labelWidth: 122,
            child: MobileOptionDropdown<int>(
              options: ctrl.canChangeHostDisplayScale
                  ? display.options
                  : const [],
              value: display.current,
              labelFor: (scale) => '$scale%',
              onSelected: (scale) => ctrl.setHostDisplayScale(display, scale),
              darkPopup: true,
              anchorBuilder: (open) => SessionGroupButton(
                icon: Icons.expand_more_rounded,
                label: '${display.current}%',
                onTap: open,
              ),
            ),
          ),
        _LabeledRow(
          label: OsmiumStrings.screenRatio,
          child: SessionSegmented(
            labels: OsmiumStrings.displayModes,
            selected: DisplayMode.values.indexOf(s.displayMode),
            onSelect: (i) => widget.onSettingsChanged(
              s.copyWith(displayMode: DisplayMode.values[i]),
            ),
          ),
        ),
        if (widget.onChangeExtendedDisplayResolution case final change?) ...[
          _LabeledRow(
            label: context.l10n.extendedDisplayResolution,
            child: TextButton(
              onPressed: ctrl.phase == SessionPhase.streaming ? change : null,
              child: Text(
                ctrl.phase == SessionPhase.streaming
                    ? '${ctrl.hostStatus.nativeWidth}×${ctrl.hostStatus.nativeHeight}'
                    : context.l10n.extendedDisplayChange,
              ),
            ),
          ),
          if (widget.onToggleExtendedDisplayOrientation case final rotate?)
            _LabeledRow(
              label: context.l10n.extDisplayOrientationLabel,
              child: TextButton.icon(
                onPressed:
                    ctrl.phase == SessionPhase.streaming ? rotate : null,
                icon: const Icon(Icons.screen_rotation_rounded, size: 16),
                label: Text(context.l10n.extDisplayRotate),
              ),
            ),
        ],
        if (screen?.exclusive != true) ...[
          _streamDisplayRow(
            label: context.l10n.streamResolution,
            options: s.streamResolutionOptions(extendedDisplay: extendedDisplay),
            fixedLabel: streamResolutionLabel,
            onSelect: (option) =>
                applyVideo(widget.settings.withStreamResolution(option)),
          ),
          _streamDisplayRow(
            label: context.l10n.frameRate,
            options: s.streamFrameRateOptions(extendedDisplay: extendedDisplay),
            fixedLabel: streamFrameRateLabel,
            onSelect: (option) =>
                applyVideo(widget.settings.withStreamFrameRate(option)),
          ),
        ],
        _panelDivider(),
        SessionToggleRow(
          label: context.l10n.autoBitrate,
          value: s.autoBitrate,
          onChanged: (v) => applyVideo(
            s.copyWith(
              autoBitrate: v,
              desiredBitrateKbps: v
                  ? null
                  : ctrl.videoBitrateKbps.clamp(2000, s.maxBitrateKbps),
            ),
          ),
        ),
        SessionToggleRow(
          label: context.l10n.unlock500MbpsCap,
          value: s.unlockBitrate,
          onChanged: (v) {
            final cap = v
                ? OsmiumSettings.unlockedMaxBitrateKbps
                : OsmiumSettings.defaultMaxBitrateKbps;
            applyVideo(
              s.copyWith(
                unlockBitrate: v,
                desiredBitrateKbps: s.desiredBitrateKbps.clamp(2000, cap),
              ),
            );
          },
        ),
        if (!s.autoBitrate && ctrl.relayToggleIsOn)
          Wrap(
            spacing: 6,
            children: [
              for (final mbps in const [4, 8, 12, 16])
                ChoiceChip(
                  label: Text('$mbps Mbps'),
                  showCheckmark: false,
                  selected: s.desiredBitrateKbps == mbps * 1000,
                  onSelected: (_) => applyVideo(s.copyWith(desiredBitrateKbps: mbps * 1000)),
                ),
            ],
          ),
        if (!s.autoBitrate)
          SessionSliderRow(
            label: context.l10n.bitrate,
            valueText:
                '${(s.desiredBitrateKbps.clamp(2000, s.maxBitrateKbps) / 1000).toStringAsFixed(0)} Mbps',
            value: (s.desiredBitrateKbps / 1000.0).clamp(2.0, s.maxBitrateMbps),
            min: 2.0,
            max: s.maxBitrateMbps,
            onChanged: (v) =>
                applyVideo(s.copyWith(desiredBitrateKbps: v.round() * 1000)),
          ),
        if (usesAndroidVideoPolicy)
          _LabeledRow(
            label: 'HDR',
            child: Text(
              isHarmonyOS ? context.l10n.harmonySdrHint : context.l10n.androidHdrToneMapping,
              style: TextStyle(
                fontFamily: OsmiumTheme.fontFamily,
                fontSize: 12,
                color: Colors.white.withValues(alpha: 0.68),
              ),
            ),
          )
        else
          SessionToggleRow(
            label: 'HDR',
            value: s.enableHdr,
            onChanged: (v) => applyVideo(s.copyWith(enableHdr: v)),
          ),
        SessionToggleRow(
          label: 'YUV 4:4:4',
          subtitle: s.enableYuv444 && ctrl.stats.yuv420FallbackActive
              ? context.l10n.yuv420DecodeFallback
              : null,
          value: s.enableYuv444,
          onChanged: (v) => applyVideo(s.copyWith(enableYuv444: v)),
        ),
        _LabeledRow(
          label: 'OSD',
          child: SessionSegmented(
            labels: [
              context.l10n.off,
              context.l10n.compact,
              context.l10n.standard,
              context.l10n.detailed,
            ],
            selected: OsdLevel.values.indexOf(s.osdLevel),
            onSelect: (i) => widget.onSettingsChanged(
              s.copyWith(osdLevel: OsdLevel.values[i]),
            ),
          ),
        ),
        SessionToggleRow(
          label: context.l10n.networkOsd,
          value: s.showNetworkOsd,
          onChanged: (value) => widget.onSettingsChanged(
            s.copyWith(showNetworkOsd: value),
          ),
        ),
        SessionToggleRow(
          label: context.l10n.lockOsdPosition,
          value: s.osdPositionLocked,
          onChanged: (locked) => widget.onSettingsChanged(
            widget.settings.copyWith(osdPositionLocked: locked),
          ),
        ),
        if (s.showNetworkOsd)
          _LabeledRow(
            label: context.l10n.networkOsdSize,
            child: SessionSegmented(
              labels: [
                context.l10n.networkOsdSmall,
                context.l10n.networkOsdMedium,
                context.l10n.networkOsdLarge,
              ],
              selected: s.networkOsdSize.index,
              onSelect: (i) => widget.onSettingsChanged(
                s.copyWith(networkOsdSize: NetworkOsdSize.values[i]),
              ),
            ),
          ),
        const SizedBox(height: 8),
        SessionGroupButton(
          icon: Icons.monitor_heart_outlined,
          label: context.l10n.viewDetailedStats,
          onTap: () => setState(() {
            _networkDetailOrigin = _PanelPage.main;
            _page = _PanelPage.networkDetail;
          }),
        ),
      ],
    );
  }

  Future<void> _openFloatingWindow() async {
    final ctrl = widget.controller;
    final texture = ctrl.textureId;
    if (_openingFloatingWindow || texture == null || !ctrl.canOpenFloatingWindow) return;
    bool current() => mounted && widget.visible && ctrl == widget.controller &&
        ctrl.textureId == texture && ctrl.canOpenFloatingWindow;
    setState(() => _openingFloatingWindow = true);
    try {
      final bridge = ctrl.platformBridge;
      if (!await bridge.floatingPermission()) {
        if (!mounted || !current()) return;
        final allow = await showMiuixConfirmDialog(
          context: context,
          title: context.l10n.remoteFloatPermission,
          message: context.l10n.remoteFloatPermissionHint,
          confirmLabel: context.l10n.remoteFloatOpenSettings,
          cancelLabel: context.l10n.actionCancel,
        );
        if (!allow || !current()) return;
        if (!await bridge.floatingPermission(request: true)) {
          if (mounted && current()) showMiuixToast(context, context.l10n.remoteFloatDenied);
          return;
        }
      }
      if (!current()) return;
      final size = widget.signals.video.value.size;
      final opened = await ctrl.openFloatingWindow(texture, size.width.round(), size.height.round());
      if (!mounted || ctrl != widget.controller || ctrl.textureId != texture) return;
      if (opened) {
        widget.onClose();
      } else {
        showMiuixToast(context, context.l10n.remoteFloatFailed);
      }
    } finally {
      if (mounted) setState(() => _openingFloatingWindow = false);
    }
  }

  Future<void> _changeSignOut(bool value) async {
    final ctrl = widget.controller;
    if (!ctrl.canSetSignOutAfterSession) return;
    if (value && !await showMiuixConfirmDialog(
      context: context,
      title: context.l10n.sessionSignOut,
      message: context.l10n.sessionSignOutConfirm,
      cancelLabel: context.l10n.actionCancel,
      confirmLabel: context.l10n.actionConfirm,
      destructive: true,
    )) {
      return;
    }
    if (mounted && widget.controller == ctrl) ctrl.setSignOutAfterSession(value);
  }

  Future<void> _configureLockPin() async {
    final ctrl = widget.controller;
    final store = ctrl.lockPinStore;
    if (store == null || !ctrl.canConfigureLockPin) return;
    ctrl.cancelLockPin();
    final l10n = context.l10n;
    try {
      final saved = await store.hasPin();
      final paused = saved && await store.isPaused();
      if (!mounted || !ctrl.canConfigureLockPin) return;
      final result = await showMiuixInputDialog(
        context: context,
        title: l10n.lockPin,
        summary: paused
            ? l10n.lockPinPaused
            : saved
            ? l10n.lockPinEnabled
            : l10n.lockPinHint,
        initialValue: '',
        obscureText: true,
        keyboardType: TextInputType.number,
        confirmLabel: l10n.lockPinSave,
        extraActionLabel: saved ? l10n.actionDelete : null,
        hintText: l10n.lockPinDigits,
        validator: (pin) => LockPinStore.valid(pin) ? null : l10n.lockPinDigits,
      );
      if (result == null || !mounted || !ctrl.canConfigureLockPin) return;
      if (result.isEmpty) {
        await store.remove();
      } else {
        await store.save(result);
      }
      if (mounted && store.current) {
        ctrl.showToast(result.isEmpty ? l10n.lockPinRemoved : l10n.lockPinSaved);
      }
    } catch (_) {
      if (mounted) ctrl.showToast(l10n.lockPinStorageError);
    }
  }

  /// "更多" sub-panel matching Image 7: `<` back + centered "更多" header +
  /// stacked charcoal rounded action cards.
  Widget _buildMorePage(bool isLandscape, EdgeInsets pad) {
    final ctrl = widget.controller;
    final canPower = widget.onPowerAction != null && !ctrl.viewOnly && !ctrl.isExtendedDisplay;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';

    void sendAndClose(int code) {
      ctrl.sendSystemAction(code);
      widget.onClose();
    }

    final scrollView = SingleChildScrollView(
      padding: EdgeInsets.only(
        top: 6,
        bottom: (isLandscape ? pad.bottom : 0) + 18,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Card 1: File Transfer (Image 7)
          if (ctrl.canSendFiles)
            _MoreActionCard(
              icon: Icons.drive_file_move_outlined,
              title: isZh ? '文件传输' : context.l10n.sendFile,
              onTap: _pickAndSendFile,
            ),
          if (isHarmonyOS)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _MoreActionCard(
                icon: Icons.file_download_outlined,
                title: context.l10n.exportReceivedFile,
                onTap: _exportReceivedFile,
              ),
            ),
          ValueListenableBuilder<AuxTransferProgressEvent?>(
            valueListenable: widget.signals.transfer,
            builder: (_, progress, _) {
              if (progress == null) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 8),
                child: _TransferProgress(progress: progress),
              );
            },
          ),
          const SizedBox(height: 10),

          // Card 2: Network Status with live ms (Image 7)
          ValueListenableBuilder<SessionStatsSnapshot>(
            valueListenable: widget.signals.osdStats,
            builder: (_, stats, _) => _MoreActionCard(
              icon: Icons.language_rounded,
              title: context.l10n.networkOsdTitle,
              trailingText: stats.rttMs > 0 ? '${stats.rttMs} ms' : '--',
              onTap: () => setState(() {
                _networkDetailOrigin = _PanelPage.more;
                _page = _PanelPage.networkDetail;
              }),
            ),
          ),
          const SizedBox(height: 10),

          // Card 3: Relay mode switch with description (Image 7)
          ListenableBuilder(
            listenable: ctrl,
            builder: (context, _) => _MoreSwitchCard(
              icon: Icons.swap_horizontal_circle_outlined,
              title: context.l10n.sessionUseRelay,
              subtitle: ctrl.isLanVideo
                  ? context.l10n.sessionLanDirectOnlyHint
                  : ctrl.relaySwitchPending
                      ? ctrl.leavingRelay
                          ? context.l10n.sessionDirectSwitching
                          : context.l10n.sessionRelaySwitching
                      : context.l10n.sessionUseRelayHint,
              value: ctrl.relayToggleIsOn,
              onChanged: ctrl.relaySwitchPending || ctrl.isLanVideo
                  ? null
                  : (value) => unawaited(ctrl.setRelayPreferred(value)),
            ),
          ),
          const SizedBox(height: 10),
          if (ctrl.engine.supportsDirectRecovery &&
              ctrl.settings.connectionMode == RemoteConnectionMode.auto)
            ListenableBuilder(
              listenable: ctrl,
              builder: (context, _) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _MoreSwitchCard(
                  icon: Icons.alt_route_rounded,
                  title: context.l10n.sessionAutomaticRelayFallback,
                  subtitle: ctrl.isLanVideo
                      ? context.l10n.sessionLanDirectOnlyHint
                      : context.l10n.sessionAutomaticRelayFallbackHint,
                  value: !ctrl.isLanVideo && !ctrl.videoRoutePinned && ctrl.settings.automaticRelayFallback,
                  onChanged: ctrl.isLanVideo || ctrl.videoRoutePinned
                      ? null
                      : (value) => widget.onSettingsChanged(
                            ctrl.settings.copyWith(automaticRelayFallback: value),
                          ),
                ),
              ),
            ),

          if (!ctrl.viewOnlyLocked) ...[
            // Card 4: Port Mapping (Image 7 card slot)
            _MoreActionCard(
              icon: Icons.alt_route_rounded,
              title: context.l10n.portMapping,
              onTap: _openPortMapping,
            ),
            const SizedBox(height: 10),
          ],
          if (!ctrl.viewOnly) ...[
            // Card 5: Send Clipboard
            _MoreActionCard(
              icon: Icons.content_paste_go_rounded,
              title: context.l10n.sendClipboard,
              onTap: () {
                ctrl.pushLocalClipboard();
                widget.onClose();
              },
            ),
            const SizedBox(height: 10),
          ],

          // Card 6: Audio passthrough toggles
          if (!ctrl.viewOnlyLocked) SessionGroup(
            children: [
              if (ctrl.canUseMic) ...[
                SessionToggleRow(
                  label: context.l10n.microphone,
                  subtitle: ctrl.hostStatus.micMode == HostMicMode.virtualInput
                      ? null
                      : context.l10n.micPlaybackHint,
                  value: ctrl.micEnabled,
                  onChanged: (_) => ctrl.toggleMicPassthrough(),
                ),
                _panelDivider(),
              ],
              SessionToggleRow(
                label: context.l10n.virtualAudioDevice,
                value: ctrl.virtualSpeaker,
                onChanged: (_) => ctrl.toggleVirtualSpeaker(),
              ),
              if (ctrl.hostStatus.allowPrivacyScreen) ...[
                _panelDivider(),
                SessionToggleRow(
                  label: context.l10n.privacyScreen,
                  value: ctrl.hostStatus.privacyScreenActive,
                  onChanged: (_) {
                    if (ctrl.canTogglePrivacyScreen) {
                      ctrl.togglePrivacyScreen();
                    }
                  },
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),

          // Card 7: System actions
          if (!ctrl.viewOnlyLocked && !ctrl.isExtendedDisplay) ...[
            _MoreSwitchCard(
              icon: Icons.logout_rounded,
              title: context.l10n.sessionSignOut,
              subtitle: !ctrl.canSetSignOutAfterSession
                  ? context.l10n.sessionSignOutUnavailable
                  : ctrl.signOutPending
                  ? context.l10n.sessionSignOutPending
                  : context.l10n.sessionSignOutHint,
              value: ctrl.canSetSignOutAfterSession && ctrl.signOutAfterSession,
              onChanged: ctrl.canSetSignOutAfterSession ? _changeSignOut : null,
            ),
            const SizedBox(height: 10),
          ],
          if (!ctrl.viewOnlyLocked) SessionGroup(
            padding: const EdgeInsets.all(10),
            children: [
              if (ctrl.canConfigureLockPin) ...[
                SessionGroupButton(
                  icon: Icons.pin_outlined,
                  label: context.l10n.lockPin,
                  onTap: _configureLockPin,
                ),
                const SizedBox(height: 8),
              ],
              Row(
                children: [
                  Expanded(
                    child: SessionQuickTile(
                      icon: Icons.security_rounded,
                      label: 'Ctrl+Alt+Del',
                      compact: true,
                      onTap: () => sendAndClose(1),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SessionQuickTile(
                      icon: Icons.analytics_outlined,
                      label: context.l10n.taskManager,
                      compact: true,
                      onTap: () => sendAndClose(2),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SessionQuickTile(
                      icon: Icons.lock_outline_rounded,
                      label: context.l10n.lock,
                      compact: true,
                      onTap: () => sendAndClose(3),
                    ),
                  ),
                ],
              ),
              if (canPower) const SizedBox(height: 8),
              if (canPower) Row(
                children: [
                  Expanded(
                    child: SessionGroupButton(
                      icon: Icons.restart_alt_rounded,
                      label: context.l10n.restartHost,
                      danger: true,
                      onTap: () =>
                          setState(() => _confirm = _PendingPower.restart),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SessionGroupButton(
                      icon: Icons.power_settings_new_rounded,
                      label: context.l10n.shutDown,
                      danger: true,
                      onTap: () =>
                          setState(() => _confirm = _PendingPower.shutdown),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );

    return Column(
      key: const ValueKey('panel-more'),
      mainAxisSize: isLandscape ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 38,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    OsmiumHaptics.selection();
                    setState(() => _page = _PanelPage.main);
                  },
                  child: const SizedBox(
                    width: 36,
                    height: 36,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Icon(
                        Icons.arrow_back_ios_new_rounded,
                        size: 18,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
              Text(
                context.l10n.more,
                style: const TextStyle(
                  fontFamily: OsmiumTheme.fontFamily,
                  fontSize: 16.5,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        if (isLandscape)
          Expanded(child: scrollView)
        else
          Flexible(child: scrollView),
      ],
    );
  }

  Widget _panelDivider() => Container(
    height: 0.65,
    color: Colors.white.withValues(alpha: 0.10),
  );
}

class _SplitCardTab extends StatelessWidget {
  const _SplitCardTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        OsmiumHaptics.selection();
        onTap();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 170),
        color: selected
            ? OsmiumColors.brandLight
            : OsmiumColors.sessionCardInactiveTab,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: OsmiumTheme.fontFamily,
                fontSize: 14.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected
                    ? OsmiumColors.onBrand
                    : Colors.white.withValues(alpha: 0.72),
              ),
            ),
            if (selected) ...[
              const SizedBox(height: 4),
              Container(
                width: 14,
                height: 2.5,
                decoration: BoxDecoration(
                  color: OsmiumColors.onBrand,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MoreActionCard extends StatelessWidget {
  const _MoreActionCard({
    required this.icon,
    required this.title,
    this.trailingText,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? trailingText;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        OsmiumHaptics.selection();
        onTap();
      },
      child: Container(
        height: 58,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: OsmiumColors.sessionCardFill.withValues(alpha: 0.78),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Icon(icon, size: 22, color: Colors.white.withValues(alpha: 0.92)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: OsmiumTheme.fontFamily,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w500,
                  color: Colors.white,
                ),
              ),
            ),
            if (trailingText != null) ...[
              Text(
                trailingText!,
                style: OsmiumTheme.monoStyle(
                  fontSize: 14,
                  color: Colors.white.withValues(alpha: 0.80),
                ),
              ),
              const SizedBox(width: 4),
            ],
            Icon(
              Icons.chevron_right_rounded,
              size: 19,
              color: Colors.white.withValues(alpha: 0.56),
            ),
          ],
        ),
      ),
    );
  }
}

class _MoreSwitchCard extends StatelessWidget {
  const _MoreSwitchCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: OsmiumColors.sessionCardFill.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      icon,
                      size: 21,
                      color: Colors.white.withValues(alpha: 0.92),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: OsmiumTheme.fontFamily,
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontFamily: OsmiumTheme.fontFamily,
                    fontSize: 12.5,
                    height: 1.45,
                    color: Colors.white.withValues(alpha: 0.62),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          MobileSwitch(value: value, onChanged: onChanged, darkSurface: true),
        ],
      ),
    );
  }
}

enum _PendingPower {
  restart(Icons.restart_alt_rounded),
  shutdown(Icons.power_settings_new_rounded);

  const _PendingPower(this.icon);

  final IconData icon;

  String get verb => switch (this) {
    _PendingPower.restart => OsmiumI18n.current.restart,
    _PendingPower.shutdown => OsmiumI18n.current.powerOff,
  };

  String get action => switch (this) {
    _PendingPower.restart => OsmiumI18n.current.restart,
    _PendingPower.shutdown => OsmiumI18n.current.shutDown,
  };
}

class _PowerConfirm extends StatelessWidget {
  const _PowerConfirm({
    super.key,
    required this.pending,
    required this.hostName,
    required this.onCancel,
    required this.onConfirm,
  });

  final _PendingPower pending;
  final String hostName;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final target = hostName.isEmpty ? context.l10n.remoteHost : hostName;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onCancel,
      child: ColoredBox(
        color: Colors.black.withValues(alpha: 0.36),
        child: Center(
          child: GestureDetector(
            onTap: () {},
            child: SizedBox(
              width: 296,
              child: SessionPanelShell(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 24, 20, 18),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Icon(
                        pending.icon,
                        size: 30,
                        color: OsmiumColors.dangerFgDark,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        '${pending.verb} $target？',
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: OsmiumTheme.fontFamily,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          height: 1.35,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 22),
                      Row(
                        children: [
                          Expanded(
                            child: _ConfirmButton(
                              label: context.l10n.actionCancel,
                              onTap: onCancel,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _ConfirmButton(
                              key: const ValueKey('power-confirm'),
                              label: pending.action,
                              danger: true,
                              onTap: onConfirm,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ConfirmButton extends StatelessWidget {
  const _ConfirmButton({
    super.key,
    required this.label,
    required this.onTap,
    this.danger = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: danger
              ? OsmiumColors.dangerFgDark.withValues(alpha: 0.92)
              : Colors.white.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: OsmiumTheme.fontFamily,
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: danger ? Colors.white : Colors.white.withValues(alpha: 0.92),
          ),
        ),
      ),
    );
  }
}

class _LabeledRow extends StatelessWidget {
  const _LabeledRow({
    required this.label,
    required this.child,
    this.labelWidth = 76,
    this.help,
  });

  final String label;
  final Widget child;
  final double labelWidth;
  final String? help;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontFamily: OsmiumTheme.fontFamily,
      fontSize: 13,
      color: Colors.white.withValues(alpha: 0.86),
    );
    final title = Text(label, style: style);
    final control = help == null ? child : Row(
      children: [
        Expanded(child: child),
        IconButton(
          tooltip: label,
          icon: const Icon(Icons.help_outline, size: 19, color: Colors.white70),
          onPressed: () => showMiuixAlertDialog(context: context, title: label, message: help),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: LayoutBuilder(builder: (context, constraints) {
        final measure = TextPainter(
          text: TextSpan(text: label, style: style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final width = math.max(labelWidth, measure.width.ceilToDouble());
        measure.dispose();
        if (constraints.maxWidth - width < (help == null ? 178 : 204)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [title, const SizedBox(height: 8), control],
          );
        }
        return Row(children: [
          SizedBox(width: width, child: title),
          const SizedBox(width: 12),
          Expanded(child: control),
        ]);
      }),
    );
  }
}

class _TransferProgress extends StatelessWidget {
  const _TransferProgress({required this.progress});

  final AuxTransferProgressEvent progress;

  @override
  Widget build(BuildContext context) {
    final progressColor = progress.failed
        ? OsmiumColors.dangerFgDark
        : OsmiumColors.accentOnGlass;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: OsmiumColors.sessionCardFill.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  progress.summaryName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: OsmiumTheme.fontFamily,
                    fontSize: 13,
                    color: Colors.white,
                  ),
                ),
              ),
              Text(
                progress.failed
                    ? context.l10n.failed
                    : progress.completed
                    ? context.l10n.completed
                    : '${(progress.progress * 100).round()}%',
                style: OsmiumTheme.monoStyle(
                  fontSize: 12,
                  color: progressColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          MiuixLinearProgressIndicator(
            progress: progress.progress,
            height: 4,
            colors: MiuixProgressIndicatorColors(
              foregroundColor: progressColor,
              disabledForegroundColor: const Color(0x663B82F6),
              backgroundColor: Colors.white12,
            ),
          ),
          if (progress.failed && progress.message.isNotEmpty) ...[
            const SizedBox(height: 5),
            Text(
              progress.message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: OsmiumTheme.fontFamily,
                fontSize: 11.5,
                color: OsmiumColors.dangerFgDark,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _NetworkDetailPage extends StatefulWidget {
  const _NetworkDetailPage({
    super.key,
    required this.controller,
    required this.signals,
    required this.settings,
    required this.isLandscape,
    required this.pad,
    required this.onBack,
  });

  final RemoteSessionController controller;
  final SessionSignals signals;
  final OsmiumSettings settings;
  final bool isLandscape;
  final EdgeInsets pad;
  final VoidCallback onBack;

  @override
  State<_NetworkDetailPage> createState() => _NetworkDetailPageState();
}

class _NetworkDetailPageState extends State<_NetworkDetailPage> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  String _formatElapsed(DateTime? connectedAt) {
    if (connectedAt == null) return '00:00:00';
    final totalSeconds = math.max(
      0,
      DateTime.now().difference(connectedAt).inSeconds,
    );
    final hh = (totalSeconds ~/ 3600).toString().padLeft(2, '0');
    final mm = ((totalSeconds % 3600) ~/ 60).toString().padLeft(2, '0');
    final ss = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }

  Color _latencyColor(int rttMs) {
    if (rttMs <= 0) return Colors.white.withValues(alpha: 0.45);
    if (rttMs <= 40) return const Color(0xFF4ADE80);
    if (rttMs <= 100) return const Color(0xFFF5A623);
    return OsmiumColors.dangerFgDark;
  }

  Widget _specRow(String label, String value, String sep) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              '$label$sep',
              style: TextStyle(
                fontFamily: OsmiumTheme.fontFamily,
                fontSize: 13,
                color: Colors.white.withValues(alpha: 0.58),
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: OsmiumTheme.monoStyle(
                fontSize: 13,
                color: Colors.white.withValues(alpha: 0.92),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final sep = isZh ? '：' : ': ';
    final clientOs = isHarmonyOS
        ? 'HarmonyOS'
        : Platform.isAndroid
        ? 'Android'
        : Platform.isIOS
        ? 'iOS'
        : Platform.operatingSystem;

    final body = ValueListenableBuilder<SessionStatsSnapshot>(
      valueListenable: widget.signals.osdStats,
      builder: (context, stats, _) {
        final routeLabel = switch (stats.transportRoute) {
          1 => l10n.statRouteLanDirect,
          2 => l10n.statRouteIpv6Direct,
          3 => l10n.statRouteP2pDirect,
          4 => stats.relayLocation.isNotEmpty
              ? l10n.statRouteRelayWithLocation(stats.relayLocation)
              : l10n.statRouteRelay,
          _ => '--',
        };
        final localIp = widget.controller.localIpForRoute(stats.transportRoute);
        final peerIp = widget.controller.peerIp;
        final latencyColor = _latencyColor(stats.rttMs);

        return SingleChildScrollView(
          padding: EdgeInsets.only(
            top: 6,
            bottom: (widget.isLandscape ? widget.pad.bottom : 0) + 18,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: OsmiumColors.sessionCardFill.withValues(alpha: 0.86),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.signal_cellular_alt_rounded,
                      size: 18,
                      color: latencyColor,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${l10n.statNetworkLatency}$sep${stats.rttMs > 0 ? '${stats.rttMs} ms' : '--'}',
                        style: OsmiumTheme.monoStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              SessionGroup(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                children: [
                  _specRow(
                    l10n.statFrameLatency,
                    stats.decodeTimeMs > 0
                        ? '${stats.decodeTimeMs.round()} ms'
                        : '--',
                    sep,
                  ),
                  _specRow(l10n.statFrameRate, '${stats.fps} fps', sep),
                  _specRow(
                    l10n.statBandwidth,
                    '${(stats.bitrateKbps / 1000.0).toStringAsFixed(1)} Mbps',
                    sep,
                  ),
                  _specRow(
                    l10n.statPacketLoss,
                    '${stats.packetLossPercent.toStringAsFixed(1)}%',
                    sep,
                  ),
                  _specRow(
                    l10n.statConnectionTime,
                    _formatElapsed(widget.controller.connectedAt),
                    sep,
                  ),
                  _specRow(
                    widget.settings.enableEncryption
                        ? l10n.statEncryptedChannel
                        : l10n.statTransportChannel,
                    routeLabel,
                    sep,
                  ),
                  if (stats.signalProtocol case final String protocol)
                    _specRow(l10n.statSignalProtocol, protocol, sep),
                  if (stats.relayProtocol case final String protocol)
                    _specRow(l10n.statRelayProtocol, protocol, sep),
                  if (stats.transportRoute != 4)
                    _specRow(
                      l10n.statHostIp,
                      peerIp.isNotEmpty ? peerIp : '--',
                      sep,
                    ),
                  _specRow(
                    l10n.statClientIp,
                    localIp.isNotEmpty ? localIp : '--',
                    sep,
                  ),
                  _specRow(
                    l10n.statClientVersion,
                    OsmiumConstants.protocolVersion,
                    sep,
                  ),
                  _specRow(l10n.statClientSystem, clientOs, sep),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Container(
                      height: 0.65,
                      color: Colors.white.withValues(alpha: 0.10),
                    ),
                  ),
                  _specRow(l10n.statDecoder, l10n.statHardwareDecode, sep),
                  _specRow(l10n.statCodecMode, stats.codecLabel, sep),
                  _specRow(
                    l10n.statResolution,
                    stats.videoWidth > 0 && stats.videoHeight > 0
                        ? '${stats.videoWidth}×${stats.videoHeight}'
                        : '--',
                    sep,
                  ),
                  _specRow(
                    l10n.statColorFormat,
                    '${stats.isHdr ? 'HDR10' : 'SDR'} · ${stats.isYuv444 ? 'YUV 4:4:4' : 'YUV 4:2:0'}',
                    sep,
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );

    return Column(
      mainAxisSize: widget.isLandscape ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 38,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    OsmiumHaptics.selection();
                    widget.onBack();
                  },
                  child: const SizedBox(
                    width: 36,
                    height: 36,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Icon(
                        Icons.arrow_back_ios_new_rounded,
                        size: 18,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
              Text(
                l10n.networkOsdTitle,
                style: const TextStyle(
                  fontFamily: OsmiumTheme.fontFamily,
                  fontSize: 16.5,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        if (widget.isLandscape)
          Expanded(child: body)
        else
          Flexible(child: body),
      ],
    );
  }
}
