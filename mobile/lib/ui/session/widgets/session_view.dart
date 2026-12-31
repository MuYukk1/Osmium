import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:osmium_network/remote_ink.dart';
import 'package:osmium_mobile/ui/session/ink_labels.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';

import 'package:osmium_mobile/core/constants/osmium_constants.dart';
import 'package:osmium_mobile/core/constants/osmium_strings.dart';
import 'package:osmium_mobile/core/models/host_status.dart';
import 'package:osmium_mobile/core/models/osmium_settings.dart';
import 'package:osmium_mobile/core/models/touch_key_layout.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/services/session/aux_channel.dart';
import 'package:osmium_mobile/services/session/remote_session_controller.dart';
import 'package:osmium_mobile/ui/session/widgets/connect_transition_overlay.dart';
import 'package:osmium_mobile/ui/session/widgets/control_panel_sheet.dart';
import 'package:osmium_mobile/ui/session/widgets/network_osd.dart';
import 'package:osmium_mobile/ui/session/widgets/osd_capsule.dart';
import 'package:osmium_mobile/ui/session/widgets/port_mapping_panel.dart';
import 'package:osmium_mobile/ui/session/widgets/session_rail.dart';
import 'package:osmium_mobile/ui/session/widgets/session_rail_swipe.dart';
import 'package:osmium_mobile/ui/session/widgets/session_signals.dart';
import 'package:osmium_mobile/ui/session/widgets/touch_control_layer.dart';
import 'package:osmium_mobile/ui/session/widgets/touch_key_overlay.dart';
import 'package:osmium_mobile/ui/session/widgets/touch_layout_toolbar.dart';
import 'package:osmium_mobile/ui/session/widgets/virtual_keyboard_overlay.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';

/// The remote session surface.
///
/// Everything here listens to the one [SessionSignals] value it paints, so a
/// 300 ms stats tick repaints the OSD numbers and the panel's latency pill —
/// never the page, the video texture or the touch layer.
class SessionView extends StatefulWidget {
  const SessionView({
    super.key,
    required this.controller,
    required this.signals,
    required this.settings,
    this.initialRailFolded,
    required this.panelOpen,
    required this.keyboardMode,
    required this.onOpenPanel,
    required this.onClosePanel,
    required this.onToggleControlMode,
    required this.onKeyboardModeChanged,
    required this.onSettingsChanged,
    this.onChangeExtendedDisplayResolution,
    this.onToggleExtendedDisplayOrientation,
    required this.touchButtons,
    required this.touchEnabled,
    this.onTouchEnabledChanged,
    required this.touchGameMode,
    required this.touchEditing,
    required this.onTouchButtonsChanged,
    required this.onTouchEditingChanged,
    required this.onOpenTouchEditor,
    required this.onSelectTouchButton,
    this.selectedTouchButtonId,
    this.touchEditBusy = false,
    this.onApplyTouchEditing,
    this.touchEditorOpen = false,
    this.onCloseTouchEditor,
    this.touchSchemePickerOpen = false,
    this.onOpenTouchSchemePicker,
    this.activeTouchPresetName,
    this.touchTapMode = false,
    this.onTapModeChanged,
    required this.onDisconnect,
    required this.onRetry,
    this.portMappingOpen = false,
    this.onOpenPortMapping,
    this.onPowerAction,
    this.onClosePortMapping,
  });

  final RemoteSessionController controller;
  final SessionSignals signals;
  final OsmiumSettings settings;
  final bool? initialRailFolded;
  final bool panelOpen;
  final KeyboardOverlayMode keyboardMode;
  final VoidCallback onOpenPanel;
  final VoidCallback onClosePanel;
  final VoidCallback onToggleControlMode;
  final ValueChanged<KeyboardOverlayMode> onKeyboardModeChanged;
  final ValueChanged<OsmiumSettings> onSettingsChanged;
  final VoidCallback? onChangeExtendedDisplayResolution;
  final VoidCallback? onToggleExtendedDisplayOrientation;

  /// Virtual touch buttons of the active layout (#11).
  final List<TouchButtonSpec> touchButtons;

  /// The layout is opt-in: nothing is drawn until the user enables it.
  final bool touchEnabled;
  final ValueChanged<bool>? onTouchEnabledChanged;

  /// Right-finger aim/click pad used while a virtual stick moves the player.
  final bool touchGameMode;

  /// True while the buttons can be dragged around.
  final bool touchEditing;
  final ValueChanged<List<TouchButtonSpec>> onTouchButtonsChanged;
  final ValueChanged<bool> onTouchEditingChanged;
  final VoidCallback onOpenTouchEditor;
  final ValueChanged<String?> onSelectTouchButton;
  final String? selectedTouchButtonId;
  final bool touchEditBusy;
  final VoidCallback? onApplyTouchEditing;
  final bool touchEditorOpen;
  final VoidCallback? onCloseTouchEditor;
  final bool touchSchemePickerOpen;
  final VoidCallback? onOpenTouchSchemePicker;
  final String? activeTouchPresetName;
  final bool touchTapMode;
  final ValueChanged<bool>? onTapModeChanged;
  final VoidCallback onDisconnect;
  final VoidCallback onRetry;

  /// Port mapping, a second-level page of the control panel.
  final bool portMappingOpen;
  final VoidCallback? onOpenPortMapping;
  final ValueChanged<String>? onPowerAction;
  final VoidCallback? onClosePortMapping;

  @override
  State<SessionView> createState() => _SessionViewState();
}

class _SessionViewState extends State<SessionView> with WidgetsBindingObserver {
  static bool _savedRailFolded = false;

  final _keyboardCover = ValueNotifier<KeyboardCover>((
    height: 0,
    floating: null,
  ));
  final GlobalKey _precisionDockBoundsKey = GlobalKey();
  late bool _railFolded = widget.initialRailFolded ?? _savedRailFolded;
  int _phoneImeRequest = 0;

  // The last host focus the IME came up for, and whether the IME is up only
  // because of it (so focus leaving may take it down again).
  int? _raisedForSerial;
  bool _imeRaisedByFocus = false;
  // Focus hopping between two fields passes through nothing for a poll or
  // two; the IME waits that out instead of flickering.
  Timer? _lowerTimer;
  bool _currentRoute = false;
  bool _appFocused = false;
  bool _localTextFocused = false;

  KeyboardOverlayMode get _automaticKeyboardMode => KeyboardOverlayMode.systemIme;
  bool get _physicalKeyboardActive =>
      _currentRoute &&
      _appFocused &&
      !_localTextFocused &&
      !widget.controller.viewOnly &&
      !widget.panelOpen &&
      !widget.portMappingOpen &&
      !widget.touchEditing &&
      !widget.touchEditorOpen &&
      !widget.touchSchemePickerOpen &&
      !widget.keyboardMode.usesPhoneIme &&
      widget.signals.phase.value == SessionPhase.streaming;

  @override
  void initState() {
    super.initState();
    widget.signals.phase.addListener(_onPhaseChanged);
    widget.signals.textFocus.addListener(_onTextFocus);
    widget.signals.revision.addListener(_syncPhysicalKeyboard);
    _appFocused =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addListener(_onKeyboardFocusChanged);
    HardwareKeyboard.instance.addHandler(_onHardwareKey);
  }

  bool _onHardwareKey(KeyEvent event) {
    if (!mounted || !_physicalKeyboardActive) return false;
    final spec = WinKeys.fromPhysicalKey(event.physicalKey);
    if (spec == null) return false;
    if (widget.controller.nativeKeyboardCaptureActive) {
      if (event is KeyRepeatEvent) {
        widget.controller.repeatPhysicalKey(event.physicalKey);
      }
      return true;
    }
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      widget.controller.sendPhysicalKey(event.physicalKey, spec, true);
      return true;
    }
    if (event is KeyUpEvent) {
      widget.controller.sendPhysicalKey(event.physicalKey, spec, false);
      return true;
    }
    return false;
  }

  void _syncPhysicalKeyboard() {
    widget.controller.setPhysicalKeyboardActive(_physicalKeyboardActive);
  }

  void _onKeyboardFocusChanged() {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    _localTextFocused = focusContext != null &&
        focusContext.mounted &&
        (focusContext.widget is EditableText ||
            focusContext.findAncestorWidgetOfExactType<EditableText>() != null);
    _syncPhysicalKeyboard();
    _syncPhysicalKeyboard();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _currentRoute = ModalRoute.isCurrentOf(context) ?? true;
    _onKeyboardFocusChanged();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appFocused = state == AppLifecycleState.resumed;
    if (!_appFocused) widget.controller.cancelLockPin();
    _syncPhysicalKeyboard();
  }

  @override
  void didUpdateWidget(covariant SessionView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncPhysicalKeyboard();
    if (oldWidget.settings.autoShowIme && !widget.settings.autoShowIme) {
      _lowerTimer?.cancel();
      final wasAutoRaised = _imeRaisedByFocus;
      _imeRaisedByFocus = false;
      if (wasAutoRaised && widget.keyboardMode == _automaticKeyboardMode) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              !widget.settings.autoShowIme &&
              widget.keyboardMode == _automaticKeyboardMode) {
            widget.onKeyboardModeChanged(KeyboardOverlayMode.none);
          }
        });
      }
    }
    final panelOpened = widget.panelOpen && !oldWidget.panelOpen;
    // Dragging the layout puts its Apply action in the rail, which only helps
    // if the rail is actually unfolded.
    final startedEditing = widget.touchEditing && !oldWidget.touchEditing;
    if (_railFolded && (panelOpened || startedEditing)) {
      _railFolded = false;
      if (widget.initialRailFolded == null) _savedRailFolded = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeListener(_onKeyboardFocusChanged);
    HardwareKeyboard.instance.removeHandler(_onHardwareKey);
    widget.controller.setPhysicalKeyboardActive(false);
    widget.signals.phase.removeListener(_onPhaseChanged);
    widget.signals.textFocus.removeListener(_onTextFocus);
    widget.signals.revision.removeListener(_syncPhysicalKeyboard);
    _lowerTimer?.cancel();
    _keyboardCover.dispose();
    super.dispose();
  }

  void _onPhaseChanged() {
    _syncPhysicalKeyboard();
    if (widget.signals.phase.value != SessionPhase.streaming) {
      // The rail is the only way back into the port page.
      if (widget.portMappingOpen) widget.onClosePortMapping?.call();
    }
    if (mounted) setState(() {});
  }

  void _setRailFolded(bool folded) {
    if (folded && widget.panelOpen) widget.onClosePanel();
    // The editor has no in-panel close button, so folding the rail must not
    // leave it floating with no way back.
    if (folded && widget.touchEditorOpen) widget.onCloseTouchEditor?.call();
    if (folded && widget.portMappingOpen) widget.onClosePortMapping?.call();
    if (_railFolded == folded) return;
    setState(() {
      _railFolded = folded;
      if (widget.initialRailFolded == null) _savedRailFolded = folded;
    });
  }

  RailDisplayTargets? get _railDisplayTargets {
    final controller = widget.controller;
    final host = controller.hostStatus;
    if (_railFolded ||
        !_currentRoute ||
        controller.phase != SessionPhase.streaming ||
        !controller.hasReceivedFirstFrame ||
        controller.isExtendedDisplay ||
        controller.superScreenPending ||
        host.sessionVirtualDisplay?.exclusive == true ||
        host.requiresSecureDesktopInput ||
        controller.displaySwitch.value?.ready == false ||
        host.displays.length < 2) {
      return null;
    }
    final indices = {
      for (final display in host.displays)
        if (display.index >= 0) display.index,
    }.toList(growable: false);
    final current = indices.indexOf(host.activeDisplayIndex);
    if (indices.length < 2 || current < 0) return null;
    return (
      current: host.activeDisplayIndex,
      previous: indices[(current - 1) % indices.length],
      next: indices[(current + 1) % indices.length],
    );
  }

  Widget _buildRail({
    required bool visible,
    required List<SessionRailAction> actions,
  }) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.signals.revision,
        widget.signals.firstFrame,
        widget.controller.displaySwitch,
      ]),
      builder: (context, _) {
        final targets = _railDisplayTargets;
        return SessionRail(
          visible: visible,
          folded: _railFolded,
          onFoldChanged: _setRailFolded,
          actions: actions,
          displayTargets: targets,
          onSwitchDisplay: (index, entrySide) {
            if (mounted &&
                _appFocused &&
                targets != null &&
                targets == _railDisplayTargets) {
              widget.controller.switchDisplay(index, entrySide: entrySide);
            }
          },
        );
      },
    );
  }

  /// A text field taking focus on the host brings up the phone IME; focus
  /// leaving takes it down again, unless the user has since taken over.
  void _onTextFocus() {
    if (!mounted ||
        widget.controller.viewOnlyLocked ||
        !widget.settings.autoShowIme) {
      return;
    }
    final focus = widget.signals.textFocus.value;
    if (focus.active) {
      _lowerTimer?.cancel();
      if (focus.serial == _raisedForSerial) return;
      _raisedForSerial = focus.serial;
      if (widget.keyboardMode != KeyboardOverlayMode.none ||
          widget.panelOpen ||
          widget.signals.phase.value != SessionPhase.streaming) {
        return;
      }
      _imeRaisedByFocus = true;
      widget.onKeyboardModeChanged(_automaticKeyboardMode);
    } else if (_imeRaisedByFocus) {
      _lowerTimer?.cancel();
      _lowerTimer = Timer(const Duration(milliseconds: 400), () {
        if (!mounted || !_imeRaisedByFocus) return;
        _imeRaisedByFocus = false;
        if (widget.keyboardMode == _automaticKeyboardMode) {
          widget.onKeyboardModeChanged(KeyboardOverlayMode.none);
        }
      });
    }
  }

  void _setKeyboardMode(KeyboardOverlayMode mode) {
    if (mode.usesPhoneIme) _phoneImeRequest++;
    if (mode == KeyboardOverlayMode.none) {
      final focus = widget.signals.textFocus.value;
      if (focus.active) _raisedForSerial = focus.serial;
    }
    _lowerTimer?.cancel();
    _imeRaisedByFocus = false;
    if (mode != KeyboardOverlayMode.none && widget.panelOpen) {
      widget.onClosePanel();
    }
    // The page drops the port mapping page for us when the IME comes up.
    widget.onKeyboardModeChanged(mode);
  }

  void _cycleOsdLevel() {
    final next = switch (widget.settings.osdLevel) {
      OsdLevel.compact => OsdLevel.standard,
      OsdLevel.standard => OsdLevel.detailed,
      OsdLevel.detailed || OsdLevel.off => OsdLevel.compact,
    };
    OsmiumHaptics.selection();
    widget.onSettingsChanged(widget.settings.copyWith(osdLevel: next));
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    final isExtendedDisplay = widget.controller.isExtendedDisplay;
    final size = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);
    final isLandscape = size.width > size.height;
    final phase = widget.signals.phase.value;
    final viewOnlyLocked = widget.controller.viewOnlyLocked;
    final keyboardMode = viewOnlyLocked
        ? KeyboardOverlayMode.none
        : widget.keyboardMode;
    final phoneIme = keyboardMode.usesPhoneIme;
    final sessionInputEnabled =
        phase == SessionPhase.streaming &&
        _currentRoute &&
        !widget.controller.viewOnly &&
        !widget.panelOpen &&
        !widget.portMappingOpen &&
        !widget.touchSchemePickerOpen;
    final railVisible = phase == SessionPhase.streaming;
    final railExpanded = railVisible && !_railFolded;
    final foldedInset = railVisible && _railFolded
        ? SessionRail.foldedExtent
        : 0.0;
    final railRightInset = railExpanded && isLandscape
        ? SessionRail.landscapeWidth
        : 0.0;
    final railBottomInset = railExpanded && !isLandscape
        ? SessionRail.portraitHeight
        : 0.0;
    final railExtent = railExpanded
        ? (isLandscape
              ? SessionRail.landscapeWidth + pad.right
              : SessionRail.portraitHeight + pad.bottom)
        : 0.0;

    // The session glass is always dark; Miuix switches, sliders and glass
    // rows must draw for it whatever the app theme is.
    return MiuixTheme(
      data: MiuixTheme.of(
        context,
      ).copyWith(colors: OsmiumTheme.darkColors(), brightness: Brightness.dark),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // The video and its gesture surface share the area beside the dock.
          Positioned.fill(
            right: isLandscape ? railExtent : 0,
            bottom: isLandscape ? 0 : railExtent,
            child: MediaQuery.removePadding(
              context: context,
              removeRight: railRightInset > 0,
              removeBottom: railBottomInset > 0,
              child: ClipRect(
                child: TouchControlLayer(
                  controller: widget.controller,
                  signals: widget.signals,
                  // Paint the texture behind the opaque connection overlay.
                  // Only the overlay fades when the first frame arrives.
                  videoReveal: const AlwaysStoppedAnimation<double>(1),
                  controlMode: settings.controlMode,
                  displayMode: settings.displayMode,
                  devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
                  sensitivity: settings.cursorSensitivity,
                  precisionMouseAccelerationEnabled:
                      settings.precisionMouseAccelerationEnabled,
                  cursorScale: settings.cursorScale,
                  magnifierEnabled: settings.precisionMagnifierEnabled,
                  showPrecisionDock:
                      settings.precisionDockEnabled &&
                      sessionInputEnabled &&
                      !widget.touchEditorOpen &&
                      !phoneIme,
                  onClosePrecisionDock: () => widget.onSettingsChanged(
                    settings.copyWith(precisionDockEnabled: false),
                  ),
                  precisionDockBoundsKey: _precisionDockBoundsKey,
                  pinchZoomEnabled: settings.pinchZoomEnabled,
                  touchRipples: settings.touchRipples,
                  enableHaptics: settings.enableHaptics,
                  onUserInteraction: () {},
                  keyboardCover: _keyboardCover,
                  gesturesEnabled:
                      phase == SessionPhase.streaming &&
                      _currentRoute &&
                      !widget.touchEditing,
                  inputOverlayBuilder: phoneIme || viewOnlyLocked
                      ? null
                      : (input, placeCursor, moveCursor) => TouchKeyOverlay(
                          key: ValueKey(settings.controlMode),
                          controller: widget.controller,
                          input: input,
                          placeCursor: placeCursor,
                          moveCursor: moveCursor,
                          buttons: widget.touchButtons,
                          enabled: widget.touchEnabled,
                          inputEnabled:
                              sessionInputEnabled &&
                              widget.keyboardMode == KeyboardOverlayMode.none,
                          gameMode: widget.touchGameMode,
                          lookSpeed: settings.gameLookSpeed,
                          lookSensitivity: settings.gameLookSensitivity,
                          enableHaptics: settings.enableHaptics,
                          editing: !isExtendedDisplay && widget.touchEditing,
                          onButtonsChanged: widget.onTouchButtonsChanged,
                          onEditButton: (button) =>
                              widget.onSelectTouchButton(button.id),
                          selectedButtonId: widget.touchEditing
                              ? widget.selectedTouchButtonId
                              : null,
                          editorOpen:
                              !isExtendedDisplay && widget.touchEditorOpen,
                          onCloseEditor: widget.onCloseTouchEditor,
                          tapAsTouch: widget.touchTapMode,
                          onTapModeChanged: widget.onTapModeChanged,
                        ),
                ),
              ),
            ),
          ),

          // Draggable OSD telemetry capsule, avoiding the docked rail
          if (settings.osdLevel != OsdLevel.off || settings.showNetworkOsd)
            _DraggableOsd(
              controller: widget.controller,
              keyboardCover: _keyboardCover,
              precisionDockBoundsKey: _precisionDockBoundsKey,
              rightInset: railRightInset,
              bottomInset: railBottomInset,
              positionLocked: settings.osdPositionLocked,
              onTap: _cycleOsdLevel,
              performance: settings.osdLevel != OsdLevel.off
                  ? RepaintBoundary(
                      child: _OsdHost(
                        signals: widget.signals,
                        level: settings.osdLevel,
                      ),
                    )
                  : null,
              network: settings.showNetworkOsd
                  ? RepaintBoundary(
                      child: NetworkOsd(
                        stats: widget.signals.stats,
                        readouts: widget.signals.osdStats,
                        size: settings.networkOsdSize,
                      ),
                    )
                  : null,
              networkSize: NetworkOsd.dimensions(settings.networkOsdSize),
            ),

          if (!viewOnlyLocked &&
              widget.touchEditing &&
              !widget.touchEditorOpen &&
              !widget.touchSchemePickerOpen &&
              !widget.panelOpen &&
              !widget.portMappingOpen &&
              widget.keyboardMode == KeyboardOverlayMode.none &&
              widget.onApplyTouchEditing != null)
            Positioned.fill(
              right: isLandscape ? railExtent : 0,
              bottom: isLandscape ? 0 : railExtent,
              child: TouchLayoutToolbar(
                buttons: widget.touchButtons,
                selectedId: widget.selectedTouchButtonId,
                onSelect: widget.onSelectTouchButton,
                onChanged: widget.onTouchButtonsChanged,
                onSave: widget.onApplyTouchEditing!,
                busy: widget.touchEditBusy,
              ),
            ),

          // Docked dark charcoal control panel flush beside the primary rail
          if (!phoneIme && !widget.touchEditing && !widget.portMappingOpen && !widget.panelOpen && phase == SessionPhase.streaming)
            Positioned.fill(
              right: isLandscape ? railExtent : 0,
              bottom: isLandscape ? 0 : railExtent,
              child: RemoteInkBar(board: widget.controller.inkBoard, labels: inkLabels(context)),
            ),
          if (!phoneIme)
            RepaintBoundary(
              child: ControlPanelSheet(
                controller: widget.controller,
                onPowerAction: widget.onPowerAction,
                signals: widget.signals,
                settings: settings,
                railInset: railExtent,
                visible: widget.panelOpen,
                touchEnabled: widget.touchEnabled,
                activeTouchPresetName: widget.activeTouchPresetName,
                onTouchEnabledChanged: widget.onTouchEnabledChanged,
                onOpenTouchSchemePicker: widget.onOpenTouchSchemePicker,
                onOpenTouchEditor: widget.onOpenTouchEditor,
                onSettingsChanged: widget.onSettingsChanged,
                onChangeExtendedDisplayResolution:
                    widget.onChangeExtendedDisplayResolution,
                onToggleExtendedDisplayOrientation:
                    widget.onToggleExtendedDisplayOrientation,
                onOpenKeyboard: _setKeyboardMode,
                onClose: widget.onClosePanel,
                onDisconnect: widget.onDisconnect,
                onOpenPortMapping: widget.onOpenPortMapping,
              ),
            ),

          // Second-level page over the control panel, same glass and dock
          if (!phoneIme && !viewOnlyLocked)
            RepaintBoundary(
              child: PortMappingPanel(
                controller: widget.controller,
                visible: widget.portMappingOpen,
                onClose: () => widget.onClosePortMapping?.call(),
                onBack: () {
                  widget.onClosePortMapping?.call();
                  widget.onOpenPanel();
                },
              ),
            ),

          // Docked solid black primary action rail (Images 5, 7, 8)
          _buildRail(
            visible: railVisible,
            actions: isExtendedDisplay
                ? [
                    SessionRailAction(
                      icon: Icons.tune_rounded,
                      label: context.l10n.controls,
                      active: widget.panelOpen || widget.portMappingOpen,
                      onTap: widget.panelOpen
                          ? widget.onClosePanel
                          : widget.onOpenPanel,
                    ),
                    if (!viewOnlyLocked) ...[
                      SessionRailAction(
                        icon: Icons.touch_app_outlined,
                        label: context.l10n.extDisplayPureDisplayShort,
                        active: widget.controller.viewOnly,
                        onTap: () {
                          widget.controller.toggleViewOnly();
                          setState(() {});
                        },
                      ),
                      if (widget.onToggleExtendedDisplayOrientation
                          case final rotate?)
                        SessionRailAction(
                          icon: Icons.screen_rotation_rounded,
                          label: context.l10n.extDisplayRotate,
                          onTap: rotate,
                        ),
                      SessionRailAction(
                        icon: Icons.near_me_rounded,
                        label: context.l10n.mouse,
                        active:
                            settings.controlMode == ControlMode.precisionMouse,
                        onTap: widget.onToggleControlMode,
                      ),
                    ],
                    SessionRailAction(
                      icon: Icons.logout_rounded,
                      label: context.l10n.endSession,
                      onTap: widget.onDisconnect,
                    ),
                  ]
                : [
                    SessionRailAction(
                      icon: Icons.tune_rounded,
                      label: context.l10n.controls,
                      active:
                          widget.panelOpen ||
                          widget.portMappingOpen ||
                          widget.touchEditorOpen,
                      onTap: widget.panelOpen
                          ? widget.onClosePanel
                          : widget.onOpenPanel,
                    ),
                    if (!viewOnlyLocked) ...[
                      SessionRailAction(
                        icon: Icons.keyboard_alt_outlined,
                        label: context.l10n.keyboard,
                        active: keyboardMode != KeyboardOverlayMode.none,
                        onTap: () => _setKeyboardMode(
                          keyboardMode == KeyboardOverlayMode.none
                              ? KeyboardOverlayMode.systemIme
                              : KeyboardOverlayMode.none,
                        ),
                        onLongPress: () =>
                            _setKeyboardMode(KeyboardOverlayMode.pcFull),
                      ),
                      if (widget.onOpenTouchSchemePicker != null)
                        SessionRailAction(
                          icon: Icons.gamepad_outlined,
                          label:
                              Localizations.localeOf(context).languageCode ==
                                      'zh'
                                  ? '操控方案'
                                  : 'Schemes',
                          active:
                              widget.touchSchemePickerOpen ||
                              widget.touchEnabled,
                          onTap: widget.onOpenTouchSchemePicker!,
                        ),
                      SessionRailAction(
                        icon: Icons.desktop_windows_outlined,
                        label: context.l10n.desktop,
                        onTap: () => widget.controller.sendCombo([
                          WinKeys.lWin,
                          WinKeys.byLabel['D']!,
                        ]),
                      ),
                      SessionRailAction(
                        icon: Icons.grid_view_outlined,
                        label: context.l10n.taskView,
                        onTap: () => widget.controller.sendCombo([
                          WinKeys.lWin,
                          WinKeys.tab,
                        ]),
                      ),
                      if (widget.touchEditing &&
                          widget.onApplyTouchEditing != null)
                        SessionRailAction(
                          icon: Icons.check_rounded,
                          label: OsmiumStrings.apply,
                          active: true,
                          onTap: widget.onApplyTouchEditing!,
                        ),
                    ],
                  ],
          ),

          // Keyboard overlay (sticky modifiers + system IME / full PC keyboard)
          Positioned.fill(
            right: isLandscape ? railRightInset + foldedInset : 0,
            bottom: isLandscape ? 0 : railBottomInset + foldedInset,
            child: VirtualKeyboardOverlay(
              mode: keyboardMode,
              opacity: settings.keyboardOpacity,
              controller: widget.controller,
              onModeChanged: _setKeyboardMode,
              phoneImeRequest: _phoneImeRequest,
              bottomGap: isLandscape
                  ? pad.bottom
                  : railExpanded
                  ? 0
                  : pad.bottom + foldedInset,
              cover: _keyboardCover,
            ),
          ),

          // Staged connection transition & error recovery overlay
          RepaintBoundary(
            child: ConnectTransitionOverlay(
              signals: widget.signals,
              onCancel: widget.onDisconnect,
              onRetry: widget.onRetry,
            ),
          ),

          if (phase == SessionPhase.streaming)
            Positioned(
              top: pad.top + 12,
              right: pad.right + railRightInset + 12,
              child: _ClipboardStatus(signals: widget.signals),
            ),

          // Floating status toast pill
          Positioned(
            top: pad.top + 54,
            left: 12,
            right: 12,
            child: RepaintBoundary(child: _ToastHost(signals: widget.signals)),
          ),
        ],
      ),
    );
  }
}

/// Lets the OSD be dragged anywhere inside the safe area. The spot is kept as
/// an [Alignment], so it stays put across rotations and a capsule that grows
/// stays pinned to the edge it sits on. While a keyboard is up the capsule
/// rides above it, then settles back.
class _DraggableOsd extends StatefulWidget {
  const _DraggableOsd({
    required this.controller,
    required this.keyboardCover,
    required this.precisionDockBoundsKey,
    required this.rightInset,
    required this.bottomInset,
    required this.positionLocked,
    required this.onTap,
    required this.performance,
    required this.network,
    required this.networkSize,
  });

  final RemoteSessionController controller;

  final ValueListenable<KeyboardCover> keyboardCover;
  final GlobalKey precisionDockBoundsKey;
  final double rightInset;
  final double bottomInset;
  final bool positionLocked;
  final VoidCallback onTap;
  final Widget? performance;
  final Widget? network;
  final Size networkSize;

  @override
  State<_DraggableOsd> createState() => _DraggableOsdState();
}

class _DraggableOsdState extends State<_DraggableOsd> {
  late Alignment _alignment =
      _restorePosition(widget.controller.profile.performanceOsdPosition) ??
      Alignment.topLeft;
  late Alignment? _networkAlignment = _restorePosition(
    widget.controller.profile.networkOsdPosition,
  );
  final _layoutKey = GlobalKey();
  final _capsuleKeys = {for (final item in _OsdChild.values) item: GlobalKey()};
  final _overlapPans = {
    for (final item in _OsdChild.values) item: PanGestureRecognizer(),
  };

  Alignment? _restorePosition(({double x, double y})? position) =>
      position == null ? null : Alignment(position.x, position.y);

  @override
  void dispose() {
    for (final pan in _overlapPans.values) {
      pan.dispose();
    }
    super.dispose();
  }

  void _drag(
    _OsdChild item,
    DragUpdateDetails d,
    BoxConstraints area,
    double covered,
  ) {
    if (widget.positionLocked) return;
    final box = _capsuleKeys[item]?.currentContext?.findRenderObject();
    final layout = _layoutKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize || layout is! RenderBox) return;
    final size = box.size;
    final freeW = area.maxWidth - size.width;
    final freeH = area.maxHeight - size.height;
    // Never park it under the keyboard, or dragging back up hits a dead zone.
    final maxY = freeH > 0 ? (1 - 2 * covered / freeH).clamp(-1.0, 1.0) : 1.0;
    final current = layout.globalToLocal(box.localToGlobal(Offset.zero));
    final anchor = item == _OsdChild.performance
        ? _alignment
        : _networkAlignment ??
              Alignment(
                freeW > 0 ? current.dx * 2 / freeW - 1 : -1,
                freeH > 0 ? current.dy * 2 / freeH - 1 : -1,
              );
    setState(() {
      final next = Alignment(
        freeW > 0
            ? (anchor.x + d.delta.dx * 2 / freeW).clamp(-1.0, 1.0)
            : anchor.x,
        freeH > 0
            ? (anchor.y + d.delta.dy * 2 / freeH).clamp(-1.0, maxY)
            : anchor.y,
      );
      if (item == _OsdChild.performance) {
        _alignment = next;
      } else {
        _networkAlignment = next;
      }
    });
  }

  void _savePosition(_OsdChild item) {
    final network = item == _OsdChild.network;
    final position = network ? _networkAlignment : _alignment;
    if (position == null) return;
    widget.controller.saveOsdPosition((
      x: position.x,
      y: position.y,
    ), network: network);
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final ime = MediaQuery.viewInsetsOf(context).bottom;
    final right = pad.right + 14 + widget.rightInset;
    final bottom = pad.bottom + 14 + widget.bottomInset;
    return Positioned.fill(
      child: AnimatedPadding(
        duration: OsmiumMotion.durationOr(context, OsmiumMotion.small),
        curve: Curves.easeOutCubic,
        padding: EdgeInsets.fromLTRB(pad.left + 8, pad.top + 8, right, bottom),
        child: ValueListenableBuilder<KeyboardCover>(
          valueListenable: widget.keyboardCover,
          builder: (context, bounds, _) {
            final cover = bounds.height;
            final keyboard = cover > 0
                ? math.max(ime, cover + widget.bottomInset)
                : ime;
            // How far the keyboard (plus a 10dp gap) reaches into the area.
            final covered = keyboard > 0
                ? math.max(0.0, keyboard + 10 - bottom)
                : 0.0;
            return LayoutBuilder(
              builder: (context, area) {
                Widget dragHandle(
                  _OsdChild item,
                  Widget child, {
                  VoidCallback? onTap,
                }) => _OsdDockOverlap(
                  dockKey: widget.precisionDockBoundsKey,
                  onPointerDown: widget.positionLocked
                      ? null
                      : (event) {
                          final pan = _overlapPans[item]!;
                          pan.onUpdate = (d) => _drag(item, d, area, covered);
                          pan.onEnd = (_) => _savePosition(item);
                          pan.onCancel = () => _savePosition(item);
                          pan.addPointer(event);
                        },
                  child: IgnorePointer(
                    ignoring: widget.positionLocked && onTap == null,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onTap,
                      onPanUpdate: widget.positionLocked
                          ? null
                          : (d) => _drag(item, d, area, covered),
                      onPanEnd: widget.positionLocked
                          ? null
                          : (_) => _savePosition(item),
                      onPanCancel: widget.positionLocked
                          ? null
                          : () => _savePosition(item),
                      child: KeyedSubtree(key: _capsuleKeys[item], child: child),
                    ),
                  ),
                );

                final performance = widget.performance;
                final network = widget.network;
                return CustomMultiChildLayout(
                  key: _layoutKey,
                  delegate: _OsdLayout(
                    _alignment,
                    _networkAlignment,
                    covered,
                    widget.networkSize,
                  ),
                  children: [
                    if (performance != null)
                      LayoutId(
                        id: _OsdChild.performance,
                        child: dragHandle(
                          _OsdChild.performance,
                          performance,
                          onTap: widget.onTap,
                        ),
                      ),
                    if (network != null)
                      LayoutId(
                        id: _OsdChild.network,
                        child: dragHandle(_OsdChild.network, network),
                      ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _OsdDockOverlap extends SingleChildRenderObjectWidget {
  const _OsdDockOverlap({
    required this.dockKey,
    required this.onPointerDown,
    required super.child,
  });

  final GlobalKey dockKey;
  final PointerDownEventListener? onPointerDown;

  @override
  _OsdDockHitBox createRenderObject(BuildContext context) =>
      _OsdDockHitBox(dockKey, onPointerDown);

  @override
  void updateRenderObject(BuildContext context, _OsdDockHitBox renderObject) {
    renderObject
      ..dockKey = dockKey
      ..onPointerDown = onPointerDown;
  }
}

class _OsdDockHitBox extends RenderProxyBox {
  _OsdDockHitBox(this.dockKey, this.onPointerDown);

  GlobalKey dockKey;
  PointerDownEventListener? onPointerDown;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!size.contains(position)) return false;
    final dock = dockKey.currentContext?.findRenderObject();
    if (dock is RenderBox && dock.hasSize &&
        dock.size.contains(dock.globalToLocal(localToGlobal(position)))) {
      // Only an OSD drag competes with the mouse dock's tap in the overlap.
      if (onPointerDown != null) result.add(BoxHitTestEntry(this, position));
      return false;
    }
    return super.hitTest(result, position: position);
  }

  @override
  void handleEvent(PointerEvent event, BoxHitTestEntry entry) {
    if (event is PointerDownEvent) onPointerDown?.call(event);
  }
}

enum _OsdChild { performance, network }
enum _OsdSide { right, left, below, above }

class _OsdLayout extends MultiChildLayoutDelegate {
  _OsdLayout(this.alignment, this.networkAlignment, this.covered, this.networkSize);
  final Alignment alignment;
  final Alignment? networkAlignment;
  final double covered;
  final Size networkSize;

  Offset _anchor(Size size, Size childSize, double visibleHeight, Alignment anchor) {
    final freeW = math.max(0.0, size.width - childSize.width);
    final freeH = math.max(0.0, size.height - childSize.height);
    final top = math.min((anchor.y + 1) / 2 * freeH, visibleHeight - childSize.height);
    return Offset((anchor.x + 1) / 2 * freeW, math.max(0.0, top));
  }

  @override
  void performLayout(Size size) {
    final visibleHeight = math.max(0.0, size.height - covered);
    Rect? performance;
    if (hasChild(_OsdChild.performance)) {
      final dimensions = layoutChild(_OsdChild.performance, BoxConstraints.loose(size));
      final offset = _anchor(size, dimensions, visibleHeight, alignment);
      positionChild(_OsdChild.performance, offset);
      if (!dimensions.isEmpty) performance = offset & dimensions;
    }
    if (!hasChild(_OsdChild.network)) return;

    if (performance == null || networkAlignment != null) {
      final chart = layoutChild(
        _OsdChild.network,
        BoxConstraints.loose(Size(size.width, visibleHeight)),
      );
      positionChild(
        _OsdChild.network,
        _anchor(
          size,
          chart,
          visibleHeight,
          networkAlignment ?? Alignment.topLeft,
        ),
      );
      return;
    }

    const gap = 8.0;
    final slots = <(_OsdSide, Size)>[
      (_OsdSide.right, Size(math.max(0.0, size.width - performance.right - gap), visibleHeight)),
      (_OsdSide.left, Size(math.max(0.0, performance.left - gap), visibleHeight)),
      (_OsdSide.below, Size(size.width, math.max(0.0, visibleHeight - performance.bottom - gap))),
      (_OsdSide.above, Size(size.width, math.max(0.0, performance.top - gap))),
    ];
    var bestSlot = slots.first;
    var bestFit = -1.0;
    for (final slot in slots) {
      final fit = math.min(slot.$2.width / networkSize.width, slot.$2.height / networkSize.height);
      if (fit > bestFit) {
        bestSlot = slot;
        bestFit = fit;
      }
      if (fit >= 1) break;
    }
    final chart = layoutChild(_OsdChild.network, BoxConstraints.loose(bestSlot.$2));
    final alignedX = performance.left
        .clamp(0.0, math.max(0.0, size.width - chart.width)).toDouble();
    final alignedY = performance.top
        .clamp(0.0, math.max(0.0, visibleHeight - chart.height)).toDouble();
    final chartOffset = switch (bestSlot.$1) {
      _OsdSide.right => Offset(performance.right + gap, alignedY),
      _OsdSide.left => Offset(performance.left - gap - chart.width, alignedY),
      _OsdSide.below => Offset(alignedX, performance.bottom + gap),
      _OsdSide.above => Offset(alignedX, performance.top - gap - chart.height),
    };
    positionChild(_OsdChild.network, chartOffset);
  }

  @override
  bool shouldRelayout(_OsdLayout oldDelegate) =>
      oldDelegate.alignment != alignment || oldDelegate.covered != covered ||
      oldDelegate.networkAlignment != networkAlignment || oldDelegate.networkSize != networkSize;
}

class _OsdHost extends StatelessWidget {
  const _OsdHost({required this.signals, required this.level});

  final SessionSignals signals;
  final OsdLevel level;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SessionPhase>(
      valueListenable: signals.phase,
      builder: (context, phase, _) {
        final show = phase == SessionPhase.streaming;
        return AnimatedSwitcher(
          duration: OsmiumMotion.durationOr(context, OsmiumMotion.small),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.9, end: 1).animate(animation),
              child: child,
            ),
          ),
          child: show
              ? ValueListenableBuilder<SessionStatsSnapshot>(
                  key: const ValueKey('osd'),
                  valueListenable: signals.osdStats,
                  builder: (context, stats, _) =>
                      OsdCapsule(level: level, stats: stats),
                )
              : const SizedBox.shrink(key: ValueKey('osd-empty')),
        );
      },
    );
  }
}

class _ClipboardStatus extends StatelessWidget {
  const _ClipboardStatus({required this.signals});

  final SessionSignals signals;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: signals.clipboard,
      builder: (context, phase, _) {
        final l10n = context.l10n;
        final label = switch (phase) {
          ClipboardTransferPhase.idle => null,
          ClipboardTransferPhase.syncing => l10n.clipboardSyncing,
          ClipboardTransferPhase.succeeded => l10n.clipboardSynced,
          ClipboardTransferPhase.failed => l10n.clipboardTransferFailed,
          ClipboardTransferPhase.tooLarge => l10n.clipboardTooLargeToPaste,
          ClipboardTransferPhase.disabled => l10n.clipboardTransferDisabled,
          ClipboardTransferPhase.hostDenied => l10n.clipboardHostDenied,
        };
        if (label == null) return const SizedBox.shrink();
        return IgnorePointer(
          child: Semantics(
            liveRegion: true,
            child: Material(
              color: const Color(0xEE252529),
              borderRadius: BorderRadius.circular(12),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: math.min(
                    280,
                    MediaQuery.sizeOf(context).width / 1.4,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Text(
                    label,
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ToastHost extends StatelessWidget {
  const _ToastHost({required this.signals});

  final SessionSignals signals;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([signals.toast, signals.weakNetwork]),
      builder: (context, _) {
        final weak = signals.toast.value == null && signals.weakNetwork.value;
        final message = weak
            ? context.l10n.weakNetworkNotice
            : signals.toast.value;
        return AnimatedSwitcher(
          duration: OsmiumMotion.durationOr(context, OsmiumMotion.small),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, -0.4),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          ),
          child: message == null
              ? const SizedBox.shrink(key: ValueKey('toast-empty'))
              : Center(
                  key: ValueKey(message),
                  child: _message(context, message, weak),
                ),
        );
      },
    );
  }

  Widget _message(BuildContext context, String message, bool weak) {
    const warningColor = Color(0xFFFFD890);
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: BackdropFilter(
                filter: OsmiumGlass.filter(16),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0x800E121B),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: OsmiumColors.sessionGlassBorder,
                      width: 0.75,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: IgnorePointer(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Semantics(
                    liveRegion: weak,
                    child: Text(
                      message,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: OsmiumTheme.fontFamily,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: weak ? warningColor : Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (weak)
              Flexible(
                child: Material(
                  type: MaterialType.transparency,
                  child: TextButton(
                    onPressed: signals.dismissWeakNetwork,
                    style: TextButton.styleFrom(
                      foregroundColor: warningColor,
                      minimumSize: const Size(44, 44),
                    ),
                    child: Text(
                      context.l10n.dismissNetworkWarning,
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
