import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:macos_ui/macos_ui.dart';

import '../../core/strings.dart';
import '../theme/osmium_typography.dart';
import '../theme/osmium_mac_theme.dart';
import '../widgets/osmium_card.dart';

/// Every control on an account row is [kOsmiumControlHeight] tall so text
/// fields and buttons share one height and baseline.
const accountControlSize = ControlSize.large;

/// Leading column of a row: 24 wide plus the 14 gap, like Windows'
/// SettingsRowCard (28 + 14). Icon-less rows indent by the same amount so
/// every title in a card starts on one line.
const double _leadWidth = 24;
const double _leadGap = 14;

/// Mirrors the Windows SettingsRowCard: icon, title (+ caption), trailing
/// controls. Same metrics as the shared [SettingsRow], plus a custom leading
/// widget and title indent for icon-less rows.
class AccountRow extends StatelessWidget {
  const AccountRow({
    super.key,
    required this.title,
    this.icon,
    this.leading,
    this.indent = false,
    this.caption,
    this.trailing,
    this.onTap,
  });

  final String title;
  final IconData? icon;
  final Widget? leading;
  final bool indent;
  final String? caption;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final lead = leading ?? (icon == null ? null : MacosIcon(icon, size: 19));
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: OsmiumMacTheme.rowMinHeight),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        child: Row(
          children: [
            if (lead != null) ...[
              SizedBox(
                width: _leadWidth,
                child: Center(child: lead),
              ),
              const SizedBox(width: _leadGap),
            ] else if (indent)
              const SizedBox(width: _leadWidth + _leadGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  OsmiumText(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MacosTheme.of(context).typography.body
                        .copyWith(fontWeight: FontWeight.w500),
                  ),
                  if (caption case final c? when c.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: OsmiumText(
                        c,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: accountLabel(context),
                      ),
                    ),
                ],
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 12), trailing!],
          ],
        ),
      ),
    );
    if (onTap == null) return row;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: row,
      ),
    );
  }
}

/// A standalone (non-grouped) row card, used for list headers and items.
class AccountRowCard extends StatelessWidget {
  const AccountRowCard({super.key, required this.row, this.onTap});

  final AccountRow row;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) =>
      OsmiumCard(padding: EdgeInsets.zero, onTap: onTap, child: row);
}

/// Grey section label inside a grouped card ("第三方平台绑定").
class AccountCardHeader extends StatelessWidget {
  const AccountCardHeader(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
    child: OsmiumText(
      text,
      style: accountLabel(context).copyWith(fontWeight: FontWeight.w600),
    ),
  );
}

/// Horizontal run of trailing controls / status text, vertically centred.
class AccountTrailing extends StatelessWidget {
  const AccountTrailing(this.children, {super.key, this.spacing = 8});

  final List<Widget> children;
  final double spacing;

  @override
  Widget build(BuildContext context) =>
      Row(mainAxisSize: MainAxisSize.min, spacing: spacing, children: children);
}

/// Secondary status text next to a row's buttons (13, like Windows).
class AccountStatus extends StatelessWidget {
  const AccountStatus(this.text, {super.key, this.color, this.width});

  final String text;
  final Color? color;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final label = OsmiumText(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: width == null ? null : TextAlign.right,
      style: TextStyle(
        fontSize: 13,
        color: color ?? OsmiumMacTheme.secondaryText(context),
        fontFeatures: OsmiumMacTheme.tabular,
      ),
    );
    return width == null
        ? ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 280),
            child: label,
          )
        : SizedBox(width: width, child: label);
  }
}

TextStyle accountLabel(BuildContext context) =>
    TextStyle(fontSize: 12, color: OsmiumMacTheme.secondaryText(context));

/// Text for a destructive bezel button (Windows: critical foreground).
Widget dangerLabel(String text) =>
    OsmiumText(text, style: const TextStyle(color: OsmiumMacTheme.danger));

/// "Osmium-XXXXXX", matching Windows AccountService.GenerateRandomUsername.
String randomAccountUsername() {
  const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  final rng = Random.secure();
  return 'Osmium-${List.generate(6, (_) => chars[rng.nextInt(chars.length)]).join()}';
}

String formatAccountTime(Object? raw) {
  final t = DateTime.tryParse('${raw ?? ''}')?.toLocal();
  if (t == null) return '${raw ?? '-'}';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} '
      '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

/// Windows FormatRemoteDuration wording.
String formatAccountDuration(int totalSeconds) {
  final s = max(0, totalSeconds);
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  if (h > 0) return m > 0 ? appStrings.durationHoursMinutes(h, m) : appStrings.durationHours(h);
  if (m > 0) return sec > 0 ? appStrings.durationMinutesSeconds(m, sec) : appStrings.durationMinutes(m);
  return appStrings.durationSeconds(sec);
}

/// Vector glyphs the Windows page draws as XAML paths (24×24 viewbox).
enum AccountGlyph {
  google([
    (
      0xFF4285F4,
      'M23.745,12.27 C23.745,11.48 23.675,10.73 23.555,10 H12.255 V14.51 H18.725 C18.435,15.99 17.585,17.24 16.325,18.09 V21.09 H20.185 C22.445,19 23.745,15.92 23.745,12.27 Z',
    ),
    (
      0xFF34A853,
      'M12.255,24 C15.495,24 18.205,22.92 20.185,21.09 L16.325,18.09 C15.245,18.81 13.875,19.25 12.255,19.25 C9.125,19.25 6.475,17.14 5.525,14.29 H1.545 V17.38 C3.515,21.3 7.565,24 12.255,24 Z',
    ),
    (
      0xFFFBBC05,
      'M5.525,14.29 C5.275,13.57 5.145,12.8 5.145,12 C5.145,11.2 5.285,10.43 5.525,9.71 V6.62 H1.545 A11.86,11.86 0 0 0 1.545,17.38 L5.525,14.29 Z',
    ),
    (
      0xFFEA4335,
      'M12.255,4.75 C14.025,4.75 15.605,5.36 16.855,6.55 L20.275,3.13 C18.205,1.19 15.495,0 12.255,0 C7.565,0 3.515,2.7 1.545,6.62 L5.525,9.71 C6.475,6.86 9.125,4.75 12.255,4.75 Z',
    ),
  ]),
  apple([
    (0, 'M17 0C17 2.7 14.8 5 12 5.1C11.7 2.6 14.5 0.1 17 0Z M21.6 17.6C21.1 19.6 18.8 24 16.5 24C15.2 24 14.2 23.2 12.6 23.2C11 23.2 9.7 24 8.6 24C6 24 2.5 18.6 2.5 12.8C2.5 8.6 5.3 5.6 8.6 5.6C10 5.6 11.6 6.5 12.6 6.5C13.6 6.5 15.2 5.4 17 5.5C18.8 5.6 20.4 6.3 21.4 7.9C17.4 10.1 17.7 15.7 21.6 17.6Z'),
  ]),
  microsoft([
    (0xFFF25022, 'M0 0H11V11H0Z'),
    (0xFF7FBA00, 'M13 0H24V11H13Z'),
    (0xFF00A4EF, 'M0 13H11V24H0Z'),
    (0xFFFFB900, 'M13 13H24V24H13Z'),
  ]),
  github([
    (0, 'M12 0.297 C5.37 0.297 0 5.67 0 12.297 C0 17.6 3.438 22.097 8.205 23.682 C8.805 23.795 9.025 23.424 9.025 23.105 C9.025 22.82 9.015 22.065 9.01 21.065 C5.672 21.789 4.968 19.455 4.968 19.455 C4.422 18.07 3.633 17.7 3.633 17.7 C2.546 16.956 3.717 16.971 3.717 16.971 C4.922 17.055 5.555 18.207 5.555 18.207 C6.625 20.042 8.364 19.512 9.05 19.205 C9.158 18.429 9.467 17.9 9.81 17.6 C7.145 17.3 4.344 16.268 4.344 11.67 C4.344 10.36 4.809 9.29 5.579 8.45 C5.444 8.147 5.039 6.927 5.684 5.274 C5.684 5.274 6.689 4.952 8.984 6.504 C9.944 6.237 10.964 6.105 11.984 6.099 C13.004 6.105 14.024 6.237 14.984 6.504 C17.264 4.952 18.269 5.274 18.269 5.274 C18.914 6.927 18.509 8.147 18.389 8.45 C19.154 9.29 19.619 10.36 19.619 11.67 C19.619 16.28 16.814 17.295 14.144 17.59 C14.564 17.95 14.954 18.686 14.954 19.81 C14.954 21.416 14.939 22.706 14.939 23.096 C14.939 23.411 15.149 23.786 15.764 23.666 C20.565 22.092 24 17.592 24 12.297 C24 5.67 18.627 0.297 12 0.297 Z'),
  ]),
  qq([
    (
      0xFF12B7F5,
      'M21.395,15.035 A39.548,39.548 0 0 0 20.592,12.771 L19.513,10.076 C19.514,10.044 19.527,9.514 19.527,9.24 C19.526,4.632 17.351,0 12,0 C6.649,0 4.474,4.632 4.474,9.241 C4.474,9.515 4.487,10.045 4.488,10.077 L3.408,12.772 A38.97,38.97 0 0 0 2.606,15.036 C1.585,18.319 1.916,19.679 2.168,19.709 C2.708,19.774 4.271,17.237 4.271,17.237 C4.271,18.706 5.027,20.624 6.665,22.008 C6.053,22.196 5.302,22.487 4.82,22.843 C4.386,23.163 4.441,23.489 4.519,23.621 C4.862,24.199 10.402,23.99 12.001,23.81 C13.601,23.99 19.141,24.199 19.484,23.621 C19.562,23.489 19.616,23.163 19.183,22.843 C18.7,22.487 17.95,22.197 17.337,22.007 C18.974,20.623 19.73,18.705 19.73,17.236 C19.73,17.236 21.293,19.773 21.833,19.708 C22.084,19.678 22.414,18.318 21.393,15.036 Z',
    ),
  ]),
  wechat([
    (
      0xFF07C160,
      'M8.691,2.188 C3.891,2.188 0,5.476 0,9.53 C0,11.742 1.17,13.733 3.002,15.08 A0.59,0.59 0 0 1 3.215,15.745 L2.825,17.225 C2.806,17.295 2.777,17.366 2.777,17.438 C2.777,17.601 2.907,17.733 3.067,17.733 A0.326,0.326 0 0 0 3.234,17.679 L5.137,16.565 A0.864,0.864 0 0 1 5.854,16.467 A10.16,10.16 0 0 0 8.691,16.87 C8.967,16.87 9.234,16.843 9.502,16.82 C8.645,14.242 9.659,11.848 11.434,10.374 C13.137,8.959 15.316,8.394 17.287,8.536 C16.711,4.953 13.091,2.188 8.691,2.188 Z M5.785,5.991 C6.427,5.991 6.947,6.52 6.947,7.171 A1.17,1.17 0 0 1 5.785,8.349 A1.17,1.17 0 0 1 4.623,7.17 C4.623,6.519 5.143,5.991 5.785,5.991 Z M11.598,5.991 C12.24,5.991 12.76,6.52 12.76,7.171 A1.17,1.17 0 0 1 11.598,8.349 A1.17,1.17 0 0 1 10.436,7.171 C10.436,6.52 10.956,5.991 11.598,5.991 Z M16.938,8.858 C15.141,8.806 13.192,9.37 11.658,10.644 C9.938,12.072 8.971,14.364 9.878,16.864 C10.82,19.317 13.544,21.093 16.762,21.093 C17.588,21.093 18.384,20.973 19.123,20.757 A0.722,0.722 0 0 1 19.721,20.839 L21.305,21.765 A0.272,0.272 0 0 0 21.445,21.812 C21.579,21.812 21.685,21.701 21.685,21.565 C21.685,21.505 21.662,21.445 21.647,21.388 L21.32,20.155 A0.582,0.582 0 0 1 21.297,19.999 A0.49,0.49 0 0 1 21.498,19.601 C23.024,18.48 24,16.82 24,14.98 C24,11.77 21.069,9.143 17.344,8.892 V8.89 C17.209,8.88 17.074,8.863 16.937,8.858 Z M14.408,12.132 C14.943,12.132 15.377,12.572 15.377,13.114 A0.976,0.976 0 0 1 14.408,14.097 A0.976,0.976 0 0 1 13.439,13.114 C13.439,12.572 13.873,12.132 14.409,12.132 Z M19.252,12.132 C19.787,12.132 20.221,12.572 20.221,13.114 A0.976,0.976 0 0 1 19.252,14.097 A0.976,0.976 0 0 1 18.283,13.114 C18.283,12.572 18.717,12.132 19.252,12.132 Z',
    ),
  ]),
  // Colour 0 = current text colour.
  key([
    (
      0,
      'M7,14 A2,2 0 1 1 7,10 A2,2 0 1 1 7,14 Z M12.65,10 A6,6 0 1 0 12.65,14 H17 V18 H21 V14 H23 V10 H12.65 Z',
    ),
  ]);

  const AccountGlyph(this.paths);

  final List<(int, String)> paths;

  static AccountGlyph? provider(String id) => switch (id) {
    'google' => google,
    'github' => github,
    'microsoft' => microsoft,
    'apple' => apple,
    'qq' => qq,
    'wechat' => wechat,
    _ => null,
  };
}

class AccountGlyphIcon extends StatelessWidget {
  const AccountGlyphIcon(this.glyph, {super.key, this.size = 20});

  final AccountGlyph glyph;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _GlyphPainter(
      glyph,
      MacosTheme.of(context).typography.body.color ?? const Color(0xFF000000),
    ),
  );
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.glyph, this.ink);

  final AccountGlyph glyph;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    for (final (color, data) in glyph.paths) {
      canvas.drawPath(
        _parseSvgPath(data)..fillType = PathFillType.evenOdd,
        Paint()..color = color == 0 ? ink : Color(color),
      );
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.glyph != glyph || old.ink != ink;
}

/// Minimal parser for the absolute M/L/H/V/C/A/Z path data above.
Path _parseSvgPath(String data) {
  final tokens = RegExp(r'[MLHVCAZ]|-?(?:\d+\.?\d*|\.\d+)')
      .allMatches(data)
      .map((m) => m.group(0)!)
      .toList();
  final path = Path();
  var i = 0;
  var cmd = 'M';
  var x = 0.0, y = 0.0;
  double n() => double.parse(tokens[i++]);
  while (i < tokens.length) {
    if (RegExp(r'[A-Z]').hasMatch(tokens[i])) cmd = tokens[i++];
    switch (cmd) {
      case 'M':
        path.moveTo(x = n(), y = n());
        cmd = 'L';
      case 'L':
        path.lineTo(x = n(), y = n());
      case 'H':
        path.lineTo(x = n(), y);
      case 'V':
        path.lineTo(x, y = n());
      case 'C':
        path.cubicTo(n(), n(), n(), n(), x = n(), y = n());
      case 'A':
        final rx = n(), ry = n(), rot = n(), large = n(), sweep = n();
        path.arcToPoint(
          Offset(x = n(), y = n()),
          radius: Radius.elliptical(rx, ry),
          rotation: rot,
          largeArc: large != 0,
          clockwise: sweep != 0,
        );
      case 'Z':
        path.close();
    }
  }
  return path;
}
