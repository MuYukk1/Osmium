import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/theme/osmium_motion.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/ui/shared/osmium_text_field.dart';

/// Shows a genuine Miuix squircle modal dialog (bottom-anchored on phones,
/// centered on tablets/desktop) using [MiuixSquircleBorder], [MiuixTheme],
/// and Miuix spring transitions — replacing native Material `AlertDialog`.
Future<T?> showMiuixModalDialog<T>({
  required BuildContext context,
  String? title,
  String? summary,
  Widget? headerBadge,
  required Widget Function(BuildContext dialogContext) contentBuilder,
  bool barrierDismissible = true,
  bool canPop = true,
  bool scrollContent = true,
  double maxWidth = MiuixDialogDefaults.maxWidth,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: MiuixTheme.of(context).colors.windowDimming,
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (dialogContext, _, _) {
      final theme = MiuixTheme.of(dialogContext);
      final isLarge = isMiuixLargeScreen(dialogContext);
      final pad = MediaQuery.paddingOf(dialogContext);
      final size = MediaQuery.sizeOf(dialogContext);
      final imeBottom = MediaQuery.viewInsetsOf(dialogContext).bottom;
      const radius = MiuixDialogDefaults.cornerRadius;
      final content = contentBuilder(dialogContext);
      final body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (headerBadge != null) ...[
            Center(child: headerBadge),
            const SizedBox(height: 10),
          ],
          if (title != null) ...[
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textStyles.title4
                  .copyWith(
                    fontWeight: FontWeight.w600,
                    color: MiuixDialogDefaults.titleColor(dialogContext),
                  )
                  .withMiuixWeight(theme.fontWeightAdjustment),
            ),
            const SizedBox(height: 12),
          ],
          if (summary != null) ...[
            Text(
              summary,
              textAlign: TextAlign.center,
              style: theme.textStyles.body1
                  .copyWith(
                    height: 1.45,
                    color: MiuixDialogDefaults.summaryColor(dialogContext),
                  )
                  .withMiuixWeight(theme.fontWeightAdjustment),
            ),
            const SizedBox(height: 18),
          ],
          if (scrollContent) content else Flexible(child: content),
        ],
      );
      final verticalMargin = !scrollContent && imeBottom > 0
          ? MiuixDialogDefaults.outsideMargin.height
          : MiuixDialogDefaults.insideMargin.height;

      return PopScope(
        canPop: canPop,
        child: Material(
          type: MaterialType.transparency,
          child: AnimatedPadding(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
            padding: EdgeInsets.fromLTRB(
              MiuixDialogDefaults.outsideMargin.width,
              pad.top + 12,
              MiuixDialogDefaults.outsideMargin.width,
              math.max(pad.bottom, imeBottom) +
                  MiuixDialogDefaults.outsideMargin.height,
            ),
            child: Align(
              alignment: isLarge ? Alignment.center : Alignment.bottomCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: maxWidth,
                  maxHeight: size.height * 0.84,
                ),
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    color: MiuixDialogDefaults.backgroundColor(dialogContext),
                    shape: const MiuixSquircleBorder(cornerRadius: radius),
                  ),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: MiuixDialogDefaults.insideMargin.width,
                      vertical: verticalMargin,
                    ),
                    child: scrollContent
                        ? SingleChildScrollView(child: body)
                        : body,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (dialogContext, animation, _, child) {
      final isLarge = isMiuixLargeScreen(dialogContext);
      return _MiuixModalMotion(
        animation: animation,
        slideDistance: isLarge ? 0 : 0.25,
        startScale: isLarge ? 0.9 : 1,
        fade: true,
        child: child,
      );
    },
  );
}

/// Single-action Miuix informational alert dialog.
Future<void> showMiuixAlertDialog({
  required BuildContext context,
  required String title,
  String? message,
  String? confirmLabel,
}) {
  return showMiuixModalDialog<void>(
    context: context,
    title: title,
    summary: message,
    contentBuilder: (ctx) => MiuixTextButton(
      confirmLabel ?? ctx.l10n.gotIt,
      onPressed: () => Navigator.of(ctx).pop(),
      colors: MiuixButtonDefaults.buttonColorsPrimary(ctx),
    ),
  );
}

/// Two-action Miuix confirmation dialog (Cancel / Confirm).
Future<bool> showMiuixConfirmDialog({
  required BuildContext context,
  required String title,
  String? message,
  String? cancelLabel,
  String? confirmLabel,
  bool destructive = false,
}) async {
  final res = await showMiuixModalDialog<bool>(
    context: context,
    title: title,
    summary: message,
    contentBuilder: (ctx) {
      final isDark = MiuixTheme.of(ctx).brightness == Brightness.dark;
      final confirmColors = destructive
          ? MiuixButtonColors(
              color: OsmiumColors.dangerFg(isDark),
              disabledColor: OsmiumColors.dangerFg(isDark).withValues(alpha: 0.4),
              contentColor: Colors.white,
              disabledContentColor: Colors.white70,
            )
          : MiuixButtonDefaults.buttonColorsPrimary(ctx);
      return Row(
        children: [
          Expanded(
            child: MiuixTextButton(
              cancelLabel ?? ctx.l10n.actionCancel,
              onPressed: () => Navigator.of(ctx).pop(false),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: MiuixTextButton(
              confirmLabel ?? ctx.l10n.actionConfirm,
              onPressed: () => Navigator.of(ctx).pop(true),
              colors: confirmColors,
            ),
          ),
        ],
      );
    },
  );
  return res == true;
}

Future<String?> showMiuixInputDialog({
  required BuildContext context,
  required String title,
  String? summary,
  required String initialValue,
  String? hintText,
  String? cancelLabel,
  String? confirmLabel,
  String? extraActionLabel,
  String? extraActionResult,
  TextInputType? keyboardType,
  bool obscureText = false,
  String? Function(String value)? validator,
}) {
  return showMiuixModalDialog<String>(
    context: context,
    title: title,
    summary: summary,
    contentBuilder: (_) => _MiuixInputDialogContent(
      initialValue: initialValue,
      hintText: hintText,
      cancelLabel: cancelLabel,
      confirmLabel: confirmLabel,
      extraActionLabel: extraActionLabel,
      extraActionResult: extraActionResult,
      keyboardType: keyboardType,
      obscureText: obscureText,
      validator: validator,
    ),
  );
}

class _MiuixInputDialogContent extends StatefulWidget {
  const _MiuixInputDialogContent({
    required this.initialValue,
    required this.hintText,
    required this.cancelLabel,
    required this.confirmLabel,
    required this.extraActionLabel,
    required this.extraActionResult,
    required this.keyboardType,
    required this.obscureText,
    required this.validator,
  });

  final String initialValue;
  final String? hintText;
  final String? cancelLabel;
  final String? confirmLabel;
  final String? extraActionLabel;
  final String? extraActionResult;
  final TextInputType? keyboardType;
  final bool obscureText;
  final String? Function(String value)? validator;

  @override
  State<_MiuixInputDialogContent> createState() =>
      _MiuixInputDialogContentState();
}

class _MiuixInputDialogContentState extends State<_MiuixInputDialogContent> {
  late final _controller = TextEditingController.fromValue(
    TextEditingValue(
      text: widget.initialValue,
      selection: TextSelection(
        baseOffset: 0,
        extentOffset: widget.initialValue.length,
      ),
    ),
  );
  String? _errorText;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
    final value = widget.obscureText ? _controller.text : _controller.text.trim();
    final error = widget.validator?.call(value);
    if (error != null) {
      setState(() => _errorText = error);
      return;
    }
    Navigator.of(context).pop(value);
  }

  void _close([String? result]) {
    if (mounted && ModalRoute.isCurrentOf(context) == true) {
      Navigator.of(context).pop(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OsmiumTextField(
          controller: _controller,
          hintText: widget.hintText,
          autofocus: true,
          keyboardType: widget.keyboardType,
          obscureText: widget.obscureText,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
        ),
        if (_errorText case final error?) ...[
          const SizedBox(height: 8),
          MiuixText(
            error,
            style: theme.textStyles.footnote1,
            color: OsmiumColors.dangerFg(theme.brightness == Brightness.dark),
          ),
        ],
        const SizedBox(height: 18),
        Row(
          children: [
            if (widget.extraActionLabel case final label?) ...[
              MiuixTextButton(
                label,
                onPressed: () => _close(widget.extraActionResult ?? ''),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: MiuixTextButton(
                widget.cancelLabel ?? context.l10n.actionCancel,
                onPressed: _close,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: MiuixTextButton(
                widget.confirmLabel ?? context.l10n.actionSave,
                onPressed: _submit,
                colors: MiuixButtonDefaults.buttonColorsPrimary(context),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Shows a genuine Miuix squircle bottom sheet ([MiuixBottomSheetDefaults])
/// with drag handle, title header, and spring slide-up animation — replacing
/// native Material `showModalBottomSheet`.
Future<T?> showMiuixModalSheet<T>({
  required BuildContext context,
  String? title,
  Widget? trailingAction,
  bool isScrollControlled = true,
  Color? backgroundColor,
  required Widget Function(BuildContext sheetContext) builder,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: MiuixTheme.of(context).colors.windowDimming,
    transitionDuration: const Duration(milliseconds: 280),
    pageBuilder: (sheetContext, _, _) {
      final theme = MiuixTheme.of(sheetContext);
      final pad = MediaQuery.paddingOf(sheetContext);
      final imeBottom = isScrollControlled
          ? MediaQuery.viewInsetsOf(sheetContext).bottom
          : 0.0;
      final bg =
          backgroundColor ?? MiuixBottomSheetDefaults.backgroundColor(sheetContext);
      const radius = MiuixBottomSheetDefaults.cornerRadius;

      return Material(
        type: MaterialType.transparency,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MiuixBottomSheetDefaults.maxWidth,
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.88,
            ),
            child: AnimatedPadding(
              duration: const Duration(milliseconds: 150),
              curve: Curves.easeOut,
              padding: EdgeInsets.only(bottom: imeBottom),
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(radius),
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(color: bg),
                  child: Padding(
                    padding: EdgeInsets.only(bottom: pad.bottom),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Miuix drag handle
                        Padding(
                          padding: const EdgeInsets.only(top: 10, bottom: 6),
                          child: Center(
                            child: Container(
                              width: 40,
                              height: 4,
                              decoration: BoxDecoration(
                                color: MiuixBottomSheetDefaults.dragHandleColor(
                                  sheetContext,
                                ),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ),
                        if (title != null || trailingAction != null)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 4, 16, 10),
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                if (title != null)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 40,
                                    ),
                                    child: Text(
                                      title,
                                      textAlign: TextAlign.center,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textStyles.title4
                                          .copyWith(
                                            fontWeight: FontWeight.w600,
                                            color: theme.colors.onBackground,
                                          )
                                          .withMiuixWeight(
                                            theme.fontWeightAdjustment,
                                          ),
                                    ),
                                  ),
                                if (trailingAction != null)
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: trailingAction,
                                  ),
                              ],
                            ),
                          ),
                        Flexible(child: builder(sheetContext)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (_, animation, _, child) =>
        _MiuixModalMotion(animation: animation, slideDistance: 1, child: child),
  );
}

class _MiuixModalMotion extends StatelessWidget {
  const _MiuixModalMotion({
    required this.animation,
    required this.slideDistance,
    required this.child,
    this.startScale = 1,
    this.fade = false,
  });

  final Animation<double> animation;
  final double slideDistance;
  final double startScale;
  final bool fade;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = OsmiumMotion.reduced(context);
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (_, child) {
        final curve = animation.status == AnimationStatus.reverse
            ? MiuixMotion.standardAccelerate
            : MiuixMotion.standardDecelerate;
        final progress = reduceMotion ? 1.0 : curve.transform(animation.value);
        return FractionalTranslation(
          translation: Offset(0, slideDistance * (1 - progress)),
          child: Opacity(
            opacity: fade ? progress : 1,
            child: Transform.scale(
              scale: startScale + (1 - startScale) * progress,
              child: child,
            ),
          ),
        );
      },
    );
  }
}

VoidCallback? _dismissActiveToast;

/// Shows a lightweight Miuix-styled floating pill toast at the bottom of the
/// overlay, replacing native Android Material `SnackBar`.
VoidCallback? showMiuixToast(
  BuildContext context,
  String message, {
  Duration duration = const Duration(milliseconds: 2200),
  OverlayState? targetOverlay,
}) {
  final overlay = targetOverlay ?? Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return null;

  _dismissActiveToast?.call();

  final isDark = Theme.of(context).brightness == Brightness.dark;
  final bottomPad = MediaQuery.paddingOf(context).bottom;

  final entry = OverlayEntry(
    builder: (ctx) => Positioned(
      left: 24,
      right: 24,
      bottom: bottomPad + 86,
      child: IgnorePointer(
        child: Center(
          child: Material(
            type: MaterialType.transparency,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 200),
              curve: MiuixMotion.standardDecelerate,
              builder: (_, t, child) => Opacity(
                opacity: t,
                child: Transform.translate(
                  offset: Offset(0, (1 - t) * 10),
                  child: child,
                ),
              ),
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: isDark
                      ? const Color(0xF02B2F3A)
                      : const Color(0xEC1E222B),
                  shape: const MiuixSquircleBorder(cornerRadius: 16),
                  shadows: const [
                    BoxShadow(
                      color: Color(0x28000000),
                      blurRadius: 16,
                      offset: Offset(0, 6),
                    ),
                  ],
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 11,
                  ),
                  child: Text(
                    message,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontFamily: OsmiumTheme.fontFamily,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  late final Timer timer;
  void dismiss() {
    if (_dismissActiveToast != dismiss) return;
    _dismissActiveToast = null;
    timer.cancel();
    entry.remove();
    entry.dispose();
  }

  overlay.insert(entry);
  _dismissActiveToast = dismiss;
  timer = Timer(duration, dismiss);
  return dismiss;
}
