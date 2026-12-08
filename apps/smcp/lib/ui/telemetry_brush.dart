import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

class TelemetryBrush extends StatefulWidget {
  const TelemetryBrush({
    super.key,
    required this.bars,
    required this.win,
    required this.minSpan,
    required this.onChanged,
  });
  final List<double> bars;
  final RangeValues win;
  final double minSpan;
  final ValueChanged<RangeValues> onChanged;

  @override
  State<TelemetryBrush> createState() => _TelemetryBrushState();
}

class _TelemetryBrushState extends State<TelemetryBrush> {
  int _mode = 2;
  double _w = 1;

  void _center(double x) {
    final half = (widget.win.end - widget.win.start) / 2;
    final c = (x / _w).clamp(half, 1 - half);
    widget.onChanged(RangeValues(c - half, c + half));
  }

  void _start(double x) {
    final s = widget.win.start * _w, e = widget.win.end * _w;
    _mode = (x - s).abs() < 20
        ? 0
        : (x - e).abs() < 20
        ? 1
        : 2;
    if (_mode == 2 && (x < s || x > e)) _center(x);
  }

  void _move(double dx) {
    final d = dx / _w, m = widget.minSpan;
    var a = widget.win.start, b = widget.win.end;
    if (_mode == 0) {
      a = (a + d).clamp(0, b - m);
    } else if (_mode == 1) {
      b = (b + d).clamp(a + m, 1);
    } else {
      final len = b - a;
      a = (a + d).clamp(0, 1 - len);
      b = a + len;
    }
    widget.onChanged(RangeValues(a, b));
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, k) {
      _w = k.maxWidth;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) => _center(d.localPosition.dx),
        onHorizontalDragStart: (d) => _start(d.localPosition.dx),
        onHorizontalDragUpdate: (d) => _move(d.delta.dx),
        child: CustomPaint(size: Size(_w, 44), painter: _Painter(widget.bars, widget.win)),
      );
    },
  );
}

class _Painter extends CustomPainter {
  _Painter(this.bars, this.win);
  final List<double> bars;
  final RangeValues win;

  @override
  void paint(Canvas c, Size s) {
    c.drawRRect(RRect.fromRectAndRadius(Offset.zero & s, const Radius.circular(10)), Paint()..color = Palette.ink5);
    final bw = s.width / max(bars.length, 1), bar = Paint()..color = Palette.ink30;
    for (var i = 0; i < bars.length; i++) {
      if (bars[i] <= 0) continue;
      final h = max(bars[i] * (s.height - 12), 2.0);
      c.drawRect(Rect.fromLTWH(i * bw + bw * 0.15, s.height - 6 - h, max(bw * 0.7, 1), h), bar);
    }
    final a = win.start * s.width, b = win.end * s.width;
    final dim = Paint()..color = Palette.white.withValues(alpha: 0.75);
    c.drawRect(Rect.fromLTRB(0, 0, a, s.height), dim);
    c.drawRect(Rect.fromLTRB(b, 0, s.width, s.height), dim);
    c.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTRB(a + 0.75, 0.75, b - 0.75, s.height - 0.75), const Radius.circular(10)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Palette.black,
    );
    final grip = Paint()..color = Palette.black;
    for (final x in [a, b]) {
      c.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(x.clamp(3, s.width - 3), s.height / 2), width: 5, height: 18),
          const Radius.circular(3),
        ),
        grip,
      );
    }
  }

  @override
  bool shouldRepaint(_Painter o) => o.win != win || o.bars != bars;
}
