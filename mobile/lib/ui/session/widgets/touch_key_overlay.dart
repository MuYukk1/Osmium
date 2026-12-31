import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:osmium_network/crash_reports.dart';

import 'package:osmium_mobile/core/constants/osmium_constants.dart';
import 'package:osmium_mobile/core/constants/osmium_strings.dart';
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/models/host_status.dart';
import 'package:osmium_mobile/core/models/touch_key_layout.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/services/session/remote_session_controller.dart';
import 'package:osmium_mobile/services/session/touch_input_router.dart';

/// Virtual touch buttons drawn over the remote picture (#11).
///
/// A button can send a single key, a key combination, a mouse button, or act
/// as a virtual stick mapped to the direction keys. In edit mode the buttons
/// can be dragged around; size, opacity and bindings are edited in the layout
/// editor.
class TouchKeyOverlay extends StatefulWidget {
  const TouchKeyOverlay({
    super.key,
    required RemoteSessionController this.controller,
    required TouchInputRouter this.input,
    required Offset Function(Offset) this.placeCursor,
    required ValueChanged<Offset> this.moveCursor,
    required this.buttons,
    required this.editing,
    required this.onButtonsChanged,
    this.enabled = true,
    this.inputEnabled = true,
    this.gameMode = true,
    this.lookSpeed = 1.0,
    this.lookSensitivity = 1.0,
    this.enableHaptics = false,
    this.onEditButton,
    this.editorOpen = false,
    this.onCloseEditor,
    this.tapAsTouch = false,
    this.onTapModeChanged,
    this.selectedButtonId,
  });

  const TouchKeyOverlay.preview({
    super.key,
    required this.buttons,
    required this.onButtonsChanged,
    required this.onEditButton,
    this.selectedButtonId,
  }) : controller = null,
       input = null,
       placeCursor = null,
       moveCursor = null,
       editing = true,
       enabled = false,
       inputEnabled = false,
       gameMode = false,
       lookSpeed = 1,
       lookSensitivity = 1,
       enableHaptics = false,
       editorOpen = false,
       onCloseEditor = null,
       tapAsTouch = false,
       onTapModeChanged = null;

  final RemoteSessionController? controller;
  final TouchInputRouter? input;
  final Offset Function(Offset)? placeCursor;
  final ValueChanged<Offset>? moveCursor;
  final String? selectedButtonId;
  final List<TouchButtonSpec> buttons;
  final bool editing;
  final ValueChanged<List<TouchButtonSpec>> onButtonsChanged;
  final bool enabled;
  final bool inputEnabled;

  /// Long press in edit mode opens the single-button editor.
  final ValueChanged<TouchButtonSpec>? onEditButton;

  /// When the layout editor is open, tapping empty picture closes it.
  final bool editorOpen;
  final VoidCallback? onCloseEditor;

  /// Persisted tap mode: false = mouse click at cursor, true = tapped spot.
  final bool tapAsTouch;
  final ValueChanged<bool>? onTapModeChanged;

  /// In game mode the free side of the screen steers with a drag (relative
  /// mouse movement) and clicks on tap.
  final bool gameMode;

  /// Right-finger look: overall slide speed and fine sensitivity.
  final double lookSpeed;
  final double lookSensitivity;

  final bool enableHaptics;

  @override
  State<TouchKeyOverlay> createState() => _TouchKeyOverlayState();
}

class _ButtonPress {
  _ButtonPress(this.pointer, this.position);

  final int pointer;
  Offset position;
  bool aiming = false;
}

class _TouchKeyOverlayState extends State<TouchKeyOverlay>
    with WidgetsBindingObserver {
  static const _holdDelay = Duration(milliseconds: 380);
  static const _aimSlop = 8.0;
  static const _buttonAimSlop = 4.0;
  static const _leftButton = 1;
  static const _touchKeepAlive = Duration(milliseconds: 250);

  final Map<String, _ButtonPress> _buttonPresses = {};
  final Set<String> _latchedButtons = {};
  final Map<String, Set<int>> _stickDirections = {};
  final Map<String, Offset> _wheelMotions = {};
  final Object _aimDragOwner = Object();
  int? _aimPointer;
  Offset _aimPosition = Offset.zero;
  bool _aimMoving = false;
  bool _aimDragging = false;
  bool _buttonsHidden = false;
  Offset? _aimTouchPosition;
  Timer? _aimHoldTimer;
  Timer? _aimTouchTimer;
  Timer? _wheelTimer;
  int _inputEpoch = 0;
  TouchButtonSpec? _draggingButton;
  TouchButtonSpec? _resizingButton;

  bool get _canPlay =>
      mounted &&
      widget.controller != null &&
      widget.enabled &&
      widget.inputEnabled &&
      !widget.editing &&
      !widget.editorOpen;

  TouchInputRouter get _input => widget.input!;

  @override
  void initState() {
    super.initState();
    CrashReports.track(CrashActivity.touchOverlayMounted);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(covariant TouchKeyOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    final layoutChanged = !listEquals(oldWidget.buttons, widget.buttons);
    final controllerChanged = oldWidget.controller != widget.controller;
    final enabledChanged = oldWidget.enabled != widget.enabled;
    if (layoutChanged || controllerChanged || enabledChanged) {
      _buttonsHidden = false;
    }
    if (enabledChanged ||
        oldWidget.inputEnabled != widget.inputEnabled ||
        oldWidget.editing != widget.editing ||
        oldWidget.editorOpen != widget.editorOpen ||
        oldWidget.gameMode != widget.gameMode ||
        controllerChanged ||
        oldWidget.input != widget.input ||
        layoutChanged) {
      CrashReports.track(CrashActivity.touchOverlayReconfigured);
      _releaseInputs(oldWidget.input, oldWidget.controller);
    } else if (oldWidget.tapAsTouch != widget.tapAsTouch) {
      _endAim(oldWidget.input, oldWidget.controller);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (mounted && state != AppLifecycleState.resumed) {
      setState(() => _releaseInputs(widget.input, widget.controller));
    }
  }

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    CrashReports.track(CrashActivity.touchOverlayResized);
    setState(() => _releaseInputs(widget.input, widget.controller));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    CrashReports.track(CrashActivity.touchOverlayDisposed);
    _releaseInputs(widget.input, widget.controller);
    super.dispose();
  }

  void _releaseInputs(
    TouchInputRouter? input,
    RemoteSessionController? controller,
  ) {
    _inputEpoch++;
    _endAim(input, controller);
    for (final id in {
      ..._buttonPresses.keys,
      ..._latchedButtons,
      ..._stickDirections.keys,
    }) {
      input?.release(id);
    }
    _buttonPresses.clear();
    _latchedButtons.clear();
    _stickDirections.clear();
    _wheelMotions.clear();
    _wheelTimer?.cancel();
    _wheelTimer = null;
  }

  void _activateCommand(TouchButtonAction action) {
    if (!_canPlay) return;
    switch (action) {
      case TouchButtonAction.wheelUp:
        widget.controller!.sendMouseWheel(dy: 120);
      case TouchButtonAction.wheelDown:
        widget.controller!.sendMouseWheel(dy: -120);
      case TouchButtonAction.toggleVisibility:
        setState(() {
          _buttonsHidden = !_buttonsHidden;
          if (_buttonsHidden) _releaseInputs(widget.input, widget.controller);
        });
      default:
        break;
    }
  }

  void _pressButton(TouchButtonSpec button, PointerDownEvent event) {
    if (!_canPlay || _buttonPresses.containsKey(button.id)) return;
    setState(() {
      _buttonPresses[button.id] = _ButtonPress(event.pointer, event.position);
      if (button.toggle && _latchedButtons.remove(button.id)) {
        _input.release(button.id);
        return;
      }
      if (button.toggle) _latchedButtons.add(button.id);
      if (button.action == TouchButtonAction.mouse) {
        if (button.mouseButton >= 1 && button.mouseButton <= 5) {
          _input.setMouseButton(button.id, button.mouseButton);
        }
      } else {
        final labels = button.action == TouchButtonAction.combo
            ? button.comboLabels
            : [button.keyLabel];
        _input.setKeys(
          button.id,
          labels.map(resolveTouchKey).whereType<WinKeySpec>(),
        );
      }
    });
  }

  void _releaseButton(
    TouchButtonSpec button,
    int pointer, {
    bool canceled = false,
  }) {
    if (!mounted || _buttonPresses[button.id]?.pointer != pointer) return;
    setState(() {
      _buttonPresses.remove(button.id);
      if (canceled) _latchedButtons.remove(button.id);
      if (!_latchedButtons.contains(button.id)) _input.release(button.id);
    });
  }

  void _dragAimButton(TouchButtonSpec button, PointerMoveEvent event) {
    final press = _buttonPresses[button.id];
    if (!_canPlay ||
        !button.aimDrag ||
        press == null ||
        press.pointer != event.pointer ||
        (button.toggle && !_latchedButtons.contains(button.id))) {
      return;
    }
    final delta = event.position - press.position;
    if (!press.aiming && delta.distance < _buttonAimSlop) return;
    press.aiming = true;
    press.position = event.position;
    _turn(delta);
  }

  void _turn(Offset delta) {
    if (delta == Offset.zero ||
        (_aimDragging && widget.tapAsTouch && _aimTouchPosition == null)) {
      return;
    }
    widget.moveCursor?.call(delta * (widget.lookSpeed * widget.lookSensitivity));
  }

  void _tapAimPad(Offset localPosition) {
    if (!_canPlay) return;
    final position = widget.tapAsTouch
        ? widget.placeCursor!(localPosition)
        : null;
    final controller = widget.controller!;
    if (_input.isMouseButtonHeld(_leftButton)) {
      if (position != null) {
        controller.sendAbsoluteMouse(position.dx, position.dy);
      }
      return;
    }
    controller.sendMouseClick(_leftButton, x: position?.dx, y: position?.dy);
  }

  void _onAimDown(PointerDownEvent event) {
    if (!_canPlay || _aimPointer != null) return;
    _aimPointer = event.pointer;
    _aimPosition = event.localPosition;
    _aimHoldTimer = Timer(_holdDelay, _startAimDrag);
  }

  bool _supportsAimTouch(RemoteSessionController controller) {
    final status = controller.hostStatus;
    return status.touchInput && !status.requiresSecureDesktopInput;
  }

  void _startAimDrag() {
    if (!_canPlay || _aimPointer == null || _aimMoving) return;
    _aimDragging = true;
    final controller = widget.controller!;
    if (widget.tapAsTouch &&
        _supportsAimTouch(controller) &&
        !_input.isMouseButtonHeld(_leftButton)) {
      final position = widget.placeCursor!(_aimPosition);
      _aimTouchPosition = position;
      _sendAimTouch(controller, position, TouchPhase.down);
      _aimTouchTimer = Timer.periodic(_touchKeepAlive, (_) {
        if (!_canPlay || !_supportsAimTouch(controller)) {
          _endAim(widget.input, controller);
        } else if (_aimTouchPosition case final point?) {
          _sendAimTouch(controller, point, TouchPhase.move);
        }
      });
    } else {
      if (widget.tapAsTouch) _moveAimTo(_aimPosition);
      _input.setMouseButton(_aimDragOwner, _leftButton);
    }
    if (widget.enableHaptics) OsmiumHaptics.confirm();
  }

  void _sendAimTouch(
    RemoteSessionController? controller,
    Offset position,
    TouchPhase phase,
  ) {
    controller?.sendTouch([
      TouchContact(id: 0, phase: phase, x: position.dx, y: position.dy),
    ]);
  }

  void _moveAimTo(Offset position) {
    final norm = widget.placeCursor!(position);
    widget.controller!.sendAbsoluteMouse(norm.dx, norm.dy);
  }

  void _moveAim(Offset position) {
    final delta = position - _aimPosition;
    if (delta == Offset.zero ||
        (!_aimMoving && !_aimDragging && delta.distance <= _aimSlop)) {
      return;
    }
    _aimMoving = true;
    _aimPosition = position;
    _aimHoldTimer?.cancel();
    if (_aimTouchPosition != null) {
      final controller = widget.controller!;
      if (!_supportsAimTouch(controller)) {
        _endAim(widget.input, controller);
        return;
      }
      final point = widget.placeCursor!(position);
      _aimTouchPosition = point;
      _sendAimTouch(controller, point, TouchPhase.move);
    } else if (_aimDragging && widget.tapAsTouch) {
      _moveAimTo(position);
    } else {
      _turn(delta);
    }
  }

  void _onAimMove(PointerMoveEvent event) {
    if (_canPlay && event.pointer == _aimPointer) {
      _moveAim(event.localPosition);
    }
  }

  void _onAimUp(PointerUpEvent event) {
    if (!mounted || event.pointer != _aimPointer) return;
    if (_canPlay) {
      if (_aimMoving || _aimDragging) {
        _moveAim(event.localPosition);
      } else if ((event.localPosition - _aimPosition).distance <= _aimSlop) {
        _tapAimPad(_aimPosition);
      }
    }
    _endAim(widget.input, widget.controller, canceled: !_canPlay);
  }

  void _onAimCancel(PointerCancelEvent event) {
    if (!mounted || event.pointer != _aimPointer) return;
    _endAim(widget.input, widget.controller);
  }

  void _endAim(
    TouchInputRouter? input,
    RemoteSessionController? controller, {
    bool canceled = true,
  }) {
    _aimHoldTimer?.cancel();
    _aimHoldTimer = null;
    _aimTouchTimer?.cancel();
    _aimTouchTimer = null;
    if (_aimTouchPosition case final point?) {
      _aimTouchPosition = null;
      _sendAimTouch(
        controller,
        point,
        canceled ? TouchPhase.cancel : TouchPhase.up,
      );
    } else if (_aimDragging) {
      input?.release(_aimDragOwner);
    }
    _aimPointer = null;
    _aimMoving = false;
    _aimDragging = false;
  }

  void _onStickDirection(TouchButtonSpec button, Offset delta, double radius) {
    if (!_canPlay) return;
    if (button.stickAsWheel) {
      final tilt = delta / math.max(1.0, radius);
      if (tilt.distance < 0.2) {
        _releaseStick(button.id);
        return;
      }
      _wheelMotions[button.id] = Offset(tilt.dx, -tilt.dy);
      _wheelTimer ??= Timer.periodic(const Duration(milliseconds: 40), (_) {
        final wheel = _wheelMotions.values.fold(
          Offset.zero,
          (sum, motion) => sum + motion,
        );
        final dx = (wheel.dx * 120).round();
        final dy = (wheel.dy * 120).round();
        if (dx != 0 || dy != 0) {
          widget.controller?.sendMouseWheel(dx: dx, dy: dy);
        }
      });
      return;
    }

    final previous = _stickDirections[button.id] ?? const <int>{};
    final distance = delta.distance;
    if (distance < radius * (previous.isEmpty ? 0.22 : 0.17)) {
      _releaseStick(button.id);
      return;
    }
    final components = [-delta.dy, -delta.dx, delta.dy, delta.dx];
    final directions = <int>{
      for (var i = 0; i < components.length; i++)
        if (components[i] / distance >= (previous.contains(i) ? 0.32 : 0.46)) i,
    };
    final labels = button.stickLabels.isEmpty
        ? touchStickPalette
        : button.stickLabels;
    final keys = directions
        .where((i) => i < labels.length)
        .map((i) => resolveTouchKey(labels[i]))
        .whereType<WinKeySpec>()
        .toList();
    _stickDirections[button.id] = directions;
    _input.setKeys(button.id, [
      if (button.sprintShift && keys.isNotEmpty) WinKeys.lShift,
      ...keys,
    ]);
  }

  void _releaseStick(String id) {
    _stickDirections.remove(id);
    _input.release(id);
    _wheelMotions.remove(id);
    if (_wheelMotions.isEmpty) {
      _wheelTimer?.cancel();
      _wheelTimer = null;
    }
  }

  void _beginMove(TouchButtonSpec button) {
    if (_draggingButton?.id != button.id) {
      setState(() => _draggingButton = button);
    }
  }

  void _updateMove(Offset delta, Size area) {
    final current = _draggingButton;
    if (current == null) return;
    final radius = current.size * area.shortestSide / 2;
    double move(double position, double delta, double extent) =>
        ((position * extent).clamp(radius, extent - radius) + delta)
            .clamp(radius, extent - radius) / extent;
    setState(() {
      _draggingButton = current.copyWith(
        x: move(current.x, delta.dx, area.width),
        y: move(current.y, delta.dy, area.height),
      );
    });
  }

  void _endMove() {
    final dropped = _draggingButton;
    if (dropped == null) return;
    setState(() => _draggingButton = null);
    final buttons = widget.buttons
        .map((b) => b.id == dropped.id ? dropped : b)
        .toList();
    widget.onButtonsChanged(buttons);
  }

  void _beginResize(TouchButtonSpec button) {
    if (_resizingButton?.id != button.id) {
      setState(() => _resizingButton = button);
    }
  }

  void _updateResize(Offset delta, Size area) {
    final current = _resizingButton;
    if (current == null) return;
    final base = math.min(area.width, area.height);
    // Dragging the bottom-right handle outward grows the button. Use the
    // diagonal projection so both horizontal and vertical drags work.
    final grow = (delta.dx + delta.dy) / 2;
    final nextSize = (current.size + grow / math.max(1.0, base)).clamp(
      TouchButtonSpec.minSize,
      TouchButtonSpec.maxSize,
    );
    setState(() => _resizingButton = current.copyWith(size: nextSize));
  }

  void _endResize() {
    final dropped = _resizingButton;
    if (dropped == null) return;
    setState(() => _resizingButton = null);
    final buttons = widget.buttons
        .map((b) => b.id == dropped.id ? dropped : b)
        .toList();
    widget.onButtonsChanged(buttons);
  }

  @override
  Widget build(BuildContext context) {
    // Editing draws the buttons even when they are switched off: you cannot
    // place, resize or rebind something you are not looking at.
    final drawn = widget.enabled || widget.editing || widget.editorOpen;
    if (!drawn) {
      // With the buttons hidden the empty-picture tap still has one job: hide
      // an open layout editor, exactly like it does when they are drawn.
      return widget.editorOpen
          ? GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onCloseEditor,
            )
          : const SizedBox.shrink();
    }
    if (widget.buttons.isEmpty && !widget.gameMode) {
      return widget.editorOpen
          ? GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onCloseEditor,
            )
          : const SizedBox.shrink();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final area = Size(constraints.maxWidth, constraints.maxHeight);
        if (area.width <= 0 || area.height <= 0) return const SizedBox.shrink();
        final base = math.min(area.width, area.height);

        return Stack(
          clipBehavior: Clip.none,
          children: [
            // The look/click pad sits below the virtual buttons so a stick on
            // the left and aiming on the right can be used at the same time.
            if (_canPlay && widget.gameMode)
              Positioned.fill(
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: _onAimDown,
                  onPointerMove: _onAimMove,
                  onPointerUp: _onAimUp,
                  onPointerCancel: _onAimCancel,
                ),
              ),
            // Tap mode toggle: click vs native touch on the picture.
            if (_canPlay && widget.gameMode)
              Positioned(
                top: 12,
                left: 12,
                child: _ModeChip(
                  label: widget.tapAsTouch
                      ? OsmiumStrings.tapAsTouch
                      : OsmiumStrings.tapAsMouse,
                  icon: widget.tapAsTouch ? Icons.touch_app : Icons.mouse,
                  onTap: () =>
                      widget.onTapModeChanged?.call(!widget.tapAsTouch),
                ),
              ),
            // While the editor is open, this sits above the look pad but
            // below the buttons: empty taps close the editor, button taps
            // still reach the buttons (and open their level-2 view).
            if (widget.editorOpen)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onCloseEditor,
                ),
              ),
            for (final button in widget.buttons)
              if (!_buttonsHidden ||
                  widget.editing ||
                  widget.editorOpen ||
                  button.action == TouchButtonAction.toggleVisibility)
                _buildButton(context, _displayButton(button), area, base),
          ],
        );
      },
    );
  }

  TouchButtonSpec _displayButton(TouchButtonSpec button) {
    if (_draggingButton?.id == button.id) return _draggingButton!;
    if (_resizingButton?.id == button.id) return _resizingButton!;
    return button;
  }

  Widget _buildButton(
    BuildContext context,
    TouchButtonSpec button,
    Size area,
    double base,
  ) {
    final diameter = button.size * base;
    final left = (button.x * area.width - diameter / 2).clamp(
      0.0,
      area.width - diameter,
    );
    final top = (button.y * area.height - diameter / 2).clamp(
      0.0,
      area.height - diameter,
    );

    Widget face;
    if (button.action == TouchButtonAction.joystick) {
      final epoch = _inputEpoch;
      face = _StickPad(
        key: ValueKey((button.id, epoch)),
        button: button,
        diameter: diameter,
        opacity: button.opacity,
        editing: widget.editing,
        canPlay: () => epoch == _inputEpoch && _canPlay,
        onDirection: (delta, radius) =>
            _onStickDirection(button, delta, radius),
        onAim: button.aimDrag ? _turn : null,
        onRelease: () => _releaseStick(button.id),
        onBeginMove: () => _beginMove(button),
        onMove: (delta) => _updateMove(delta, area),
        onEndMove: _endMove,
        onLongPress: () => widget.onEditButton?.call(button),
        onTap: widget.editorOpen || widget.editing
            ? () => widget.onEditButton?.call(button)
            : null,
      );
    } else if (_canPlay && button.action.commandKey != null) {
      final l10n = context.l10n;
      final visibility = button.action == TouchButtonAction.toggleVisibility;
      face = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _activateCommand(button.action),
        child: _ButtonFace(
          label: visibility && !button.hasCustomLabel
              ? (_buttonsHidden ? l10n.showButtons : l10n.hideButtons)
              : button.label,
          opacity: button.opacity,
          editing: false,
          pressed: visibility && _buttonsHidden,
          diameter: diameter,
        ),
      );
    } else if (_canPlay) {
      face = Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) => _pressButton(button, event),
        onPointerMove: (event) => _dragAimButton(button, event),
        onPointerUp: (event) => _releaseButton(button, event.pointer),
        onPointerCancel: (event) =>
            _releaseButton(button, event.pointer, canceled: true),
        child: _ButtonFace(
          label: button.label,
          opacity: button.opacity,
          editing: false,
          pressed:
              _latchedButtons.contains(button.id) ||
              (!button.toggle && _buttonPresses.containsKey(button.id)),
          diameter: diameter,
        ),
      );
    } else {
      face = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.editorOpen || widget.editing
            ? () => widget.onEditButton?.call(button)
            : null,
        onLongPress: widget.editing
            ? () => widget.onEditButton?.call(button)
            : null,
        onPanStart: widget.editing ? (_) => _beginMove(button) : null,
        onPanUpdate: widget.editing
            ? (details) => _updateMove(details.delta, area)
            : null,
        onPanEnd: widget.editing ? (_) => _endMove() : null,
        onPanCancel: widget.editing ? _endMove : null,
        child: _ButtonFace(
          label: button.label,
          opacity: button.opacity,
          editing: widget.editing,
          diameter: diameter,
        ),
      );
    }

    // In picture-edit mode add a bottom-right handle for direct resizing.
    // It sits outside the face so it never steals the move gesture.
    if (widget.editing) {
      face = Stack(
        clipBehavior: Clip.none,
        children: [
          // The face must get tight constraints from the Stack, otherwise
          // the stick's circle (which has no intrinsic size) collapses to a
          // dot. Positioned.fill makes it fill the fixed diameter box.
          Positioned.fill(child: face),
          if (button.id == widget.selectedButtonId)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: OsmiumColors.accentOnGlass, width: 2),
                  ),
                ),
              ),
            ),
          Positioned(
            right: -6,
            bottom: -6,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) => _beginResize(button),
              onPanUpdate: (details) => _updateResize(details.delta, area),
              onPanEnd: (_) => _endResize(),
              onPanCancel: _endResize,
              child: Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: OsmiumColors.accentOnGlass,
                  border: Border.all(color: Colors.black, width: 1.5),
                  boxShadow: const [
                    BoxShadow(color: Colors.black54, blurRadius: 4),
                  ],
                ),
                child: const Icon(
                  Icons.open_in_full,
                  size: 13,
                  color: Colors.black,
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Positioned(
      key: ValueKey(button.id),
      left: left,
      top: top,
      width: diameter,
      height: diameter,
      child: IgnorePointer(
        ignoring: !_canPlay && !widget.editing && !widget.editorOpen,
        child: face,
      ),
    );
  }
}

class _ButtonFace extends StatelessWidget {
  const _ButtonFace({
    required this.label,
    required this.opacity,
    required this.editing,
    this.pressed = false,
    required this.diameter,
  });

  final String label;
  final double opacity;
  final bool editing;
  final bool pressed;
  final double diameter;

  @override
  Widget build(BuildContext context) {
    // The session surface is always dark, regardless of the app theme.
    final fill = pressed
        ? OsmiumColors.accentOnGlass.withValues(alpha: 0.32)
        : OsmiumColors.sessionGlassFill;
    final border = editing || pressed
        ? OsmiumColors.accentOnGlass.withValues(alpha: 0.9)
        : Colors.white.withValues(alpha: 0.35 * opacity);

    return Opacity(
      opacity: opacity.clamp(0.2, 1.0).toDouble(),
      child: Container(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: fill,
          border: Border.all(color: border, width: editing ? 2 : 1),
        ),
        alignment: Alignment.center,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Text(
              label,
              maxLines: 2,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontSize: label == '`' ? 22 : 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StickPad extends StatefulWidget {
  const _StickPad({
    super.key,
    required this.button,
    required this.diameter,
    required this.opacity,
    required this.editing,
    required this.canPlay,
    required this.onDirection,
    this.onAim,
    required this.onRelease,
    required this.onMove,
    this.onBeginMove,
    this.onEndMove,
    this.onLongPress,
    this.onTap,
  });

  final TouchButtonSpec button;
  final double diameter;

  /// Same 0..1 level the labelled buttons use; kept at 0.2 minimum so the pad
  /// never becomes invisible (it would still swallow touches).
  final double opacity;
  final bool editing;
  final ValueGetter<bool> canPlay;
  final void Function(Offset delta, double radius) onDirection;
  final ValueChanged<Offset>? onAim;
  final VoidCallback onRelease;
  final void Function(Offset delta) onMove;
  final VoidCallback? onBeginMove;
  final VoidCallback? onEndMove;
  final VoidCallback? onLongPress;
  final VoidCallback? onTap;

  @override
  State<_StickPad> createState() => _StickPadState();
}

class _StickPadState extends State<_StickPad> {
  static const _aimEdgeSlop = 4.0;
  Offset _knob = Offset.zero;
  int? _pointer;
  Offset? _previousPosition;
  bool _aiming = false;

  bool get _canPlay => mounted && widget.canPlay();

  @override
  void dispose() {
    if (_pointer != null && widget.canPlay()) {
      _pointer = null;
      widget.onRelease();
    }
    super.dispose();
  }

  void _reset(PointerEvent event) {
    if (!_canPlay || _pointer != event.pointer) return;
    _pointer = null;
    _previousPosition = null;
    _aiming = false;
    if (_knob != Offset.zero) setState(() => _knob = Offset.zero);
    widget.onRelease();
  }

  void _update(PointerEvent event) {
    if (!_canPlay) return;
    if (event is PointerDownEvent) {
      if (_pointer != null) return;
      _pointer = event.pointer;
    } else if (_pointer != event.pointer) {
      return;
    }
    final local = event.localPosition;
    final radius = widget.diameter / 2;
    var delta = local - Offset(radius, radius);
    final max = radius * 0.62;
    final distance = delta.distance;
    final previous = _previousPosition;
    _previousPosition = local;
    final onAim = widget.onAim;
    if (onAim != null &&
        previous != null &&
        _knob.distance >= max * 0.95 &&
        distance > max + (_aiming ? 0 : _aimEdgeSlop)) {
      _aiming = true;
      onAim(local - previous);
      return;
    }
    _aiming = false;
    if (distance > max) {
      delta = delta / distance * max;
    }
    setState(() => _knob = delta);
    widget.onDirection(delta, max);
  }

  @override
  Widget build(BuildContext context) {
    final accent = OsmiumColors.accentOnGlass;
    final active = _knob.distance > 0.5;
    final radius = widget.diameter / 2;
    final knobSize = widget.diameter * 0.38;
    final showName = widget.button.hasCustomLabel;

    final face = Opacity(
      opacity: widget.opacity.clamp(0.2, 1.0).toDouble(),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 90),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: OsmiumColors.sessionGlassFill,
          border: Border.all(
            color: widget.editing || active
                ? accent.withValues(alpha: 0.9)
                : Colors.white.withValues(alpha: 0.28),
            width: widget.editing || active ? 2 : 1.2,
          ),
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (!showName)
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.3),
                ),
              ),
            Positioned(
              left: radius + _knob.dx - knobSize / 2,
              top: radius + _knob.dy - knobSize / 2,
              child: Container(
                width: knobSize,
                height: knobSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: active
                      ? accent.withValues(alpha: 0.85)
                      : Colors.white.withValues(alpha: 0.22),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.55),
                    width: 1,
                  ),
                  boxShadow: active
                      ? [
                          BoxShadow(
                            color: accent.withValues(alpha: 0.45),
                            blurRadius: 10,
                          ),
                        ]
                      : null,
                ),
              ),
            ),
            if (showName)
              IgnorePointer(
                child: SizedBox(
                  width: widget.diameter * 0.72,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      widget.button.label,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        shadows: [Shadow(blurRadius: 3, color: Colors.black)],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    if (_canPlay) {
      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _update,
        onPointerMove: _update,
        onPointerUp: _reset,
        onPointerCancel: _reset,
        child: face,
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onPanStart: widget.editing ? (_) => widget.onBeginMove?.call() : null,
      onPanUpdate: widget.editing
          ? (details) => widget.onMove(details.delta)
          : null,
      onPanEnd: widget.editing ? (_) => widget.onEndMove?.call() : null,
      onPanCancel: widget.editing ? widget.onEndMove : null,
      child: face,
    );
  }
}

/// Small floating chip that toggles tap-as-touch on the picture.
class _ModeChip extends StatelessWidget {
  const _ModeChip({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xCC151A24),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: OsmiumColors.sessionGlassBorder,
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: Colors.white),
            const SizedBox(width: 6),
            Text(
              label,
              style: const TextStyle(fontSize: 11, color: Colors.white),
            ),
          ],
        ),
      ),
    );
  }
}
