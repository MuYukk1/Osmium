import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:perfect_freehand/perfect_freehand.dart' as freehand;

const inkPalette = <Color>[
  Color(0xffff465b),
  Color(0xffff922b),
  Color(0xffffda45),
  Color(0xff23cc85),
  Color(0xff30c9f3),
  Color(0xff4385ff),
  Color(0xffa578ff),
  Color(0xffffffff),
];

enum InkTool { pencil, watercolor, crayon, arrow, rectangle, oval, erase }

final class _Line {
  _Line(this.tool, this.color, this.width, this.points);
  final InkTool tool;
  final int color, width;
  final List<Offset> points;
  Size? cacheSize;
  Path? outline;

  bool hit(Offset point, Size viewport) {
    final a = points.first.scale(viewport.width, viewport.height);
    final b = points.last.scale(viewport.width, viewport.height);
    final p = point.scale(viewport.width, viewport.height);
    if (tool == InkTool.rectangle || tool == InkTool.oval)
      return Rect.fromPoints(a, b).inflate(10).contains(p);
    Offset previous = a;
    for (final v in points) {
      final current = v.scale(viewport.width, viewport.height);
      final delta = current - previous;
      final dx = p - previous;
      final q = delta.distanceSquared;
      final t = q == 0
          ? 0.0
          : ((dx.dx * delta.dx + dx.dy * delta.dy) / q).clamp(0.0, 1.0);
      if ((p - (previous + delta * t)).distance <= 12 + width) return true;
      previous = current;
    }
    return false;
  }

  void paint(Canvas canvas, Size size) {
    final scale = math.max(0.4, size.shortestSide / 900);
    final w = width * scale;
    final colorValue = inkPalette[color];
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = w
      ..color = colorValue;
    final a = points.first.scale(size.width, size.height);
    final b = points.last.scale(size.width, size.height);
    if (tool == InkTool.arrow) {
      final angle = (b - a).direction;
      final tip = math.min((b - a).distance * .55, w * 3 + 10 * scale);
      final path = Path()
        ..moveTo(a.dx, a.dy)
        ..lineTo(b.dx, b.dy);
      for (final sign in [-1, 1]) {
        final end = b - Offset.fromDirection(angle + sign * .58, tip);
        path.moveTo(b.dx, b.dy);
        path.lineTo(end.dx, end.dy);
      }
      canvas.drawPath(path, paint);
      return;
    }
    if (tool == InkTool.rectangle) {
      canvas.drawRect(Rect.fromPoints(a, b), paint);
      return;
    }
    if (tool == InkTool.oval) {
      canvas.drawOval(Rect.fromPoints(a, b), paint);
      return;
    }
    if (outline == null || cacheSize != size) {
      final path = Path();
      final stroke = freehand.getStroke(
        [
          for (final p in points)
            freehand.PointVector(p.dx * size.width, p.dy * size.height),
        ],
        options: freehand.StrokeOptions(
          size:
              w *
              (tool == InkTool.watercolor
                  ? 3.6
                  : tool == InkTool.crayon
                  ? 1.7
                  : 1),
          smoothing: .64,
          streamline: .25,
          thinning: tool == InkTool.pencil ? 0.27 : 0,
          isComplete: true,
        ),
      );
      if (stroke.isNotEmpty) path.addPolygon(stroke, true);
      outline = path;
      cacheSize = size;
    }
    canvas.drawPath(
      outline!,
      paint
        ..style = PaintingStyle.fill
        ..color = colorValue.withAlpha(
          tool == InkTool.watercolor
              ? 110
              : tool == InkTool.crayon
              ? 155
              : 255,
        ),
    );
    if (tool == InkTool.crayon) {
      final path = Path()..moveTo(a.dx, a.dy);
      for (var i = 0; i < points.length; i++) {
        final p = points[i].scale(size.width, size.height);
        path.lineTo(
          p.dx + w * ((17 * i + 3) % 11 - 5) / 8,
          p.dy + w * ((13 * i + 7) % 9 - 4) / 8,
        );
      }
      canvas.drawPath(
        path,
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(.8, w * .57)
          ..color = colorValue.withAlpha(175),
      );
    }
  }
}

final class InkBoard extends ChangeNotifier {
  InkBoard(this._send);
  final bool Function(Uint8List) _send;
  bool active = false, through = false, shared = true;
  bool _disposed = false;
  var tool = InkTool.pencil;
  int color = 0, width = 4;
  static const maxLines = 64, maxPoints = 192;
  final _lines = <_Line>[];
  final _redo = <_Line>[];
  _Line? _drawing;
  int _revision = 0, _rotate = 0, _retries = 0;
  bool _dirty = false;
  Timer? _heartbeat, _throttle;
  Object? _display;
  bool get canUndo => _lines.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  bool get draws => active && !through;

  void start() {
    if (_disposed) return;
    active = true;
    through = false;
    notifyListeners();
  }

  void setDisplay(Object value) {
    if (_display != null && _display != value) clear();
    _display = value;
  }

  void select(InkTool value) {
    end();
    tool = value;
    through = false;
    notifyListeners();
  }

  void setColor(int value) {
    if (value < 0 || value >= inkPalette.length) return;
    color = value;
    notifyListeners();
  }

  void setWidth(int value) {
    width = value.clamp(1, 16);
    notifyListeners();
  }

  void pass() {
    end();
    through = !through;
    notifyListeners();
  }

  void toggleSharing() {
    end();
    shared = !shared;
    _sync(all: true);
    notifyListeners();
  }

  void stop() {
    if (_disposed) return;
    active = false;
    through = false;
    clear();
  }

  void clear() {
    if (_disposed) return;
    _drawing = null;
    _lines.clear();
    _redo.clear();
    _sync();
    notifyListeners();
  }

  void _tick(Timer timer) {
    if (_disposed) {
      timer.cancel();
      return;
    }
    if (!active || !shared || _lines.isEmpty) {
      if (_retries > 0) {
        _retries--;
        _emit(-1);
      }
      if (_retries == 0) {
        timer.cancel();
        _heartbeat = null;
      }
      return;
    }
    final count = math.min(4, (_lines.length + 5) ~/ 6);
    for (var i = 0; i < count; i++) {
      _emit(_rotate++ % _lines.length);
    }
  }

  void _emit(int index) {
    if (_disposed) return;
    final line = index < 0 ? null : _lines[index];
    final data = ByteData(16 + 4 * (line?.points.length ?? 0));
    data.setUint32(0, 0xf7494e01);
    _revision = (_revision + 1) & 0xffffffff;
    if (_revision == 0) _revision = 1;
    data.setUint32(4, _revision, Endian.little);
    if (line != null) {
      data.setUint8(8, _lines.length);
      data.setUint8(9, index);
      data.setUint8(10, line.tool.index + 1);
      data.setUint8(11, line.color);
      data.setUint8(12, line.width);
      for (var i = 0; i < line.points.length; i++) {
        final p = line.points[i];
        data.setUint16(16 + 4 * i, (p.dx * 65535).round(), Endian.little);
        data.setUint16(18 + 4 * i, (p.dy * 65535).round(), Endian.little);
      }
    }
    _send(data.buffer.asUint8List());
  }

  void _sync({bool all = false}) {
    _dirty = false;
    _throttle?.cancel();
    _throttle = null;
    _heartbeat ??= Timer.periodic(const Duration(milliseconds: 320), _tick);
    if (!active || !shared || _lines.isEmpty) {
      _retries = 2;
      _emit(-1);
      return;
    }
    _retries = 0;
    if (all) {
      _rotate = 0;
      for (var i = 0; i < _lines.length; i++) _emit(i);
    } else
      _emit(_lines.length - 1);
  }

  void _queue() {
    if (!shared) return;
    _dirty = true;
    _throttle ??= Timer(const Duration(milliseconds: 32), () {
      _throttle = null;
      if (!_disposed && _dirty) _sync();
    });
  }

  void undo() {
    end();
    if (!canUndo) return;
    _redo.add(_lines.removeLast());
    _sync();
    notifyListeners();
  }

  void redo() {
    end();
    if (!canRedo) return;
    _lines.add(_redo.removeLast());
    _sync();
    notifyListeners();
  }

  void begin(Offset p, Size viewport) {
    if (!draws || _disposed) return;
    _drawing = null;
    _redo.clear();
    if (tool == InkTool.erase) {
      final index = _lines.lastIndexWhere((s) => s.hit(p, viewport));
      if (index >= 0) {
        _redo.add(_lines.removeAt(index));
        _sync(all: true);
        notifyListeners();
      }
      return;
    }
    final line = _drawing = _Line(tool, color, width, [
      p,
      if (tool.index >= 3) p,
    ]);
    final full = _lines.length >= maxLines;
    if (full) _lines.removeAt(0);
    _lines.add(line);
    if (shared) _sync(all: full);
    notifyListeners();
  }

  void move(Offset p, Size viewport) {
    final line = _drawing;
    if (line == null || !draws) return;
    final points = line.points;
    if (((points.last - p).scale(viewport.width, viewport.height)).distance < 1)
      return;
    if (line.tool.index >= 3) {
      points[1] = p;
    } else {
      if (points.length >= maxPoints) {
        for (var i = 2; i < points.length; i += 2) points[i ~/ 2] = points[i];
        points.length = maxPoints ~/ 2;
      }
      points.add(p);
      line.outline = null;
    }
    _queue();
    notifyListeners();
  }

  void end() {
    if (_drawing == null) return;
    _drawing = null;
    if (shared) _sync();
  }

  @override
  void dispose() {
    if (_disposed) return;
    if (shared && _lines.isNotEmpty) _emit(-1);
    _disposed = true;
    _throttle?.cancel();
    _heartbeat?.cancel();
    super.dispose();
  }
}

class _InkPainter extends CustomPainter {
  _InkPainter(this.board) : super(repaint: board);
  final InkBoard board;
  @override
  void paint(Canvas canvas, Size size) {
    for (final line in board._lines) {
      line.paint(canvas, size);
    }
  }

  @override
  bool shouldRepaint(_InkPainter old) => old.board != board;
}

class RemoteInkPad extends StatefulWidget {
  const RemoteInkPad({super.key, required this.board});
  final InkBoard board;
  @override
  State<RemoteInkPad> createState() => _RemoteInkPadState();
}

class _RemoteInkPadState extends State<RemoteInkPad> {
  int? _pointer;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.board,
    builder: (context, _) {
      final board = widget.board;
      if (!board.active) return const SizedBox.shrink();
      return LayoutBuilder(
        builder: (context, bounds) {
          final size = bounds.biggest;
          Offset normalized(Offset p) => Offset(
            (p.dx / math.max(1, size.width)).clamp(0.0, 1.0),
            (p.dy / math.max(1, size.height)).clamp(0.0, 1.0),
          );
          return IgnorePointer(
            ignoring: !board.draws,
            child: MouseRegion(
              cursor: SystemMouseCursors.precise,
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (e) {
                  if (_pointer != null) return;
                  _pointer = e.pointer;
                  board.begin(normalized(e.localPosition), size);
                },
                onPointerMove: (e) {
                  if (e.pointer == _pointer)
                    board.move(normalized(e.localPosition), size);
                },
                onPointerUp: (e) {
                  if (e.pointer == _pointer) {
                    board.move(normalized(e.localPosition), size);
                    board.end();
                    _pointer = null;
                  }
                },
                onPointerCancel: (e) {
                  if (e.pointer == _pointer) {
                    board.end();
                    _pointer = null;
                  }
                },
                child: RepaintBoundary(
                  child: CustomPaint(size: size, painter: _InkPainter(board)),
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

class RemoteInkBar extends StatefulWidget {
  const RemoteInkBar({super.key, required this.board, required this.labels});
  final InkBoard board;
  final Map<String, String> labels;
  @override
  State<RemoteInkBar> createState() => _RemoteInkBarState();
}

class _RemoteInkBarState extends State<RemoteInkBar> {
  Offset? _location;
  int _palette = 0;
  bool _compact = false;
  String t(String key) => widget.labels[key]!;
  static const _keys = [
    'Pencil',
    'Watercolor',
    'Crayon',
    'Arrow',
    'Rectangle',
    'Oval',
    'Erase',
  ];
  static const _icons = [
    Icons.edit_outlined,
    Icons.brush_rounded,
    Icons.draw_outlined,
    Icons.north_east_rounded,
    Icons.crop_square_rounded,
    Icons.circle_outlined,
    Icons.auto_fix_normal_rounded,
  ];
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.board,
    builder: (context, _) {
      final board = widget.board;
      if (!board.active) return const SizedBox.shrink();
      final index = board.tool.index;
      final color = inkPalette[board.color];
      Widget button(
        String key,
        IconData icon,
        VoidCallback? action, {
        bool selected = false,
        Color? tint,
        Widget? child,
      }) => SizedBox.square(
        dimension: 40,
        child: IconButton(
          tooltip: t(key),
          style: IconButton.styleFrom(
            backgroundColor: selected
                ? const Color(0xff334358)
                : Colors.transparent,
            foregroundColor: tint ?? Colors.white,
            disabledForegroundColor: Colors.white38,
            padding: EdgeInsets.zero,
            minimumSize: Size.zero,
            iconSize: 21,
          ),
          icon: child ?? Icon(icon),
          onPressed: action,
        ),
      );
      Widget surface(List<Widget> items) => Material(
        elevation: 8,
        color: const Color(0xf51a2130),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: Color(0x30ffffff)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(mainAxisSize: MainAxisSize.min, children: items),
          ),
        ),
      );
      void open(int key) =>
          setState(() => _palette = _palette == key ? 0 : key);
      return SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final w = math.min(box.maxWidth - 8, _compact ? 128.0 : 408.0);
            final pos = _location ?? Offset((box.maxWidth - w) / 2, 12);
            final left = pos.dx
                .clamp(0.0, math.max(0.0, box.maxWidth - w))
                .toDouble();
            final top = pos.dy
                .clamp(0.0, math.max(0.0, box.maxHeight - 50))
                .toDouble();
            final above = top > box.maxHeight / 2;
            final expand = box.maxHeight > 110 && _palette != 0 && !_compact;
            if (w <= 0) return const SizedBox.shrink();
            return Stack(
              children: [
                Positioned(
                  top: top,
                  left: left,
                  width: w,
                  child: surface([
                    Tooltip(
                      message: t('Move'),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onPanUpdate: (e) => setState(
                          () => _location = Offset(left, top) + e.delta,
                        ),
                        onTap: () => setState(() {
                          _compact = !_compact;
                          _palette = 0;
                        }),
                        child: SizedBox.square(
                          dimension: 40,
                          child: Icon(
                            _compact
                                ? Icons.unfold_more_rounded
                                : Icons.drag_indicator_rounded,
                            color: Colors.white60,
                            size: 20,
                          ),
                        ),
                      ),
                    ),
                    button(
                      board.through ? 'Draw' : 'Through',
                      board.through
                          ? Icons.edit_rounded
                          : Icons.ads_click_rounded,
                      () {
                        board.pass();
                        setState(() => _palette = 0);
                      },
                      selected: board.through,
                      tint: board.through ? const Color(0xff80e6b5) : null,
                    ),
                    if (!_compact) ...[
                      button(
                        'Tools',
                        _icons[index],
                        () => open(1),
                        selected: !board.through,
                        tint: color,
                      ),
                      button(
                        'Color',
                        Icons.palette_outlined,
                        () => open(2),
                        child: Container(
                          width: 19,
                          height: 19,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white70, width: 2),
                          ),
                        ),
                      ),
                      button('Width', Icons.line_weight_rounded, () => open(3)),
                      button(
                        'Undo',
                        Icons.undo_rounded,
                        board.canUndo ? board.undo : null,
                      ),
                      button(
                        'Redo',
                        Icons.redo_rounded,
                        board.canRedo ? board.redo : null,
                      ),
                      button(
                        board.shared ? 'Shared' : 'Private',
                        board.shared
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        board.toggleSharing,
                        tint: board.shared
                            ? const Color(0xff82dcff)
                            : Colors.white60,
                      ),
                      button(
                        'Clear',
                        Icons.delete_outline_rounded,
                        board.canUndo ? board.clear : null,
                      ),
                    ],
                    button('Close', Icons.close_rounded, () {
                      setState(() => _palette = 0);
                      board.stop();
                    }),
                  ]),
                ),
                if (expand)
                  Positioned(
                    left: left,
                    top: (top + (above ? -55 : 55))
                        .clamp(0.0, math.max(0.0, box.maxHeight - 50))
                        .toDouble(),
                    width: w,
                    child: Align(
                      alignment: Alignment.center,
                      child: surface([
                        if (_palette == 1)
                          for (var i = 0; i < _keys.length; i++)
                            button(
                              _keys[i],
                              _icons[i],
                              () {
                                board.select(InkTool.values[i]);
                                open(1);
                              },
                              selected: i == index,
                              tint: i == index ? color : null,
                            ),
                        if (_palette == 2)
                          for (var i = 0; i < inkPalette.length; i++)
                            button(
                              'Color',
                              Icons.circle,
                              () {
                                board.setColor(i);
                                open(2);
                              },
                              tint: inkPalette[i],
                              selected: i == board.color,
                              child: Icon(
                                i == board.color
                                    ? Icons.check_circle_rounded
                                    : Icons.circle,
                              ),
                            ),
                        if (_palette == 3)
                          for (final width in [2, 4, 7, 10, 14])
                            button(
                              'Width',
                              Icons.circle,
                              () {
                                board.setWidth(width);
                                open(3);
                              },
                              selected: board.width == width,
                              child: Icon(Icons.circle, size: width + 4.0),
                            ),
                      ]),
                    ),
                  ),
              ],
            );
          },
        ),
      );
    },
  );
}
