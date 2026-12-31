import 'dart:async';
import 'package:osmium_network/remote_ink.dart';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_miuix/miuix.dart';

import 'package:osmium_mobile/core/models/host_status.dart';
import 'package:osmium_mobile/core/models/osmium_settings.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/services/session/remote_session_controller.dart';
import 'package:osmium_mobile/services/session/touch_input_router.dart';
import 'package:osmium_mobile/ui/session/widgets/session_display_slide.dart';
import 'package:osmium_mobile/ui/session/widgets/session_signals.dart';
import 'package:osmium_mobile/ui/session/widgets/virtual_keyboard_overlay.dart'
    show KeyboardCover;
import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';

enum _TwoFingerMode { undecided, pinch, scroll }

class _TapRipple {
  _TapRipple({
    required this.position,
    required this.isRightClick,
    required this.startUs,
  });

  final Offset position;
  final bool isRightClick;

  /// Microseconds on [_TouchControlLayerState._rippleTicker] when the ripple
  /// started. Ages are measured against the ticker, never against wall time.
  final int startUs;
}

/// Lets the ripple painter repaint from a ticker without rebuilding widgets.
class _RippleRepaint extends ChangeNotifier {
  void tick() => notifyListeners();
}

/// Core remote video canvas & gesture engine.
/// - One finger: tap clicks; sliding pans the zoomed picture, or moves the
///   pointer when there is nothing to pan; holding arms a press that drags with
///   the left button once the finger moves, or right-clicks on release.
/// - [ControlMode.directTouch] acts where the finger is. [ControlMode.precisionMouse]
///   acts at a relative trackpad cursor that the zoomed view follows.
/// - Two fingers: pinch zooms (1x..4x), sliding scrolls, a tap right-clicks.
/// - Haptics only confirm what the eye cannot: the hold arming, the drag lock.
/// - On hosts that take Windows touch input, one finger in
///   [ControlMode.directTouch] is forwarded as a touchscreen contact and
///   Windows recognises taps, holds and swipes itself. When the picture is
///   zoomed, a quick single-finger slide pans the zoomed view instead (hold
///   first to drag on the host). Two fingers stay the phone's: pinch zooms the
///   picture, sliding scrolls the host, and a tap right-clicks.
class TouchControlLayer extends StatefulWidget {
  static const Key zoomBadgeKey = ValueKey('zoom-reset-badge');
  static const Key precisionDockKey = ValueKey('precision-mouse-dock');

  const TouchControlLayer({
    super.key,
    required this.controller,
    required this.signals,
    required this.videoReveal,
    required this.controlMode,
    required this.sensitivity,
    required this.precisionMouseAccelerationEnabled,
    this.cursorScale = 1.0,
    required this.magnifierEnabled,
    this.showPrecisionDock = true,
    this.onClosePrecisionDock,
    this.precisionDockBoundsKey,
    this.pinchZoomEnabled = true,
    this.displayMode = DisplayMode.fit,
    this.devicePixelRatio = 1.0,
    required this.enableHaptics,
    this.touchRipples = true,
    required this.onUserInteraction,
    this.keyboardCover,
    this.gesturesEnabled = true,
    this.inputOverlayBuilder,
  });

  final RemoteSessionController controller;
  final SessionSignals signals;

  /// 0..1: fades and slightly scales the video in when the first frame lands.
  final Animation<double> videoReveal;
  final ControlMode controlMode;
  final double sensitivity;
  final bool precisionMouseAccelerationEnabled;
  final double cursorScale;
  final bool magnifierEnabled;
  final bool showPrecisionDock;
  final VoidCallback? onClosePrecisionDock;
  final GlobalKey? precisionDockBoundsKey;
  final bool pinchZoomEnabled;

  /// Picture placement chosen in the control panel (#9).
  final DisplayMode displayMode;

  /// Physical pixels per logical pixel, used by [DisplayMode.original].
  final double devicePixelRatio;
  final bool enableHaptics;
  final bool touchRipples;
  final VoidCallback onUserInteraction;
  final bool gesturesEnabled;
  final Widget Function(
    TouchInputRouter input,
    Offset Function(Offset) placeCursor,
    ValueChanged<Offset> moveCursor,
  )?
  inputOverlayBuilder;

  final ValueListenable<KeyboardCover>? keyboardCover;

  @override
  State<TouchControlLayer> createState() => TouchControlLayerState();
}

class _DockPress {
  _DockPress(PointerDownEvent event, this.button)
    : position = event.position,
      time = event.timeStamp;

  final int? button;
  Offset position;
  Duration time;
}

class TouchControlLayerState extends State<TouchControlLayer>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  // Video zoom & pan transform
  double _zoom = 1.0;
  Offset _pan = Offset.zero;
  Size _lastViewport = Size.zero;
  bool _zoomBadgeVisible = false;
  Timer? _zoomBadgeTimer;
  static const Duration _zoomBadgeHold = Duration(seconds: 3);

  static Alignment _savedDockAlignment = const Alignment(0.86, 0.88);
  final ValueNotifier<Alignment> _dockAlignment = ValueNotifier(
    _savedDockAlignment,
  );
  final Map<int, _DockPress> _dockPresses = {};
  int? _dockMovePointer;
  late TouchInputRouter _input = _createInputRouter(widget.controller);
  final Object _screenDragOwner = Object();
  final Object _lockedDragOwner = Object();
  final Object _physicalMouseOwner = Object();

  // Vertical shift to keep the host caret clear of the keyboard.
  double _lift = 0.0;
  double _liftGoal = 0.0;
  EdgeInsets _padding = EdgeInsets.zero;
  Rect? _restingVideo;
  late final AnimationController _liftAnim;

  // Virtual cursor normalized coordinates [0..1] for precisionMouse mode.
  // Driven as a notifier so pointer movement repaints the cursor layer only.
  final ValueNotifier<Offset> _cursorNorm = ValueNotifier(
    const Offset(0.5, 0.5),
  );
  bool _precisionDragging = false;
  bool _isFineMoving = false;
  Timer? _fineMoveFadeTimer;
  late final AnimationController _loupe;
  late final AnimationController _zoomSpring;
  late final Listenable _cursorRepaint;

  // InputMouseButton ids: 1 left, 2 middle, 3 right.
  static const int _leftButton = 1;
  static const int _rightButton = 3;
  static const double _trackpadWheelUnitsPerPixel = 120 / 96;

  static const Duration _holdDelay = Duration(milliseconds: 380);
  static const double _dockMoveSlop = 2.0;
  static const Duration _twoFingerTapWindow = Duration(milliseconds: 400);
  static const double _touchSlop = 8.0;
  // Two-finger jitter allowed before a tap becomes a pinch or a scroll.
  static const double _pinchSlop = 18.0;
  static const double _scrollSlop = 14.0;
  // Matches the Windows default double-click time.
  static const Duration _doubleTapWindow = Duration(milliseconds: 500);
  static const double _doubleTapSlop = 32.0;

  // The last left tap in direct touch, kept briefly so the next tap can land
  // on the exact same host pixel.
  Offset? _lastTapPos;
  Offset? _lastTapNorm;
  Timer? _doubleTapTimer;

  // Keep the first click local until we know whether it starts a drag.
  Timer? _pendingPrecisionTap;
  ({Duration time, Offset position})? _sentPrecisionTap;
  bool _tapDragCandidate = false;

  // Single-finger tracking
  final Map<int, Offset> _activePointers = {};
  final Map<int, TouchContact> _remoteContacts = {};
  Offset? _downPos;
  Offset? _lastSinglePos;
  Duration _lastSingleTime = Duration.zero;
  bool _movedBeyondSlop = false;
  bool _armed = false;
  bool _dragging = false;
  // Set once a second finger joins; the finger left behind does nothing.
  bool _singleConsumed = false;
  Timer? _longPressTimer;

  // Native touch: the lone finger forwarded as a touchscreen contact and its
  // position on the host display. Whether the host takes touch (and whether
  // the picture is zoomed) is decided when a gesture starts, so a status push
  // or settling zoom cannot split one gesture in two.
  int? _touchPointer;
  Offset _touchDownAt = Offset.zero;
  Offset _touchLastPos = Offset.zero;
  Offset _touchNorm = Offset.zero;
  bool _touchDownSent = false;
  bool _touchTapSupported = false;
  bool _touchTravelled = false;
  bool _touchZoomed = false;
  bool _touchPanning = false;
  bool _touchMovePending = false;
  // A tap right after a tap nearby lands on that tap's host spot, so Windows
  // pairs the two into a double tap (see [_click]).
  Offset _touchTapPos = Offset.zero;
  Timer? _touchDownTimer;
  // With zoom off every contact is forwarded; a lone one is pinned to its
  // landing spot (or the previous tap's) until it slides past the slop.
  int? _soloPointer;
  Offset _soloDownAt = Offset.zero;
  Offset _soloTapPos = Offset.zero;
  Offset _soloNorm = Offset.zero;
  Timer? _touchHeartbeat;
  // Long enough for the second finger of a pinch to land before the host
  // sees the first.
  static const Duration _touchDownDelay = Duration(milliseconds: 80);
  // The host cancels contacts it has not heard about for 1.5 s.
  static const Duration _touchHeartbeatInterval = Duration(milliseconds: 250);

  // Two-finger tracking
  _TwoFingerMode _twoMode = _TwoFingerMode.undecided;
  double _initialPinchDist = 0.0;
  double _initialZoom = 1.0;
  Offset _lastMultiFocal = Offset.zero;
  Offset _multiStartFocal = Offset.zero;
  Offset _multiTapPos = Offset.zero;
  bool _multiTapEligible = false;
  Timer? _multiTapTimer;
  double _scrollAccumY = 0.0;
  double _scrollAccumX = 0.0;
  int _physicalMouseButtons = 0;

  // Subtle tap feedback ripples, animated by one ticker + repaint notifier.
  final List<_TapRipple> _ripples = [];
  late final _RippleRepaint _rippleRepaint;
  late final Ticker _rippleTicker;
  int _rippleClockUs = 0;
  static const int _rippleLifeUs = 340000;

  int _buildCount = 0;

  /// Test hooks: proves stats ticks don't rebuild the video surface and that
  /// the ripple ticker starts and clears on its own.
  @visibleForTesting
  int get debugBuildCount => _buildCount;

  @visibleForTesting
  int get activeRippleCount => _ripples.length;

  @visibleForTesting
  bool get debugRippleTicking => _rippleTicker.isTicking;

  @visibleForTesting
  double get debugZoom => _zoom;

  @visibleForTesting
  Offset get debugPan => _pan;

  @visibleForTesting
  double get debugLift => _lift;

  bool get _acceptsPointerEvents => mounted && widget.gesturesEnabled;

  bool get _showDock =>
      _acceptsPointerEvents &&
      widget.controlMode == ControlMode.precisionMouse &&
      widget.showPrecisionDock;

  static TouchInputRouter _createInputRouter(
    RemoteSessionController controller,
  ) => TouchInputRouter(
    sendKey: controller.sendKey,
    sendMouseButton: controller.sendMouseButton,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _rippleRepaint = _RippleRepaint();
    _rippleTicker = createTicker(_onRippleTick);
    _loupe = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
      reverseDuration: const Duration(milliseconds: 260),
    );
    _zoomSpring = AnimationController.unbounded(vsync: this)
      ..addListener(_onZoomSpringTick);
    _liftAnim = AnimationController.unbounded(vsync: this)
      ..addListener(_onLiftTick);
    _cursorRepaint = Listenable.merge([_cursorNorm, _loupe]);
    widget.signals.textFocus.addListener(_updateLift);
    widget.signals.video.addListener(_onVideoChanged);
    widget.signals.hostStatus.addListener(_handleHostDesktopChanged);
    widget.signals.revision.addListener(_checkPhysicalMouse);
    widget.keyboardCover?.addListener(_followKeyboard);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final padding = MediaQuery.paddingOf(context);
    if (padding != _padding) {
      _padding = padding;
      _restingVideo = null;
    }
  }

  @override
  void didUpdateWidget(covariant TouchControlLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final controllerChanged = widget.controller != oldWidget.controller;
    if (controllerChanged ||
        widget.controlMode != oldWidget.controlMode ||
        (!widget.gesturesEnabled && oldWidget.gesturesEnabled)) {
      _cancelGestures(oldWidget.controller);
      _setLoupe(false);
    }
    if (controllerChanged) {
      _input.releaseAll();
      _input = _createInputRouter(widget.controller);
    }
    if (widget.displayMode != oldWidget.displayMode) _forgetTap();
    if (widget.signals != oldWidget.signals) {
      oldWidget.signals.textFocus.removeListener(_updateLift);
      widget.signals.textFocus.addListener(_updateLift);
      oldWidget.signals.video.removeListener(_onVideoChanged);
      widget.signals.video.addListener(_onVideoChanged);
      oldWidget.signals.hostStatus.removeListener(_handleHostDesktopChanged);
      widget.signals.hostStatus.addListener(_handleHostDesktopChanged);
      oldWidget.signals.revision.removeListener(_checkPhysicalMouse);
      widget.signals.revision.addListener(_checkPhysicalMouse);
    }
    if (widget.keyboardCover != oldWidget.keyboardCover) {
      oldWidget.keyboardCover?.removeListener(_followKeyboard);
      widget.keyboardCover?.addListener(_followKeyboard);
      WidgetsBinding.instance.addPostFrameCallback((_) => _followKeyboard());
    }
    if (widget.magnifierEnabled != oldWidget.magnifierEnabled) {
      _setLoupe(
        widget.magnifierEnabled && _isFineMoving ||
            _precisionDragging && widget.magnifierEnabled,
      );
    }
    if (widget.pinchZoomEnabled != oldWidget.pinchZoomEnabled) {
      _cancelRemoteContacts();
      if (_touchPointer != null) {
        _activePointers.remove(_touchPointer);
        _touchLift(TouchPhase.cancel);
      }
    }
    if (!_showDock && (_dockPresses.isNotEmpty || _precisionDragging)) {
      _cancelDockPresses();
      _setLoupe(_isFineMoving || _dragging);
    }
    if (!widget.pinchZoomEnabled && oldWidget.pinchZoomEnabled) {
      _cancelSingleFingerPending();
      _resetSingle();
      _multiTapTimer?.cancel();
      _multiTapEligible = false;
      _twoMode = _TwoFingerMode.undecided;
      _activePointers.clear();
      _clearZoom();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted || state == AppLifecycleState.resumed) return;
    setState(() => _cancelGestures(widget.controller));
    _setLoupe(false);
  }

  void _cancelGestures(RemoteSessionController controller) {
    _cancelRemoteContacts(controller);
    if (_touchPointer != null) {
      _touchLift(TouchPhase.cancel, controller: controller);
    }
    _cancelSingleFingerPending();
    _resetSingle();
    _cancelDockPresses();
    _syncPhysicalMouseButtons(0);
    _fineMoveFadeTimer?.cancel();
    _isFineMoving = false;
    _activePointers.clear();
    _multiTapTimer?.cancel();
    _multiTapEligible = false;
    _twoMode = _TwoFingerMode.undecided;
    _forgetTap();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelGestures(widget.controller);
    _input.releaseAll();
    _zoomBadgeTimer?.cancel();
    _rippleTicker.dispose();
    _rippleRepaint.dispose();
    widget.signals.textFocus.removeListener(_updateLift);
    widget.signals.video.removeListener(_onVideoChanged);
    widget.signals.hostStatus.removeListener(_handleHostDesktopChanged);
    widget.signals.revision.removeListener(_checkPhysicalMouse);
    widget.keyboardCover?.removeListener(_followKeyboard);
    _loupe.dispose();
    _zoomSpring.dispose();
    _liftAnim.dispose();
    _cursorNorm.dispose();
    _dockAlignment.dispose();
    super.dispose();
  }

  void _followKeyboard() => _updateLift(trackKeyboard: true);

  void _onVideoChanged() {
    if (widget.controller.displaySwitch.value?.ready == false &&
        !_lastViewport.isEmpty) {
      _pan = _clampPan(_pan, _zoom, _lastViewport);
    }
    _updateLift();
  }

  void _updateLift({bool trackKeyboard = false}) {
    if (!mounted) return;
    final goal = _liftTarget();
    if (goal == _liftGoal || (goal > 0 && (goal - _liftGoal).abs() < 0.5)) {
      return;
    }
    _liftGoal = goal;
    final followFrame = trackKeyboard && _lift - goal <= 48;
    if (followFrame || OsmiumMotion.reduced(context)) {
      _liftAnim.value = goal;
    } else {
      _liftAnim.animateTo(
        goal,
        duration: trackKeyboard ? OsmiumMotion.quick : OsmiumMotion.small,
        curve: Curves.easeOutCubic,
      );
    }
  }

  double _liftTarget() {
    final cover = widget.keyboardCover?.value;
    if (cover == null || _lastViewport.isEmpty) return 0;
    final floating = cover.floating;
    if (floating == null && cover.height <= 0) return 0;
    final resting = _restingRect(_lastViewport, _videoPixels());
    final visibleBottom = math.max(
      _padding.top,
      _lastViewport.height - cover.height,
    );
    final visibleHeight = visibleBottom - _padding.top;
    final bottomLift = math.max(
      0.0,
      math.min(resting.bottom, _lastViewport.height) - visibleBottom,
    );
    final focus = widget.signals.textFocus.value;
    final caret = focus.caret;
    if (!focus.active ||
        caret == null ||
        !caret.isFinite ||
        caret.height <= 0 ||
        caret.bottom <= 0 ||
        caret.top >= 1) {
      return floating == null ? bottomLift : 0;
    }
    final top = resting.top + caret.top.clamp(0.0, 1.0) * resting.height;
    final bottom = resting.top + caret.bottom.clamp(0.0, 1.0) * resting.height;
    if (floating != null) {
      // Use the unshifted video so avoiding the keyboard doesn't undo itself.
      final left = resting.left + caret.left * resting.width;
      final right = resting.left + caret.right * resting.width;
      if (!floating.overlaps(Rect.fromLTRB(left, top, right, bottom))) return 0;
      final above = floating.top - _padding.top;
      final below = _lastViewport.height - _padding.bottom - floating.bottom;
      final spare = math.max(above, below) - (bottom - top);
      if (spare < 0) return 0;
      final gap = math.min(12.0, spare / 2);
      return above >= below
          ? bottom + gap - floating.top
          : top - gap - floating.bottom;
    }
    final gap = math.min(12.0, visibleHeight / 6);
    final minLift = math.max(0.0, bottom + gap - visibleBottom);
    final maxLift = math.max(minLift, top - _padding.top - gap);
    return bottomLift.clamp(minLift, maxLift);
  }

  void _onLiftTick() {
    if (!mounted) return;
    setState(() => _lift = _liftAnim.value);
  }

  void _hapticMedium() {
    if (widget.enableHaptics) OsmiumHaptics.confirm();
  }

  void _hapticHeavy() {
    if (widget.enableHaptics) OsmiumHaptics.lock();
  }

  void _onRippleTick(Duration elapsed) {
    _rippleClockUs = elapsed.inMicroseconds;
    _ripples.removeWhere((r) => _rippleClockUs - r.startUs > _rippleLifeUs);
    _rippleRepaint.tick();
    if (_ripples.isEmpty) _rippleTicker.stop();
  }

  void _addRipple(Offset pos, {bool rightClick = false}) {
    if (!widget.touchRipples) return;
    if (!_rippleTicker.isTicking) {
      _rippleClockUs = 0;
      _rippleTicker.start();
    }
    _ripples.add(
      _TapRipple(
        position: pos,
        isRightClick: rightClick,
        startUs: _rippleClockUs,
      ),
    );
    _rippleRepaint.tick();
  }

  double _aspectFrom(Size video) => (video.width > 0 && video.height > 0)
      ? (video.width / video.height)
      : (16.0 / 9.0);

  Size _videoPixels() {
    final stats = widget.controller.stats;
    final host = widget.controller.hostStatus;
    final videoW = (stats.videoWidth > 0 ? stats.videoWidth : host.streamWidth)
        .toDouble();
    final videoH =
        (stats.videoHeight > 0 ? stats.videoHeight : host.streamHeight)
            .toDouble();
    return Size(videoW, videoH);
  }

  /// Computes the rendered video rectangle inside the full widget viewport,
  /// taking the display mode, zoom and pan into account.
  Rect _computeVideoRect(Size viewport) =>
      _rectForPixels(viewport, _videoPixels());

  /// Base picture box for the current display mode, before zoom and pan.
  Size _baseSize(Size viewport, Size video) {
    switch (widget.displayMode) {
      case DisplayMode.stretch:
        return viewport;
      case DisplayMode.original:
        // One host pixel per physical screen pixel.
        final dpr = widget.devicePixelRatio > 0 ? widget.devicePixelRatio : 1.0;
        final w = (video.width > 0 ? video.width : viewport.width * dpr) / dpr;
        final h =
            (video.height > 0 ? video.height : viewport.height * dpr) / dpr;
        return Size(w, h);
      case DisplayMode.fit:
        final aspect = _aspectFrom(video);
        final viewAspect = viewport.width / math.max(1.0, viewport.height);
        if (viewAspect > aspect) {
          return Size(viewport.height * aspect, viewport.height);
        }
        return Size(viewport.width, viewport.width / aspect);
    }
  }

  Rect _rectForPixels(Size viewport, Size video) =>
      _restingRect(viewport, video).translate(0, -_lift);

  Rect _restingRect(Size viewport, Size video) {
    final base = _baseSize(viewport, video);
    final scaledW = base.width * _zoom;
    final scaledH = base.height * _zoom;
    final cx = viewport.width / 2 + _pan.dx;
    final cy = viewport.height / 2 + _pan.dy;
    return Rect.fromCenter(
      center: Offset(cx, cy),
      width: scaledW,
      height: scaledH,
    );
  }

  /// Keeps the picture's edges from pulling inside the viewport; an axis that
  /// still fits stays centred.
  Offset _clampPan(Offset rawPan, double zoom, Size viewport) {
    final base = _baseSize(viewport, _videoPixels());
    final maxDx = math.max(0.0, (base.width * zoom - viewport.width) / 2);
    final maxDy = math.max(0.0, (base.height * zoom - viewport.height) / 2);
    if (maxDx <= 0.01 && maxDy <= 0.01) return Offset.zero;
    return Offset(
      rawPan.dx.clamp(-maxDx, maxDx),
      rawPan.dy.clamp(-maxDy, maxDy),
    );
  }

  bool get _zoomed => _zoom > 1.01;

  /// True when the picture overflows the viewport, so two fingers can pan it
  /// even without zoom (original-resolution mode).
  bool _canPan(Size viewport) {
    final base = _baseSize(viewport, _videoPixels());
    return base.width * _zoom > viewport.width + 0.5 ||
        base.height * _zoom > viewport.height + 0.5;
  }

  /// Fades the precision loupe in and out; it never pops.
  void _setLoupe(bool want) {
    if (!mounted) return;
    final reduced = OsmiumMotion.reduced(context);
    if (!widget.magnifierEnabled) want = false;
    if (want) {
      if (_loupe.value < 1) {
        if (reduced) {
          _loupe.value = 1;
        } else {
          _loupe.forward();
        }
      }
    } else if (_loupe.value > 0) {
      if (reduced) {
        _loupe.value = 0;
      } else {
        _loupe.reverse();
      }
    }
  }

  void _syncZoomBadge({required bool autoHide}) {
    _zoomBadgeTimer?.cancel();
    if (_zoom <= 1.05) {
      if (_zoomBadgeVisible) setState(() => _zoomBadgeVisible = false);
      return;
    }
    if (!_zoomBadgeVisible) setState(() => _zoomBadgeVisible = true);
    if (autoHide) {
      _zoomBadgeTimer = Timer(_zoomBadgeHold, () {
        if (mounted && _zoomBadgeVisible) {
          setState(() => _zoomBadgeVisible = false);
        }
      });
    }
  }

  /// Springs zoom back to 1 after a pinch released below it, and re-clamps a
  /// pan that no longer fits the final zoom.
  void _settleZoom(Size viewport) {
    final target = _zoom.clamp(1.0, 4.0);
    if ((_zoom - target).abs() < 0.001) {
      final clamped = _clampPan(_pan, _zoom, viewport);
      if (clamped != _pan) setState(() => _pan = clamped);
      _syncZoomBadge(autoHide: true);
      return;
    }
    if (OsmiumMotion.reduced(context)) {
      setState(() {
        _zoom = target;
        _pan = _clampPan(_pan, target, viewport);
      });
      _syncZoomBadge(autoHide: true);
    } else {
      _zoomSpring.animateWith(
        SpringSimulation(OsmiumMotion.standard, _zoom, target, 0),
      );
      _syncZoomBadge(autoHide: true);
    }
  }

  void _onZoomSpringTick() {
    if (!mounted) return;
    final next = _zoomSpring.value.clamp(0.88, 4.0);
    setState(() {
      _zoom = next;
      _pan = _clampPan(_pan, next, _lastViewport);
      if (_zoom <= 1.05 && _zoomBadgeVisible) {
        _zoomBadgeTimer?.cancel();
        _zoomBadgeVisible = false;
      }
    });
  }

  Offset _viewportToNorm(Offset localPos, Rect videoRect) {
    final nx = ((localPos.dx - videoRect.left) / math.max(1.0, videoRect.width))
        .clamp(0.0, 1.0);
    final ny = ((localPos.dy - videoRect.top) / math.max(1.0, videoRect.height))
        .clamp(0.0, 1.0);
    return Offset(nx, ny);
  }

  Offset _normToViewport(Offset norm, Rect videoRect) {
    return Offset(
      videoRect.left + norm.dx * videoRect.width,
      videoRect.top + norm.dy * videoRect.height,
    );
  }

  /// Moves the host pointer to [pos] on screen (direct touch semantics).
  Offset _pointAt(Offset pos, Size viewport) {
    final norm = _placeCursor(pos, viewport);
    widget.controller.sendAbsoluteMouse(norm.dx, norm.dy);
    return norm;
  }

  Offset _placeCursor(Offset pos, Size viewport) {
    final norm = _viewportToNorm(pos, _computeVideoRect(viewport));
    _cursorNorm.value = norm;
    return norm;
  }

  void _sendPointer(Offset norm) {
    _cursorNorm.value = norm;
    widget.controller.sendAbsoluteMouse(norm.dx, norm.dy);
  }

  Offset _relativeFraction = Offset.zero;

  void _moveMappedCursor(Offset step, Size viewport) {
    if (!_acceptsPointerEvents) return;
    final rect = _computeVideoRect(viewport);
    if (rect.isEmpty) return;
    final host = widget.signals.hostStatus.value;
    final width = math.max(1, host.nativeWidth);
    final height = math.max(1, host.nativeHeight);
    final delta = Offset(
      step.dx * widget.sensitivity / rect.width,
      step.dy * widget.sensitivity / rect.height,
    );
    final current = _cursorNorm.value;
    final next = Offset(
      (current.dx + delta.dx).clamp(0.0, 1.0),
      (current.dy + delta.dy).clamp(0.0, 1.0),
    );
    // The game look pad must stay relative even when the host cursor is
    // visible. Absolute coordinates stop producing movement at the edge of
    // the video frame, which prevents continuous turning.
    final raw = Offset(delta.dx * width, delta.dy * height) + _relativeFraction;
    final pixels = Offset(raw.dx.roundToDouble(), raw.dy.roundToDouble());
    _relativeFraction = raw - pixels;
    _cursorNorm.value = next;
    if (pixels != Offset.zero) {
      widget.controller.sendRelativeMouse(pixels.dx, pixels.dy);
    }
    _keepCursorInView(viewport);
  }

  void _moveCursorBy(Offset step, Size viewport, Duration elapsed) {
    final videoRect = _computeVideoRect(viewport);
    var gain = widget.sensitivity;
    if (widget.precisionMouseAccelerationEnabled) {
      final elapsedUs = elapsed.inMicroseconds.clamp(4000, 32000);
      final speed = step.distance * Duration.microsecondsPerSecond / elapsedUs;
      gain *= (0.45 + (speed - 60.0) / 510.0).clamp(0.45, 1.9);
    }
    final current = _cursorNorm.value;
    final next = Offset(
      (current.dx + step.dx * gain / math.max(1.0, videoRect.width)).clamp(
        0.0,
        1.0,
      ),
      (current.dy + step.dy * gain / math.max(1.0, videoRect.height)).clamp(
        0.0,
        1.0,
      ),
    );
    // The cursor moves through a notifier, so dragging in precision mode
    // repaints the cursor layer only — never the whole video surface.
    _isFineMoving = true;
    _setLoupe(true);
    _fineMoveFadeTimer?.cancel();
    _fineMoveFadeTimer = Timer(const Duration(milliseconds: 550), () {
      _isFineMoving = false;
      if (mounted) _setLoupe(_precisionDragging || _dragging);
    });
    _sendPointer(next);
    _keepCursorInView(viewport);
  }

  /// When zoomed, the picture follows the precision cursor near the edges.
  void _keepCursorInView(Size viewport) {
    if (!_zoomed && !_canPan(viewport)) return;
    const margin = 56.0;
    final p = _cursorPosition(viewport);
    double dx = 0;
    double dy = 0;
    if (p.dx < margin) {
      dx = margin - p.dx;
    } else if (p.dx > viewport.width - margin) {
      dx = viewport.width - margin - p.dx;
    }
    if (p.dy < margin) {
      dy = margin - p.dy;
    } else if (p.dy > viewport.height - margin) {
      dy = viewport.height - margin - p.dy;
    }
    if (dx == 0 && dy == 0) return;
    final next = _clampPan(_pan + Offset(dx, dy), _zoom, viewport);
    if (next != _pan) setState(() => _pan = next);
  }

  static bool _isPhysicalMouse(PointerEvent e) =>
      e.kind == PointerDeviceKind.mouse || e.kind == PointerDeviceKind.trackpad;

  void _checkPhysicalMouse() {
    if (widget.controller.viewOnly || widget.controller.pointerCaptureActive) {
      _syncPhysicalMouseButtons(0);
    }
  }

  void _syncPhysicalMouseButtons(int nextButtons) {
    if (widget.controller.viewOnly) nextButtons = 0;
    final diff = nextButtons ^ _physicalMouseButtons;
    if (diff == 0) return;
    void check(int flutterMask, int osmButton) {
      if ((diff & flutterMask) != 0) {
        final owner = (_physicalMouseOwner, osmButton);
        if ((nextButtons & flutterMask) != 0) {
          _input.setMouseButton(owner, osmButton);
        } else {
          _input.release(owner);
        }
      }
    }

    check(kPrimaryMouseButton, _leftButton);
    check(kSecondaryMouseButton, _rightButton);
    check(kMiddleMouseButton, 2);
    check(kBackMouseButton, 4);
    check(kForwardMouseButton, 5);
    _physicalMouseButtons = nextButtons;
  }

  void _onPointerHover(PointerHoverEvent e, Size viewport) {
    if (!_acceptsPointerEvents ||
        !_isPhysicalMouse(e) ||
        widget.controller.pointerCaptureActive) {
      return;
    }
    _pointAt(e.localPosition, viewport);
    _syncPhysicalMouseButtons(e.buttons);
  }

  void _onPointerSignal(PointerSignalEvent e) {
    if (!_acceptsPointerEvents ||
        e is! PointerScrollEvent ||
        widget.controller.pointerCaptureActive) {
      return;
    }
    widget.onUserInteraction();
    final rawDx = e.scrollDelta.dx;
    final rawDy = e.scrollDelta.dy;
    final unitsPerPixel = e.kind == PointerDeviceKind.trackpad
        ? _trackpadWheelUnitsPerPixel
        : 3.0;
    widget.controller.sendExternalMouseWheel(
      dx: -rawDx * unitsPerPixel,
      dy: -rawDy * unitsPerPixel,
    );
  }

  void _onPointerDown(PointerDownEvent e, Size viewport) {
    if (!_acceptsPointerEvents) return;
    widget.onUserInteraction();
    if (_isPhysicalMouse(e)) {
      if (widget.controller.pointerCaptureActive) return;
      _forgetTap();
      _discardPrecisionTap();
      _pointAt(e.localPosition, viewport);
      _syncPhysicalMouseButtons(
        e.buttons != 0 ? e.buttons : (_physicalMouseButtons | kPrimaryMouseButton),
      );
      return;
    }
    final nativeTouch =
        widget.controlMode == ControlMode.directTouch &&
        widget.controller.hostStatus.touchInput &&
        !widget.controller.hostStatus.requiresSecureDesktopInput;
    if (!widget.pinchZoomEnabled && _touchPointer != null) {
      _promoteSingleTouchToRemoteContacts();
    }
    if (_remoteContacts.isNotEmpty ||
        (_activePointers.isEmpty &&
            nativeTouch &&
            !widget.pinchZoomEnabled &&
            !widget.controller.hostStatus.touchTap)) {
      if (_remoteContacts.length >= TouchContact.maxContacts) return;
      final usedIds = _remoteContacts.values
          .map((contact) => contact.id)
          .toSet();
      final id = Iterable<int>.generate(TouchContact.maxContacts)
          .firstWhere((id) => !usedIds.contains(id));
      if (_remoteContacts.isEmpty) {
        final followUp = _followUpNorm(e.localPosition);
        _soloPointer = e.pointer;
        _soloDownAt = e.localPosition;
        _soloTapPos = followUp != null ? _lastTapPos! : e.localPosition;
        _soloNorm =
            followUp ??
            _viewportToNorm(e.localPosition, _computeVideoRect(viewport));
      } else {
        _soloPointer = null;
        _forgetTap();
      }
      _setRemoteContact(
        e,
        viewport,
        id,
        TouchPhase.down,
        norm: e.pointer == _soloPointer ? _soloNorm : null,
      );
      _touchHeartbeat ??= Timer.periodic(
        _touchHeartbeatInterval,
        (_) => widget.controller.sendTouch(_remoteContacts.values.toList()),
      );
      return;
    }
    if (_activePointers.isEmpty) {
      if (nativeTouch) {
        _activePointers[e.pointer] = e.localPosition;
        _touchDown(e, viewport);
        return;
      }
    } else if (_touchPointer != null) {
      // A second finger makes the gesture the phone's; the host forgets the
      // first one without clicking.
      _touchLift(TouchPhase.cancel);
    }
    _activePointers[e.pointer] = e.localPosition;

    if (_activePointers.length == 2) {
      _cancelSingleFingerPending();
      _forgetTap();
      final pts = _activePointers.values.toList();
      _initialPinchDist = (pts[0] - pts[1]).distance;
      _initialZoom = _zoom;
      _lastMultiFocal = (pts[0] + pts[1]) / 2;
      _multiStartFocal = _lastMultiFocal;
      // Between the fingers, not under whichever happened to land first.
      _multiTapPos = _lastMultiFocal;
      _twoMode = _TwoFingerMode.undecided;
      _scrollAccumX = 0;
      _scrollAccumY = 0;
      _multiTapEligible = true;
      _multiTapTimer?.cancel();
      _multiTapTimer = Timer(_twoFingerTapWindow, () {
        _multiTapEligible = false;
      });
      return;
    }

    if (_activePointers.length > 2) {
      _multiTapEligible = false;
      return;
    }

    _tapDragCandidate =
        widget.controlMode == ControlMode.precisionMouse &&
        _pendingPrecisionTap != null &&
        !_precisionDragging;
    if (_pendingPrecisionTap != null) _discardPrecisionTap();

    _downPos = e.localPosition;
    _lastSinglePos = e.localPosition;
    _lastSingleTime = e.timeStamp;
    _movedBeyondSlop = false;
    _armed = false;
    _dragging = false;
    _singleConsumed = false;
    _longPressTimer?.cancel();
    _longPressTimer = Timer(
      _holdDelay,
      _tapDragCandidate ? _startTapDrag : () => _arm(viewport),
    );
  }

  void _startTapDrag() {
    _longPressTimer?.cancel();
    _tapDragCandidate = false;
    _dragging = true;
    _sendPointer(_cursorNorm.value);
    _input.setMouseButton(_screenDragOwner, _leftButton);
    _setLoupe(true);
  }

  /// The hold registered: moving now drags, lifting right-clicks.
  void _arm(Size viewport) {
    if (!mounted ||
        _movedBeyondSlop ||
        _singleConsumed ||
        _activePointers.length != 1 ||
        _downPos == null) {
      return;
    }
    _armed = true;
    _hapticMedium();
    if (widget.controlMode == ControlMode.directTouch) {
      _pointAt(_downPos!, viewport);
    }
  }

  void _onPointerMove(PointerMoveEvent e, Size viewport) {
    if (!_acceptsPointerEvents) return;
    if (_isPhysicalMouse(e)) {
      if (widget.controller.pointerCaptureActive) return;
      _pointAt(e.localPosition, viewport);
      _syncPhysicalMouseButtons(e.buttons);
      return;
    }
    final remote = _remoteContacts[e.pointer];
    if (remote != null) {
      if (e.pointer == _soloPointer &&
          (e.localPosition - _soloDownAt).distance > _touchSlop) {
        _soloPointer = null;
        _forgetTap();
      }
      _setRemoteContact(
        e,
        viewport,
        remote.id,
        TouchPhase.move,
        norm: e.pointer == _soloPointer ? _soloNorm : null,
      );
      return;
    }
    if (e.pointer == _touchPointer) {
      _activePointers[e.pointer] = e.localPosition;
      _touchMove(e, viewport);
      return;
    }
    if (!_activePointers.containsKey(e.pointer)) return;
    _activePointers[e.pointer] = e.localPosition;

    if (_activePointers.length == 2) {
      _onTwoFingerMove(viewport);
      return;
    }

    if (_activePointers.length != 1 ||
        _singleConsumed ||
        _downPos == null ||
        _lastSinglePos == null) {
      return;
    }

    if (!_movedBeyondSlop) {
      final distance = (e.localPosition - _downPos!).distance;
      if (!_dragging && distance <= _touchSlop) return;
      if (_tapDragCandidate) _startTapDrag();
      _movedBeyondSlop = true;
      _longPressTimer?.cancel();
      _forgetTap();
      // The dock's drag toggle already holds the button down.
      if (_armed && !_precisionDragging) {
        _dragging = true;
        _input.setMouseButton(_screenDragOwner, _leftButton);
      }
    }

    // Measured from the last applied position, so the slop is not lost.
    final step = e.localPosition - _lastSinglePos!;
    final elapsed = e.timeStamp - _lastSingleTime;
    _lastSinglePos = e.localPosition;
    _lastSingleTime = e.timeStamp;

    if (widget.controlMode == ControlMode.precisionMouse) {
      if (step != Offset.zero) _moveCursorBy(step, viewport, elapsed);
    } else if (_dragging || !_zoomed) {
      _pointAt(e.localPosition, viewport);
    } else {
      setState(() => _pan = _clampPan(_pan + step, _zoom, viewport));
    }
  }

  void _onTwoFingerMove(Size viewport) {
    final pts = _activePointers.values.toList();
    final dist = (pts[0] - pts[1]).distance;
    final focal = (pts[0] + pts[1]) / 2;
    final prevFocal = _lastMultiFocal;
    _lastMultiFocal = focal;

    if (_twoMode == _TwoFingerMode.undecided) {
      final slid = (focal - _multiStartFocal).distance > _scrollSlop;
      if (widget.pinchZoomEnabled &&
          (dist - _initialPinchDist).abs() > _pinchSlop) {
        // Rebase so the zoom grows from here instead of jumping by the
        // threshold.
        _twoMode = _TwoFingerMode.pinch;
        _initialPinchDist = dist;
        _initialZoom = _zoom;
      } else if (slid) {
        _twoMode = _TwoFingerMode.scroll;
        if (widget.controlMode == ControlMode.directTouch) {
          // Windows scrolls whatever sits under the pointer.
          _pointAt(_multiStartFocal, viewport);
        }
      } else {
        return;
      }
      _multiTapEligible = false;
      return;
    }

    if (_twoMode == _TwoFingerMode.pinch) {
      final ratio = _initialPinchDist > 12 ? dist / _initialPinchDist : 1.0;
      // A little rubber-band below 1.0; the release springs it back.
      final nextZoom = (_initialZoom * ratio).clamp(0.88, 4.0);
      // Keep the content under the fingers anchored while it scales.
      final center = viewport.center(Offset(0, -_lift));
      final anchored =
          focal - center - (prevFocal - center - _pan) * (nextZoom / _zoom);
      setState(() {
        _pan = _clampPan(anchored, nextZoom, viewport);
        _zoom = nextZoom;
        _zoomBadgeTimer?.cancel();
        _zoomBadgeVisible = nextZoom > 1.05;
      });
      return;
    }

    final deltaFocal = focal - prevFocal;
    _scrollAccumY += deltaFocal.dy;
    _scrollAccumX += deltaFocal.dx;
    if (_scrollAccumY.abs() >= 14) {
      final steps = (_scrollAccumY / 14).truncate();
      _scrollAccumY -= steps * 14;
      widget.controller.sendMouseWheel(dy: steps * 120);
    }
    if (_scrollAccumX.abs() >= 18) {
      final steps = (_scrollAccumX / 18).truncate();
      _scrollAccumX -= steps * 18;
      widget.controller.sendMouseWheel(dx: steps * 120);
    }
  }

  void _onPointerUp(PointerUpEvent e, Size viewport) {
    if (!_acceptsPointerEvents) return;
    if (_isPhysicalMouse(e)) {
      if (widget.controller.pointerCaptureActive) return;
      _pointAt(e.localPosition, viewport);
      _syncPhysicalMouseButtons(e.buttons);
      return;
    }
    if (_remoteContacts.containsKey(e.pointer)) {
      final tap = e.pointer == _soloPointer &&
          (e.localPosition - _soloDownAt).distance <= _touchSlop;
      _finishRemoteContact(
        e,
        viewport,
        TouchPhase.up,
        norm: tap ? _soloNorm : null,
      );
      if (e.pointer == _soloPointer) {
        _soloPointer = null;
        if (tap) {
          _rememberTap(_soloTapPos, _soloNorm);
          _addRipple(_soloTapPos);
        } else {
          _forgetTap();
        }
      }
      return;
    }
    if (e.pointer == _touchPointer) {
      _activePointers.remove(e.pointer);
      _touchLift(TouchPhase.up, at: e.localPosition, viewport: viewport);
      return;
    }
    if (!_activePointers.containsKey(e.pointer)) return;
    final count = _activePointers.length;
    _activePointers.remove(e.pointer);

    if (count >= 2) {
      if (count == 2) _endTwoFinger(viewport);
      if (_activePointers.length == 2) _rebaseTwoFinger();
      return;
    }

    _longPressTimer?.cancel();
    if (!_singleConsumed) {
      if (_dragging) {
        _input.release(_screenDragOwner);
        if (widget.controlMode == ControlMode.precisionMouse) {
          _setLoupe(_precisionDragging || _isFineMoving);
        }
      } else if (!_movedBeyondSlop) {
        if (widget.controlMode == ControlMode.precisionMouse &&
            !_armed &&
            !_precisionDragging) {
          _finishPrecisionTap(viewport, e.timeStamp);
        } else {
          final secureDirectTouch =
              widget.controlMode == ControlMode.directTouch &&
              widget.controller.hostStatus.requiresSecureDesktopInput;
          _click(
            viewport,
            right: _armed && !secureDirectTouch,
            at: _downPos ?? e.localPosition,
          );
        }
      }
    }
    _resetSingle();
  }

  void _onPointerCancel(PointerCancelEvent e, Size viewport) {
    if (!_acceptsPointerEvents) return;
    if (_isPhysicalMouse(e)) {
      if (!widget.controller.pointerCaptureActive) _syncPhysicalMouseButtons(0);
      return;
    }
    if (_remoteContacts.containsKey(e.pointer)) {
      _finishRemoteContact(
        e,
        viewport,
        TouchPhase.cancel,
        norm: e.pointer == _soloPointer ? _soloNorm : null,
      );
      if (e.pointer == _soloPointer) {
        _soloPointer = null;
        _forgetTap();
      }
      return;
    }
    if (e.pointer == _touchPointer) {
      _activePointers.remove(e.pointer);
      _touchLift(TouchPhase.cancel);
      return;
    }
    if (_activePointers.remove(e.pointer) == null) return;
    _cancelSingleFingerPending();
    if (_activePointers.length < 2 && _twoMode == _TwoFingerMode.pinch) {
      _twoMode = _TwoFingerMode.undecided;
      _syncZoomBadge(autoHide: true);
    }
    if (_activePointers.isEmpty) _resetSingle();
  }

  void _setRemoteContact(
    PointerEvent event,
    Size viewport,
    int id,
    TouchPhase phase, {
    Offset? norm,
  }) {
    norm ??= _viewportToNorm(event.localPosition, _computeVideoRect(viewport));
    _remoteContacts[event.pointer] = TouchContact(
      id: id,
      phase: phase,
      x: norm.dx,
      y: norm.dy,
    );
    widget.controller.sendTouch(_remoteContacts.values.toList());
    if (phase == TouchPhase.down) {
      _remoteContacts[event.pointer] = TouchContact(
        id: id,
        phase: TouchPhase.move,
        x: norm.dx,
        y: norm.dy,
      );
    }
  }

  void _finishRemoteContact(
    PointerEvent event,
    Size viewport,
    TouchPhase phase, {
    Offset? norm,
  }) {
    _setRemoteContact(
      event,
      viewport,
      _remoteContacts[event.pointer]!.id,
      phase,
      norm: norm,
    );
    _remoteContacts.remove(event.pointer);
    if (_remoteContacts.isEmpty) {
      _touchHeartbeat?.cancel();
      _touchHeartbeat = null;
    }
  }

  void _handleHostDesktopChanged() {
    if (!widget.signals.hostStatus.value.requiresSecureDesktopInput) return;
    _cancelRemoteContacts();
    if (_touchPointer != null) {
      _activePointers.remove(_touchPointer);
      _touchLift(TouchPhase.cancel);
    }
  }

  void _cancelRemoteContacts([RemoteSessionController? controller]) {
    if (_remoteContacts.isEmpty) return;
    (controller ?? widget.controller).sendTouch([
      for (final contact in _remoteContacts.values)
        TouchContact(
          id: contact.id,
          phase: TouchPhase.cancel,
          x: contact.x,
          y: contact.y,
        ),
    ]);
    _remoteContacts.clear();
    _soloPointer = null;
    _touchHeartbeat?.cancel();
    _touchHeartbeat = null;
  }

  void _promoteSingleTouchToRemoteContacts() {
    final pointer = _touchPointer!;
    _sendTouchDown();
    _remoteContacts[pointer] = TouchContact(
      id: 0,
      phase: TouchPhase.move,
      x: _touchNorm.dx,
      y: _touchNorm.dy,
    );
    _activePointers.remove(pointer);
    _resetNativeTouch();
  }

  void _touchDown(PointerDownEvent e, Size viewport) {
    _touchPointer = e.pointer;
    _touchDownAt = e.localPosition;
    _touchLastPos = e.localPosition;
    _touchTapSupported = widget.controller.hostStatus.touchTap;
    final followUp = _touchTapSupported ? null : _followUpNorm(e.localPosition);
    _touchTapPos = followUp != null ? _lastTapPos! : e.localPosition;
    _touchNorm =
        followUp ??
        _viewportToNorm(e.localPosition, _computeVideoRect(viewport));
    _touchDownSent = false;
    _touchTravelled = false;
    _touchZoomed = widget.pinchZoomEnabled && _zoomed;
    _touchPanning = false;
    final downDelay = _touchZoomed || _touchTapSupported
        ? _holdDelay
        : _touchDownDelay;
    _touchDownTimer = Timer(downDelay, _onTouchHoldTimer);
  }

  void _onTouchHoldTimer() {
    if (!mounted || _touchPointer == null || _touchDownSent || _touchPanning) {
      return;
    }
    if (_touchZoomed) _hapticMedium();
    _sendTouchDown();
  }

  void _sendTouchDown() {
    _touchDownTimer?.cancel();
    _touchDownTimer = null;
    if (_touchPointer == null || _touchDownSent) return;
    _touchDownSent = true;
    _sendTouch(TouchPhase.down);
    _touchHeartbeat = Timer.periodic(
      _touchHeartbeatInterval,
      (_) => _sendTouch(TouchPhase.move),
    );
  }

  void _touchMove(PointerMoveEvent e, Size viewport) {
    if (_touchPanning) {
      final step = e.localPosition - _touchLastPos;
      _touchLastPos = e.localPosition;
      setState(() => _pan = _clampPan(_pan + step, _zoom, viewport));
      return;
    }
    if (!_touchTravelled) {
      // One phone pixel spans several host pixels; jitter would read as a
      // drag and break press-and-hold.
      if ((e.localPosition - _touchDownAt).distance <= _touchSlop) return;
      _touchTravelled = true;
      _forgetTap();
      if (_touchZoomed && !_touchDownSent) {
        // When zoomed in, a quick single-finger slide pans the local view
        // instead of dragging on the host.
        _touchDownTimer?.cancel();
        _touchDownTimer = null;
        _touchPanning = true;
        final step = e.localPosition - _touchLastPos;
        _touchLastPos = e.localPosition;
        setState(() => _pan = _clampPan(_pan + step, _zoom, viewport));
        return;
      }
      // A drag starts where the finger landed, not on a borrowed tap spot.
      if (!_touchDownSent) {
        _touchNorm = _viewportToNorm(_touchDownAt, _computeVideoRect(viewport));
      }
      _sendTouchDown();
    }
    _touchNorm = _viewportToNorm(e.localPosition, _computeVideoRect(viewport));
    // Moves delivered together go out as one frame.
    if (_touchMovePending) return;
    _touchMovePending = true;
    scheduleMicrotask(() {
      if (_touchMovePending && _touchPointer != null) {
        _sendTouch(TouchPhase.move);
      }
    });
  }

  void _touchLift(
    TouchPhase phase, {
    Offset? at,
    Size? viewport,
    RemoteSessionController? controller,
  }) {
    final tap =
        phase == TouchPhase.up &&
        !_touchPanning &&
        !_touchTravelled &&
        at != null &&
        (at - _touchDownAt).distance <= _touchSlop;
    var tapSent = false;
    if (tap && _touchTapSupported && !_touchDownSent) {
      final followUp = _followUpNorm(_touchDownAt);
      if (followUp != null) {
        _touchTapPos = _lastTapPos!;
        _touchNorm = followUp;
      }
      tapSent = widget.controller.sendTouchTap(_touchNorm.dx, _touchNorm.dy);
    } else {
      if (phase == TouchPhase.up &&
          !_touchPanning &&
          (!_touchTapSupported || _touchDownSent)) {
        _sendTouchDown();
        if (_touchTravelled && at != null && viewport != null) {
          _touchNorm = _viewportToNorm(at, _computeVideoRect(viewport));
        }
      }
      if (_touchDownSent) _sendTouch(phase, controller: controller);
    }
    if (tap && (!_touchTapSupported || tapSent)) {
      _rememberTap(_touchTapPos, _touchNorm);
      _addRipple(_touchTapPos);
    } else {
      _forgetTap();
    }
    _resetNativeTouch();
  }

  void _resetNativeTouch() {
    _touchDownTimer?.cancel();
    _touchDownTimer = null;
    _touchHeartbeat?.cancel();
    _touchHeartbeat = null;
    _touchPointer = null;
    _touchDownSent = false;
    _touchTapSupported = false;
    _touchMovePending = false;
    _touchZoomed = false;
    _touchPanning = false;
  }

  void _sendTouch(TouchPhase phase, {RemoteSessionController? controller}) {
    _touchMovePending = false;
    (controller ?? widget.controller).sendTouch([
      TouchContact(id: 0, phase: phase, x: _touchNorm.dx, y: _touchNorm.dy),
    ]);
  }

  /// Left or right click: at the finger in direct touch, at the cursor in
  /// precision mode. The ripple is the feedback; no vibration.
  void _click(Size viewport, {required bool right, required Offset at}) {
    final button = right ? _rightButton : _leftButton;
    if (_input.isMouseButtonHeld(button)) return;

    final Offset position;
    final Offset ripplePos;
    if (widget.controlMode == ControlMode.precisionMouse) {
      _discardPrecisionTap();
      position = _cursorNorm.value;
      ripplePos = _cursorPosition(viewport);
    } else {
      final followUp = right ? null : _followUpNorm(at);
      position = followUp ?? _viewportToNorm(at, _computeVideoRect(viewport));
      ripplePos = followUp != null ? _lastTapPos! : at;
      _cursorNorm.value = position;
      if (right) {
        _forgetTap();
      } else {
        _rememberTap(ripplePos, position);
      }
    }
    widget.controller.sendMouseClick(button, x: position.dx, y: position.dy);
    _addRipple(ripplePos, rightClick: right);
  }

  /// The last tap's host spot when a tap at [pos] can pair with it.
  Offset? _followUpNorm(Offset pos) =>
      _lastTapPos != null && (pos - _lastTapPos!).distance <= _doubleTapSlop
      ? _lastTapNorm
      : null;

  void _rememberTap(Offset pos, Offset norm) {
    _lastTapPos = pos;
    _lastTapNorm = norm;
    _doubleTapTimer?.cancel();
    _doubleTapTimer = Timer(_doubleTapWindow, _forgetTap);
  }

  void _forgetTap() {
    _doubleTapTimer?.cancel();
    _lastTapPos = null;
    _lastTapNorm = null;
    _sentPrecisionTap = null;
  }

  void _endTwoFinger(Size viewport) {
    _multiTapTimer?.cancel();
    if (_multiTapEligible) _click(viewport, right: true, at: _multiTapPos);
    _multiTapEligible = false;
    if (_twoMode == _TwoFingerMode.pinch) _settleZoom(viewport);
    _twoMode = _TwoFingerMode.undecided;
  }

  /// A third finger lifted: continue with the remaining two from where they
  /// are, without a jump.
  void _rebaseTwoFinger() {
    final pts = _activePointers.values.toList();
    _initialPinchDist = (pts[0] - pts[1]).distance;
    _initialZoom = _zoom;
    _lastMultiFocal = (pts[0] + pts[1]) / 2;
    _multiStartFocal = _lastMultiFocal;
  }

  void _finishPrecisionTap(Size viewport, Duration time) {
    final previous = _sentPrecisionTap;
    _sentPrecisionTap = null;
    if (_input.isMouseButtonHeld(_leftButton)) return;
    final position = _cursorNorm.value;
    _addRipple(_cursorPosition(viewport));
    void click() => widget.controller.sendMouseClick(
      _leftButton,
      x: position.dx,
      y: position.dy,
    );
    final followsSentTap =
        previous != null &&
        previous.position == position &&
        time >= previous.time &&
        time - previous.time <= _doubleTapWindow;
    if (_tapDragCandidate || followsSentTap) {
      if (_tapDragCandidate) click();
      click();
      return;
    }
    _pendingPrecisionTap = Timer(kDoubleTapTimeout, () {
      _pendingPrecisionTap = null;
      if (!_input.isMouseButtonHeld(_leftButton)) {
        click();
        _sentPrecisionTap = (time: time, position: position);
      }
    });
  }

  void _discardPrecisionTap() {
    _pendingPrecisionTap?.cancel();
    _pendingPrecisionTap = null;
    _sentPrecisionTap = null;
  }

  void _cancelSingleFingerPending() {
    _discardPrecisionTap();
    _longPressTimer?.cancel();
    if (_dragging) {
      _dragging = false;
      _input.release(_screenDragOwner);
    }
    _singleConsumed = true;
  }

  void _resetSingle() {
    _downPos = null;
    _lastSinglePos = null;
    _movedBeyondSlop = false;
    _armed = false;
    _dragging = false;
    _tapDragCandidate = false;
    _singleConsumed = false;
  }

  void _resetZoom() {
    setState(_clearZoom);
  }

  void _clearZoom() {
    _forgetTap();
    _zoomSpring.stop();
    _zoomBadgeTimer?.cancel();
    _zoom = 1.0;
    _pan = Offset.zero;
    _zoomBadgeVisible = false;
  }

  void _togglePrecisionDrag() {
    if (!_showDock) return;
    _discardPrecisionTap();
    setState(() {
      _precisionDragging = !_precisionDragging;
      if (_precisionDragging) {
        _hapticHeavy();
        if (!_input.isMouseButtonHeld(_leftButton)) {
          _sendPointer(_cursorNorm.value);
        }
        _input.setMouseButton(_lockedDragOwner, _leftButton);
      } else {
        _input.release(_lockedDragOwner);
      }
    });
    _setLoupe(_precisionDragging || _isFineMoving);
  }

  void _startDockPress(PointerDownEvent event, int? button, Size viewport) {
    if (!_showDock ||
        _dockPresses.values.any((press) => press.button == button)) {
      return;
    }
    widget.onUserInteraction();
    setState(() {
      _dockPresses[event.pointer] = _DockPress(event, button);
      if (button != null) {
        _discardPrecisionTap();
        if (!_input.isMouseButtonHeld(button)) {
          _sendPointer(_cursorNorm.value);
          _addRipple(
            _cursorPosition(viewport),
            rightClick: button == _rightButton,
          );
        }
        _input.setMouseButton(event.pointer, button);
      }
    });
  }

  void _moveDock(PointerMoveEvent event, Size viewport, Size travel) {
    final press = _dockPresses[event.pointer];
    if (press == null) return;
    final delta = event.position - press.position;
    final movingPointer = _dockMovePointer;
    if (movingPointer == null && delta.distance < _dockMoveSlop) return;
    final elapsed = event.timeStamp - press.time;
    press.position = event.position;
    press.time = event.timeStamp;
    if (movingPointer != null && movingPointer != event.pointer) return;
    if (delta == Offset.zero) return;

    _dockMovePointer = event.pointer;
    _moveCursorBy(delta, viewport, elapsed);
    final alignment = _dockAlignment.value;
    final next = Alignment(
      travel.width > 0
          ? (alignment.x + 2 * delta.dx / travel.width).clamp(-1.0, 1.0)
          : alignment.x,
      travel.height > 0
          ? (alignment.y + 2 * delta.dy / travel.height).clamp(-1.0, 1.0)
          : alignment.y,
    );
    _savedDockAlignment = next;
    _dockAlignment.value = next;
  }

  void _endDockPress(int pointer) {
    if (!_dockPresses.containsKey(pointer)) return;
    setState(() {
      _dockPresses.remove(pointer);
      _input.release(pointer);
      if (_dockMovePointer == pointer) _dockMovePointer = null;
    });
  }

  void _cancelDockPresses() {
    for (final pointer in _dockPresses.keys) {
      _input.release(pointer);
    }
    _dockPresses.clear();
    _dockMovePointer = null;
    _input.release(_lockedDragOwner);
    _precisionDragging = false;
  }

  @override
  Widget build(BuildContext context) {
    _buildCount++;
    final precisionMouse = widget.controlMode == ControlMode.precisionMouse;

    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = Size(constraints.maxWidth, constraints.maxHeight);
        final viewportChanged = viewport != _lastViewport;
        if (viewportChanged) {
          _forgetTap();
          _pan = _clampPan(_pan, _zoom, viewport);
          _lastViewport = viewport;
        }
        final cover = widget.keyboardCover?.value;
        if (cover != null && (cover.height > 0 || cover.floating != null)) {
          final resting = _restingRect(viewport, _videoPixels());
          if (viewportChanged || _restingVideo != resting) {
            _restingVideo = resting;
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => _followKeyboard(),
            );
          }
        } else {
          _restingVideo = null;
        }
        final zoomVisible = _zoom > 1.05 && _zoomBadgeVisible;

        return SessionDisplaySlide(
          controller: widget.controller,
          viewport: viewport,
          onPrepare: () {
            _cancelGestures(widget.controller);
            _setLoupe(false);
          },
          video: ValueListenableBuilder<SessionVideoInfo>(
            valueListenable: widget.signals.video,
            builder: (context, info, _) {
              final id = info.textureId;
              if (id == null || id < 0) return const SizedBox.shrink();
              final rect = _rectForPixels(viewport, info.size);
              return Positioned.fromRect(
                rect: rect,
                child: RepaintBoundary(
                  child: FadeTransition(
                    opacity: widget.videoReveal,
                    child: ScaleTransition(
                      scale: Tween<double>(begin: 1.03, end: 1).animate(
                        CurvedAnimation(
                          parent: widget.videoReveal,
                          curve: MiuixMotion.standardDecelerate,
                        ),
                      ),
                      child: Texture(
                        textureId: id,
                        filterQuality: FilterQuality.medium,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          overlays: [
            // Gesture surface
            if (widget.gesturesEnabled)
              ValueListenableBuilder<int>(
                valueListenable: widget.signals.cursorShape,
                builder: (_, shape, child) => MouseRegion(
                  cursor: precisionMouse
                      ? SystemMouseCursors.none
                      : switch (shape) {
                          0 => SystemMouseCursors.none,
                          32513 => SystemMouseCursors.text,
                          32514 => SystemMouseCursors.wait,
                          32515 => SystemMouseCursors.precise,
                          32642 => SystemMouseCursors.resizeUpLeftDownRight,
                          32643 => SystemMouseCursors.resizeUpRightDownLeft,
                          32644 => SystemMouseCursors.resizeLeftRight,
                          32645 => SystemMouseCursors.resizeUpDown,
                          32646 => SystemMouseCursors.move,
                          32648 => SystemMouseCursors.forbidden,
                          32649 => SystemMouseCursors.click,
                          32650 => SystemMouseCursors.progress,
                          32651 => SystemMouseCursors.help,
                          _ => SystemMouseCursors.basic,
                        },
                  child: child!,
                ),
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (e) => _onPointerDown(e, viewport),
                  onPointerMove: (e) => _onPointerMove(e, viewport),
                  onPointerUp: (e) => _onPointerUp(e, viewport),
                  onPointerCancel: (e) => _onPointerCancel(e, viewport),
                  onPointerHover: (e) => _onPointerHover(e, viewport),
                  onPointerSignal: _onPointerSignal,
                  child: const SizedBox.expand(),
                ),
              ),

            // Precision virtual cursor & optional fine-control crosshair loupe
            ValueListenableBuilder<SessionVideoInfo>(
              valueListenable: widget.signals.video,
              builder: (context, info, child) => Positioned.fromRect(
                rect: _rectForPixels(viewport, info.size),
                child: child!,
              ),
              child: RemoteInkPad(board: widget.controller.inkBoard),
            ),
            if (widget.controlMode == ControlMode.precisionMouse)
              IgnorePointer(
                child: RepaintBoundary(
                  child: ValueListenableBuilder<bool>(
                    valueListenable: widget.signals.showsControllerCursor,
                    builder: (_, drawArrow, _) => CustomPaint(
                      size: viewport,
                      painter: _PrecisionCursorPainter(
                        norm: _cursorNorm,
                        rectOf: () => _computeVideoRect(viewport),
                        scale: widget.cursorScale,
                        drawArrow: drawArrow,
                        dragging: _precisionDragging,
                        loupe: _loupe,
                        repaint: _cursorRepaint,
                      ),
                    ),
                  ),
                ),
              ),

            // Tap visual ripples: driven by a ticker + repaint notifier
            IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  size: viewport,
                  painter: _TapRipplePainter(
                    ripples: _ripples,
                    nowUs: () => _rippleClockUs,
                    repaint: _rippleRepaint,
                  ),
                ),
              ),
            ),

            // Zoom reset badge; fades in during zoom and hides 3s after
            Positioned(
              key: TouchControlLayer.zoomBadgeKey,
              top: MediaQuery.paddingOf(context).top + 12,
              right: MediaQuery.paddingOf(context).right + 16,
              child: IgnorePointer(
                ignoring: !zoomVisible,
                child: AnimatedOpacity(
                  opacity: zoomVisible ? 1 : 0,
                  duration: OsmiumMotion.durationOr(
                    context,
                    OsmiumMotion.quick,
                  ),
                  curve: MiuixMotion.standardDecelerate,
                  child: AnimatedScale(
                    scale: zoomVisible ? 1 : 0.9,
                    duration: OsmiumMotion.durationOr(
                      context,
                      OsmiumMotion.quick,
                    ),
                    curve: MiuixMotion.standardDecelerate,
                    child: GestureDetector(
                      onTap: _resetZoom,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(7),
                        child: BackdropFilter(
                          filter: OsmiumGlass.filter(14),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: OsmiumColors.sessionGlassFill,
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(
                                color: OsmiumColors.sessionGlassBorder,
                                width: 0.75,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.zoom_out_map_rounded,
                                  size: 13.5,
                                  color: Colors.white,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  '${_zoom.toStringAsFixed(1)}x',
                                  style: OsmiumTheme.monoStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),

            ?widget.inputOverlayBuilder?.call(
              _input,
              (position) => _placeCursor(position, viewport),
              (delta) => _moveMappedCursor(delta, viewport),
            ),
            if (_showDock) _buildFloatingVirtualMouse(context, viewport),
          ],
        );
      },
    );
  }

  Widget _buildFloatingVirtualMouse(BuildContext context, Size viewport) {
    final pad = MediaQuery.paddingOf(context);
    const margin = 12.0;
    final minLeft = pad.left + margin;
    final minTop = pad.top + margin;
    final freeW = math.max(
      0.0,
      viewport.width -
          pad.left -
          pad.right -
          margin * 2 -
          _FloatingVirtualMouse.totalWidth,
    );
    final freeH = math.max(
      0.0,
      viewport.height -
          pad.top -
          pad.bottom -
          margin * 2 -
          _FloatingVirtualMouse.totalHeight,
    );
    return ValueListenableBuilder<Alignment>(
      key: TouchControlLayer.precisionDockKey,
      valueListenable: _dockAlignment,
      builder: (_, alignment, child) {
        return Positioned(
          left: minLeft + (alignment.x + 1) / 2 * freeW,
          top: minTop + (alignment.y + 1) / 2 * freeH,
          child: child!,
        );
      },
      child: Listener(
        onPointerMove: (event) {
          _moveDock(event, viewport, Size(freeW, freeH));
        },
        onPointerUp: (event) => _endDockPress(event.pointer),
        onPointerCancel: (event) => _endDockPress(event.pointer),
        child: _FloatingVirtualMouse(
          key: widget.precisionDockBoundsKey,
          dragging: _precisionDragging,
          leftPressed: _dockPresses.values.any(
            (press) => press.button == _leftButton,
          ),
          rightPressed: _dockPresses.values.any(
            (press) => press.button == _rightButton,
          ),
          onLeftDown: (event) => _startDockPress(event, _leftButton, viewport),
          onRightDown: (event) =>
              _startDockPress(event, _rightButton, viewport),
          onGripDown: (event) => _startDockPress(event, null, viewport),
          onLeftClick: () => _click(viewport, right: false, at: Offset.zero),
          onToggleDrag: _togglePrecisionDrag,
          onRightClick: () => _click(viewport, right: true, at: Offset.zero),
          onWheelUp: () => widget.controller.sendMouseWheel(dy: 120),
          onWheelDown: () => widget.controller.sendMouseWheel(dy: -120),
          onClose: widget.onClosePrecisionDock,
        ),
      ),
    );
  }

  Offset _cursorPosition(Size viewport) =>
      _normToViewport(_cursorNorm.value, _computeVideoRect(viewport));
}

class _FloatingVirtualMouse extends StatefulWidget {
  const _FloatingVirtualMouse({
    super.key,
    required this.dragging,
    required this.leftPressed,
    required this.rightPressed,
    required this.onLeftDown,
    required this.onRightDown,
    required this.onGripDown,
    required this.onLeftClick,
    required this.onToggleDrag,
    required this.onRightClick,
    required this.onWheelUp,
    required this.onWheelDown,
    this.onClose,
  });

  static const double bodyWidth = 104;
  static const double bodyHeight = 140;
  static const double closeSize = 26;
  static const double closeGap = 8;
  static const double totalWidth = bodyWidth + closeGap + closeSize;
  static const double totalHeight = bodyHeight;

  final bool dragging;
  final bool leftPressed;
  final bool rightPressed;
  final PointerDownEventListener onLeftDown;
  final PointerDownEventListener onRightDown;
  final PointerDownEventListener onGripDown;
  final VoidCallback onLeftClick;
  final VoidCallback onToggleDrag;
  final VoidCallback onRightClick;
  final VoidCallback onWheelUp;
  final VoidCallback onWheelDown;
  final VoidCallback? onClose;

  @override
  State<_FloatingVirtualMouse> createState() => _FloatingVirtualMouseState();
}

class _FloatingVirtualMouseState extends State<_FloatingVirtualMouse> {
  double _wheelAccum = 0;

  @override
  Widget build(BuildContext context) {
    const stroke = OsmiumColors.virtualMouseStroke;
    const fill = OsmiumColors.virtualMouseFill;
    const innerFill = Color(0xFFF6F9FE);
    const radius = BorderRadius.vertical(
      top: Radius.circular(36),
      bottom: Radius.circular(30),
    );

    return SizedBox(
      width: _FloatingVirtualMouse.totalWidth,
      height: _FloatingVirtualMouse.totalHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Mouse silhouette body
          Positioned(
            left: 0,
            top: 0,
            width: _FloatingVirtualMouse.bodyWidth,
            height: _FloatingVirtualMouse.bodyHeight,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: fill,
                borderRadius: radius,
                border: Border.all(color: stroke, width: 1.6),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x38000000),
                    blurRadius: 14,
                    offset: Offset(0, 4),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: radius,
                child: Stack(
                  children: [
                    // Upper left & right mouse buttons + center vertical hairline
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      height: 76,
                      child: Row(
                        children: [
                          Expanded(
                            child: _MouseHalfButton(
                              label: context.l10n.shortMouseLeft,
                              pressed: widget.leftPressed,
                              onDown: widget.onLeftDown,
                              onTap: widget.onLeftClick,
                            ),
                          ),
                          Container(width: 1.4, color: stroke),
                          Expanded(
                            child: _MouseHalfButton(
                              label: context.l10n.shortMouseRight,
                              pressed: widget.rightPressed,
                              onDown: widget.onRightDown,
                              onTap: widget.onRightClick,
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Midline horizontal divider
                    Positioned(
                      top: 76,
                      left: 0,
                      right: 0,
                      child: Container(height: 1.4, color: stroke),
                    ),

                    Positioned(
                      top: 77.4,
                      bottom: 0,
                      left: 0,
                      right: 0,
                      child: Semantics(
                        label: context.l10n.drag,
                        child: Listener(
                          behavior: HitTestBehavior.opaque,
                          onPointerDown: widget.onGripDown,
                          child: const Center(
                            child: Icon(
                              Icons.drag_handle_rounded,
                              color: stroke,
                              size: 22,
                            ),
                          ),
                        ),
                      ),
                    ),

                    // Center upper vertical scroll wheel capsule (▲ / ▼)
                    Positioned(
                      top: 12,
                      left: (_FloatingVirtualMouse.bodyWidth - 26) / 2,
                      width: 26,
                      height: 46,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onVerticalDragStart: (_) => _wheelAccum = 0,
                        onVerticalDragUpdate: (d) {
                          _wheelAccum += d.delta.dy;
                          const step = 16.0;
                          while (_wheelAccum <= -step) {
                            _wheelAccum += step;
                            widget.onWheelUp();
                          }
                          while (_wheelAccum >= step) {
                            _wheelAccum -= step;
                            widget.onWheelDown();
                          }
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            color: innerFill,
                            borderRadius: BorderRadius.circular(13),
                            border: Border.all(color: stroke, width: 1.5),
                          ),
                          child: Column(
                            children: [
                              Expanded(
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: widget.onWheelUp,
                                  child: const Center(
                                    child: CustomPaint(
                                      size: Size(9, 6),
                                      painter: _ScrollTrianglePainter(
                                        up: true,
                                        color: stroke,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: widget.onWheelDown,
                                  child: const Center(
                                    child: CustomPaint(
                                      size: Size(9, 6),
                                      painter: _ScrollTrianglePainter(
                                        up: false,
                                        color: stroke,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                    // Center midline `=` drag-lock toggle square
                    Positioned(
                      top: 76 - 14,
                      left: (_FloatingVirtualMouse.bodyWidth - 28) / 2,
                      width: 28,
                      height: 28,
                      child: Semantics(
                        button: true,
                        label: widget.dragging
                            ? context.l10n.dragging
                            : context.l10n.drag,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: widget.onToggleDrag,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 120),
                            decoration: BoxDecoration(
                              color: widget.dragging
                                  ? OsmiumColors.brandLight
                                  : innerFill,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: widget.dragging
                                    ? OsmiumColors.brandLight
                                    : stroke,
                                width: 1.5,
                              ),
                            ),
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 10,
                                    height: 2,
                                    decoration: BoxDecoration(
                                      color: widget.dragging
                                          ? OsmiumColors.onBrand
                                          : stroke,
                                      borderRadius: BorderRadius.circular(1),
                                    ),
                                  ),
                                  const SizedBox(height: 3.5),
                                  Container(
                                    width: 10,
                                    height: 2,
                                    decoration: BoxDecoration(
                                      color: widget.dragging
                                          ? OsmiumColors.onBrand
                                          : stroke,
                                      borderRadius: BorderRadius.circular(1),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Floating circular dark translucent close `×` button beside top-right
          if (widget.onClose != null)
            Positioned(
              right: 0,
              top: 16,
              width: _FloatingVirtualMouse.closeSize,
              height: _FloatingVirtualMouse.closeSize,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onClose,
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0x6E000000),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.25),
                      width: 0.8,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: const Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _MouseHalfButton extends StatelessWidget {
  const _MouseHalfButton({
    required this.label,
    required this.pressed,
    required this.onDown,
    required this.onTap,
  });

  final String label;
  final bool pressed;
  final PointerDownEventListener onDown;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      onTap: onTap,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: onDown,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 90),
          color: pressed
              ? OsmiumColors.brandLight.withValues(alpha: 0.22)
              : Colors.transparent,
        ),
      ),
    );
  }
}

class _ScrollTrianglePainter extends CustomPainter {
  const _ScrollTrianglePainter({required this.up, required this.color});

  final bool up;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    if (up) {
      path
        ..moveTo(size.width / 2, 0)
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close();
    } else {
      path
        ..moveTo(0, 0)
        ..lineTo(size.width, 0)
        ..lineTo(size.width / 2, size.height)
        ..close();
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.fill,
    );
  }

  @override
  bool shouldRepaint(_ScrollTrianglePainter old) =>
      old.up != up || old.color != color;
}

class _PrecisionCursorPainter extends CustomPainter {
  _PrecisionCursorPainter({
    required this.norm,
    required this.rectOf,
    required this.scale,
    required this.drawArrow,
    required this.dragging,
    required this.loupe,
    super.repaint,
  });

  final ValueListenable<Offset> norm;
  final Rect Function() rectOf;
  final double scale;
  final bool drawArrow;
  final bool dragging;
  final Animation<double> loupe;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = rectOf();
    final position = Offset(
      rect.left + norm.value.dx * rect.width,
      rect.top + norm.value.dy * rect.height,
    );
    final draggingNow = dragging;

    // Precision crosshair loupe: fades and scales in with the controller.
    final loupeT = loupe.value;
    if (loupeT > 0.001) {
      final scale = 0.86 + 0.14 * loupeT;
      final alpha = loupeT;
      final ringPaint = Paint()
        ..color = (draggingNow ? OsmiumColors.accentOnGlass : Colors.white)
            .withValues(alpha: 0.55 * alpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4;
      canvas.drawCircle(position, 22 * scale, ringPaint);

      final hairPaint = Paint()
        ..color = OsmiumColors.accentOnGlass.withValues(alpha: 0.72 * alpha)
        ..strokeWidth = 1.0;
      final inner = 4 * scale;
      final outer = 11 * scale;
      canvas.drawLine(
        Offset(position.dx - outer, position.dy),
        Offset(position.dx - inner, position.dy),
        hairPaint,
      );
      canvas.drawLine(
        Offset(position.dx + inner, position.dy),
        Offset(position.dx + outer, position.dy),
        hairPaint,
      );
      canvas.drawLine(
        Offset(position.dx, position.dy - outer),
        Offset(position.dx, position.dy - inner),
        hairPaint,
      );
      canvas.drawLine(
        Offset(position.dx, position.dy + inner),
        Offset(position.dx, position.dy + outer),
        hairPaint,
      );
    }

    if (!drawArrow) return;

    // Crisp classic Windows-style high-contrast cursor arrow
    canvas.save();
    canvas.translate(position.dx, position.dy);
    canvas.scale(scale);
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(0, 19)
      ..lineTo(4.8, 14.5)
      ..lineTo(8.6, 22)
      ..lineTo(11.4, 20.6)
      ..lineTo(7.6, 13.2)
      ..lineTo(13.8, 13.2)
      ..close();

    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = draggingNow ? OsmiumColors.accentOnGlass : Colors.white
        ..style = PaintingStyle.fill,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _PrecisionCursorPainter oldDelegate) =>
      oldDelegate.norm != norm ||
      oldDelegate.rectOf != rectOf ||
      oldDelegate.scale != scale ||
      oldDelegate.drawArrow != drawArrow ||
      oldDelegate.dragging != dragging ||
      oldDelegate.loupe != loupe;
}

class _TapRipplePainter extends CustomPainter {
  _TapRipplePainter({
    required this.ripples,
    required this.nowUs,
    super.repaint,
  });

  /// Repaints are driven by the ticker's [CustomPaint.repaint] listenable; the
  /// painter only samples the clock when it is asked to paint.
  final List<_TapRipple> ripples;

  /// Microseconds since the ripple ticker started.
  final int Function() nowUs;

  @override
  void paint(Canvas canvas, Size size) {
    final now = nowUs();
    for (final r in ripples) {
      final elapsedUs = (now - r.startUs).clamp(0, 340000);
      final t = elapsedUs / 340000.0;
      // Ease-out expansion, ease-in-out fade: grows fast, dissolves gently.
      final grow = 1 - math.pow(1 - t, 3.0).toDouble();
      final radius = 8.0 + grow * 26.0;
      final alpha = (1.0 - t) * (1.0 - t) * 0.7;
      final color = r.isRightClick
          ? const Color(0xFFFBBF24)
          : OsmiumColors.accentOnGlass;
      canvas.drawCircle(
        r.position,
        radius,
        Paint()
          ..color = color.withValues(alpha: alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TapRipplePainter oldDelegate) =>
      oldDelegate.ripples != ripples || oldDelegate.nowUs != nowUs;
}
