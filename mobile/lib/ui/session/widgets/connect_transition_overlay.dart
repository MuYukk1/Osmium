import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/services/session/remote_session_controller.dart';
import 'package:osmium_mobile/ui/session/widgets/session_signals.dart';

/// Staged connection transition & error recovery overlay.
///
/// Renders a minimalist OLED-black canvas with a centered dual-arc rotating
/// halo around the Osmium emblem, the target host title, and live connection
/// stage text. Fades away as the first video frame arrives.
class ConnectTransitionOverlay extends StatefulWidget {
  const ConnectTransitionOverlay({
    super.key,
    required this.signals,
    required this.onCancel,
    required this.onRetry,
  });

  final SessionSignals signals;
  final VoidCallback onCancel;
  final VoidCallback onRetry;

  @override
  State<ConnectTransitionOverlay> createState() =>
      _ConnectTransitionOverlayState();
}

class _ConnectTransitionOverlayState extends State<ConnectTransitionOverlay>
    with TickerProviderStateMixin {
  late final AnimationController _fade;
  late final AnimationController _spin;
  late final AnimationController _breathe;
  late final Listenable _orbitRepaint;
  late Listenable _visibility;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _fade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 80),
      value: _videoReady ? 0 : 1,
    );
    _spin = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
    _breathe = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    );
    _orbitRepaint = Listenable.merge([_spin, _breathe]);
    _visibility = _createVisibilityListenable(widget.signals)
      ..addListener(_syncVisibility);
  }

  Listenable _createVisibilityListenable(SessionSignals signals) =>
      Listenable.merge([signals.phase, signals.firstFrame]);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ready = true;
    _syncVisibility();
  }

  @override
  void didUpdateWidget(covariant ConnectTransitionOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.signals != widget.signals) {
      _visibility.removeListener(_syncVisibility);
      _visibility = _createVisibilityListenable(widget.signals)
        ..addListener(_syncVisibility);
      _syncVisibility();
    }
  }

  @override
  void dispose() {
    _visibility.removeListener(_syncVisibility);
    _fade.dispose();
    _spin.dispose();
    _breathe.dispose();
    super.dispose();
  }

  bool get _videoReady =>
      widget.signals.phase.value == SessionPhase.streaming &&
      widget.signals.firstFrame.value;

  bool _isErrorPhase(SessionPhase phase) =>
      phase == SessionPhase.failed || phase == SessionPhase.ended;

  void _syncVisibility() {
    if (!mounted || !_ready) return;
    final reduced = OsmiumMotion.reduced(context);

    if (_videoReady) {
      _spin.stop();
      _breathe.stop();
      if (reduced) {
        _fade.value = 0;
      } else if (!_fade.isDismissed && !_fade.isAnimating) {
        _fade.reverse();
      }
      return;
    }

    // Immediately cover the previous texture on disconnect or retry.
    _fade.value = 1;
    if (reduced || _isErrorPhase(widget.signals.phase.value)) {
      _spin.stop();
      _breathe.stop();
    } else {
      if (!_spin.isAnimating) _spin.repeat();
      if (!_breathe.isAnimating) _breathe.repeat(reverse: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _fade,
      builder: (context, child) {
        final v = _fade.value;
        if (v == 0) return const SizedBox.shrink();
        return IgnorePointer(
          ignoring: v < 0.05,
          child: Opacity(opacity: v, child: child),
        );
      },
      child: AnimatedBuilder(
        animation: Listenable.merge([
          widget.signals.phase,
          widget.signals.statusText,
          widget.signals.errorMessage,
          widget.signals.hostName,
        ]),
        builder: (context, _) => _buildContent(context),
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    final phase = widget.signals.phase.value;
    final isError = _isErrorPhase(phase);
    final rawStatus = phase == SessionPhase.streaming
        ? context.l10n.waitingForTheFirstFrame
        : widget.signals.statusText.value;
    final status = rawStatus.isNotEmpty
        ? rawStatus
        : context.l10n.contactingTheHost;
    final rawName = widget.signals.hostName.value.trim();
    final title = rawName.isNotEmpty ? rawName : 'Osmium';
    final reduced = OsmiumMotion.reduced(context);
    final targetAccent = isError
        ? OsmiumColors.dangerFgDark
        : OsmiumColors.accentOnGlass;

    return ColoredBox(
      color: Colors.black,
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxHeight < 480;
            final badgeSize = compact ? 104.0 : 120.0;
            final footerHeight = compact ? 52.0 : 68.0;

            return SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: 32,
                    vertical: compact ? 12 : 20,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // Mirrors the footer slot so the emblem + title + status
                      // remain optically centered on screen.
                      SizedBox(height: footerHeight),
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TweenAnimationBuilder<Color?>(
                            tween: ColorTween(
                              begin: targetAccent,
                              end: targetAccent,
                            ),
                            duration: OsmiumMotion.durationOr(
                              context,
                              OsmiumMotion.small,
                            ),
                            curve: MiuixMotion.standardDecelerate,
                            builder: (context, color, _) => _ConnectOrbitBadge(
                              size: badgeSize,
                              accentColor: color ?? targetAccent,
                              repaint: _orbitRepaint,
                              spin: _spin,
                              breathe: _breathe,
                              isError: isError,
                              reducedMotion: reduced,
                            ),
                          ),
                          SizedBox(height: compact ? 18 : 24),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 320),
                            child: Text(
                              title,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: OsmiumTheme.fontFamily,
                                fontSize: compact ? 21 : 24,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.2,
                                height: 1.25,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          SizedBox(height: compact ? 8 : 12),
                          AnimatedSize(
                            duration: OsmiumMotion.durationOr(
                              context,
                              OsmiumMotion.small,
                            ),
                            curve: MiuixMotion.standardDecelerate,
                            alignment: Alignment.topCenter,
                            child: AnimatedSwitcher(
                              duration: OsmiumMotion.durationOr(
                                context,
                                OsmiumMotion.small,
                              ),
                              switchInCurve: MiuixMotion.standardDecelerate,
                              switchOutCurve: MiuixMotion.standardAccelerate,
                              transitionBuilder: (child, animation) =>
                                  FadeTransition(
                                    opacity: animation,
                                    child: ScaleTransition(
                                      scale: Tween<double>(
                                        begin: 0.97,
                                        end: 1.0,
                                      ).animate(animation),
                                      child: child,
                                    ),
                                  ),
                              child: isError
                                  ? _ErrorBody(
                                      key: const ValueKey('error'),
                                      message:
                                          widget.signals.errorMessage.value ??
                                          context.l10n.connectionLost,
                                      onCancel: widget.onCancel,
                                      onRetry: widget.onRetry,
                                    )
                                  : _ProgressStatus(
                                      key: const ValueKey('progress'),
                                      status: status,
                                      compact: compact,
                                    ),
                            ),
                          ),
                        ],
                      ),
                      SizedBox(
                        height: footerHeight,
                        child: Center(
                          child: AnimatedSwitcher(
                            duration: OsmiumMotion.durationOr(
                              context,
                              OsmiumMotion.quick,
                            ),
                            switchInCurve: MiuixMotion.standardDecelerate,
                            switchOutCurve: MiuixMotion.standardAccelerate,
                            child: isError
                                ? const SizedBox.shrink(
                                    key: ValueKey('footer-empty'),
                                  )
                                : MiuixButton(
                                    key: const ValueKey('footer-cancel'),
                                    onPressed: widget.onCancel,
                                    minHeight: 40,
                                    cornerRadius: 20,
                                    insideMargin: const EdgeInsets.symmetric(
                                      horizontal: 26,
                                      vertical: 8,
                                    ),
                                    colors: MiuixButtonColors(
                                      color: Colors.white.withValues(
                                        alpha: 0.10,
                                      ),
                                      disabledColor: Colors.white10,
                                      contentColor: Colors.white.withValues(
                                        alpha: 0.78,
                                      ),
                                      disabledContentColor: Colors.white38,
                                    ),
                                    child: Text(
                                      context.l10n.actionCancel,
                                      style: const TextStyle(
                                        fontFamily: OsmiumTheme.fontFamily,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w500,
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
            );
          },
        ),
      ),
    );
  }
}

/// Circular centerpiece featuring a rotating dual-arc outer ring, a dark
/// accent-tinted inner disc, and the centered Osmium emblem.
class _ConnectOrbitBadge extends StatelessWidget {
  const _ConnectOrbitBadge({
    required this.size,
    required this.accentColor,
    required this.repaint,
    required this.spin,
    required this.breathe,
    required this.isError,
    required this.reducedMotion,
  });

  final double size;
  final Color accentColor;
  final Listenable repaint;
  final Animation<double> spin;
  final Animation<double> breathe;
  final bool isError;
  final bool reducedMotion;

  @override
  Widget build(BuildContext context) {
    final logoSize = size * 0.39;
    final logo = AnimatedOpacity(
      opacity: isError ? 0.82 : 1.0,
      duration: OsmiumMotion.durationOr(context, OsmiumMotion.small),
      child: Image.asset(
        'assets/images/osmium_logo.png',
        width: logoSize,
        height: logoSize,
        fit: BoxFit.contain,
        excludeFromSemantics: true,
      ),
    );

    return SizedBox.square(
      dimension: size,
      child: RepaintBoundary(
        child: CustomPaint(
          willChange: !isError && !reducedMotion,
          painter: _OrbitRingPainter(
            accentColor: accentColor,
            repaint: repaint,
            spin: spin,
            breathe: breathe,
            isError: isError,
            reducedMotion: reducedMotion,
          ),
          child: Center(
            child: reducedMotion || isError
                ? logo
                : ScaleTransition(
                    scale: Tween<double>(begin: 0.99, end: 1.02).animate(
                      CurvedAnimation(
                        parent: breathe,
                        curve: Curves.easeInOutSine,
                      ),
                    ),
                    child: logo,
                  ),
          ),
        ),
      ),
    );
  }
}

class _OrbitRingPainter extends CustomPainter {
  _OrbitRingPainter({
    required this.accentColor,
    required Listenable repaint,
    required this.spin,
    required this.breathe,
    required this.isError,
    required this.reducedMotion,
  }) : super(repaint: repaint);

  final Color accentColor;
  final Animation<double> spin;
  final Animation<double> breathe;
  final bool isError;
  final bool reducedMotion;

  // Matches the dual-arc silhouette: ~232 deg bright primary arc, ~18 deg small
  // gap, ~52 deg dim secondary arc, and ~58 deg open gap.
  static const double _baseStartAngle = 128 * math.pi / 180;
  static const double _primarySweep = 232 * math.pi / 180;
  static const double _smallGap = 18 * math.pi / 180;
  static const double _secondarySweep = 52 * math.pi / 180;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final side = size.shortestSide;
    final strokeWidth = (side * 0.026).clamp(2.6, 3.4);
    final ringRadius = side * 0.455;
    final breatheT = (isError || reducedMotion)
        ? 0.0
        : Curves.easeInOutSine.transform(breathe.value);

    // Inner dark accent-tinted disc separated from the outer ring by a crisp
    // pure-black gap.
    final innerRadius = ringRadius * (0.785 + 0.015 * breatheT);
    final innerTint = isError ? 0.16 : (0.155 + 0.045 * breatheT);
    final innerRect = Rect.fromCircle(center: center, radius: innerRadius);
    final innerPaint = Paint()
      ..style = PaintingStyle.fill
      ..shader = RadialGradient(
        colors: [
          Color.lerp(Colors.black, accentColor, innerTint + 0.035)!,
          Color.lerp(Colors.black, accentColor, innerTint - 0.015)!,
        ],
      ).createShader(innerRect);
    canvas.drawCircle(center, innerRadius, innerPaint);

    // Rotate the dual-arc ring smoothly clockwise around the center. When an
    // error stops the spin controller, holding the last angle avoids snapping.
    final rotation = reducedMotion
        ? _baseStartAngle
        : _baseStartAngle + spin.value * math.pi * 2;
    final arcRect = Rect.fromCircle(center: Offset.zero, radius: ringRadius);

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(rotation);

    // Secondary dim arc.
    final secondaryPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = accentColor.withValues(alpha: isError ? 0.18 : 0.28);
    canvas.drawArc(
      arcRect,
      _primarySweep + _smallGap,
      _secondarySweep,
      false,
      secondaryPaint,
    );

    // Subtle soft glow behind the primary bright arc.
    final glowPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth * 2.1
      ..strokeCap = StrokeCap.round
      ..color = accentColor.withValues(alpha: isError ? 0.10 : 0.22)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.0);
    canvas.drawArc(arcRect, 0, _primarySweep, false, glowPaint);

    // Crisp primary bright arc.
    final primaryPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = accentColor.withValues(alpha: isError ? 0.78 : 1.0);
    canvas.drawArc(arcRect, 0, _primarySweep, false, primaryPaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(_OrbitRingPainter oldDelegate) =>
      oldDelegate.accentColor != accentColor ||
      oldDelegate.spin != spin ||
      oldDelegate.breathe != breathe ||
      oldDelegate.isError != isError ||
      oldDelegate.reducedMotion != reducedMotion;
}

class _ProgressStatus extends StatelessWidget {
  const _ProgressStatus({
    super.key,
    required this.status,
    required this.compact,
  });

  final String status;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 300),
      child: AnimatedSwitcher(
        duration: OsmiumMotion.durationOr(context, OsmiumMotion.quick),
        switchInCurve: MiuixMotion.standardDecelerate,
        switchOutCurve: MiuixMotion.standardAccelerate,
        layoutBuilder: (currentChild, previousChildren) => Stack(
          alignment: Alignment.topCenter,
          children: [
            ...previousChildren,
            ?currentChild,
          ],
        ),
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.22),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        ),
        child: Text(
          status,
          key: ValueKey(status.split('\n').first),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: OsmiumTheme.fontFamily,
            fontSize: compact ? 13.5 : 14.5,
            fontWeight: FontWeight.w400,
            height: 1.45,
            letterSpacing: 0.15,
            color: Colors.white.withValues(alpha: 0.62),
          ),
        ),
      ),
    );
  }
}

class _ErrorBody extends StatelessWidget {
  const _ErrorBody({
    super.key,
    required this.message,
    required this.onCancel,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onCancel;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: OsmiumTheme.fontFamily,
              fontSize: 14,
              height: 1.45,
              color: OsmiumColors.dangerFgDark,
            ),
          ),
          const SizedBox(height: 24),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              MiuixButton(
                onPressed: onCancel,
                minHeight: 40,
                cornerRadius: 20,
                insideMargin: const EdgeInsets.symmetric(
                  horizontal: 22,
                  vertical: 8,
                ),
                colors: MiuixButtonColors(
                  color: Colors.white.withValues(alpha: 0.12),
                  disabledColor: Colors.white10,
                  contentColor: Colors.white,
                  disabledContentColor: Colors.white38,
                ),
                child: Text(context.l10n.back),
              ),
              const SizedBox(width: 12),
              MiuixButton(
                onPressed: onRetry,
                minHeight: 40,
                cornerRadius: 20,
                insideMargin: const EdgeInsets.symmetric(
                  horizontal: 22,
                  vertical: 8,
                ),
                colors: MiuixButtonColors(
                  color: OsmiumColors.accentOnGlass,
                  disabledColor: Colors.white12,
                  contentColor: OsmiumColors.onBrandDark,
                  disabledContentColor: Colors.white38,
                ),
                child: Text(context.l10n.reconnect),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
