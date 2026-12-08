import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import 'format.dart';
import 'telemetry_brush.dart';
import 'telemetry_model.dart';
import 'theme.dart';

class _Chart {
  final String title, unit;
  final int f;
  final Color color;
  final int? overlay;
  final double? minY, maxY;
  final Map<int, String>? cats;
  final List<(double, Color)>? zones;
  const _Chart(this.title, this.unit, this.f, this.color, {this.overlay, this.minY, this.maxY, this.cats, this.zones});
}

const _red = Color(0xFFE5484D);
const _amber = Color(0xFFF5A623);
const _charts = [
  _Chart('Battery', '%', 0, Palette.online, overlay: 1, minY: 0, maxY: 100, zones: [(20, _red)]),
  _Chart('Cell signal', 'dBm', 3, Palette.read, minY: -120, maxY: -50, zones: [(-100, _red), (-85, _amber)]),
  _Chart(
    'Network',
    '',
    2,
    Palette.black,
    minY: 0,
    maxY: 5,
    cats: {0: 'none', 1: '2G', 2: '3G', 3: '4G', 4: '5G', 5: 'WiFi'},
  ),
  _Chart('Movement', 'm/s²', 5, Palette.black, overlay: 4, minY: 0),
  _Chart('Speed', 'km/h', 6, _red, minY: 0),
  _Chart('Rotation', 'rad/s', 7, Palette.read, minY: 0),
  _Chart('Magnetic field', 'µT', 8, _amber, minY: 0),
];
const _overlayName = {1: 'Charging', 4: 'Moving'};
final _axis = TextStyles.meta.copyWith(fontSize: 11, color: Palette.ink60);

class TelemetryGraphs extends StatefulWidget {
  const TelemetryGraphs({super.key, required this.load});
  final TelemetryLoad load;

  @override
  State<TelemetryGraphs> createState() => _TelemetryGraphsState();
}

class _TelemetryGraphsState extends State<TelemetryGraphs> {
  RangeValues _win = const RangeValues(0, 1);
  final _collapsed = <int>{};

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Palette.white,
    appBar: AppBar(
      backgroundColor: Palette.white,
      elevation: 0,
      iconTheme: const IconThemeData(color: Palette.black),
      shape: const Border(bottom: BorderSide(color: Palette.line)),
      title: Text('Graphs', style: TextStyles.headline),
    ),
    body: ListenableBuilder(
      listenable: widget.load,
      builder: (context, _) {
        final a = widget.load.agg;
        if (a == null) return const SizedBox.shrink();
        final b0 = (_win.start * a.n).floor(), b1 = max(b0 + 1, (_win.end * a.n).ceil());
        return LayoutBuilder(
          builder: (context, c) {
            final cols = c.maxWidth >= 720 ? 2 : 1;
            final w = (c.maxWidth - 24 - (cols - 1) * 12) / cols;
            return ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
              children: [
                _topBar(a, b0, b1),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (var i = 0; i < _charts.length; i++)
                      SizedBox(width: w, child: _card(i, _charts[i], a, b0, b1, w)),
                  ],
                ),
              ],
            );
          },
        );
      },
    ),
  );

  Widget _topBar(Agg a, int b0, int b1) {
    final per = [
      for (var b = 0; b < a.n; b++) [for (var f = 0; f < fields.length; f++) a.cnt[f * a.n + b]].reduce(max),
    ];
    final top = max(per.reduce(max), 1);
    final inWin = per.sublist(b0, min(b1, a.n)).fold(0, (x, y) => x + y);
    final t0 = DateTime.fromMillisecondsSinceEpoch(a.start + b0 * a.slot);
    final t1 = DateTime.fromMillisecondsSinceEpoch(min(a.start + b1 * a.slot, a.end));
    final zoomed = _win != const RangeValues(0, 1);
    final edge = TextStyles.meta.copyWith(fontSize: 11);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.load.busy) ...[
            LinearProgressIndicator(
              value: widget.load.progress,
              minHeight: 2,
              color: Palette.black,
              backgroundColor: Palette.line,
            ),
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_stamp(t0.millisecondsSinceEpoch)} – ${sameDay(t0, t1) ? clockTime(t1) : _stamp(t1.millisecondsSinceEpoch)}',
                      style: TextStyles.headline,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text('$inWin readings · ${span(a.slot / 1000)} per point', style: TextStyles.meta),
                  ],
                ),
              ),
              if (zoomed)
                Material(
                  color: Palette.ink5,
                  shape: const StadiumBorder(),
                  child: InkWell(
                    customBorder: const StadiumBorder(),
                    onTap: () => setState(() => _win = const RangeValues(0, 1)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      child: Text('Reset', style: TextStyles.tabActive.copyWith(fontSize: 13)),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TelemetryBrush(
            bars: [for (final c in per) c / top],
            win: _win,
            minSpan: min(1.0, 3 / a.n),
            onChanged: (v) => setState(() => _win = v),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text(_edgeTime(a.start), style: edge),
              Expanded(
                child: Text(zoomed ? '' : 'Drag the edges to zoom', style: edge, textAlign: TextAlign.center),
              ),
              Text(_edgeTime(a.end), style: edge),
            ],
          ),
        ],
      ),
    );
  }

  String _edgeTime(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    return sameDay(t, DateTime.now()) ? clockTime(t) : '${t.day}/${t.month}';
  }

  String _stamp(int ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${daySeparator(t)} ${clockTime(t)}';
  }

  Widget _card(int i, _Chart ch, Agg a, int b0, int b1, double w) {
    final f = ch.f;
    var n = 0, s = 0.0, mn = double.infinity, mx = double.negativeInfinity;
    double? last;
    var onCount = 0, onTotal = 0;
    for (var b = b0; b < b1; b++) {
      final k = f * a.n + b;
      if (a.cnt[k] > 0) {
        n += a.cnt[k];
        s += a.sum[k];
        mn = min(mn, a.mn[k]);
        mx = max(mx, a.mx[k]);
        last = ch.cats != null ? a.last[k] : a.sum[k] / a.cnt[k];
      }
      if (ch.overlay != null) {
        final ok = ch.overlay! * a.n + b;
        onTotal += a.cnt[ok];
        onCount += a.sum[ok].round();
      }
    }
    final collapsed = _collapsed.contains(i);
    final unit = ch.unit.isEmpty ? '' : ' ${ch.unit}';
    String fmt(double v) => ch.cats?[v.round()] ?? v.toStringAsFixed(ch.maxY == null ? 1 : (v.abs() >= 100 ? 0 : 1));
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Palette.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => collapsed ? _collapsed.remove(i) : _collapsed.add(i)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
              child: Row(
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(color: ch.color, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('${ch.title}${ch.unit.isEmpty ? '' : ' · ${ch.unit}'}', style: TextStyles.section),
                  ),
                  if (n > 0) Text(ch.cats != null ? fmt(last!) : 'now ${fmt(last!)}', style: TextStyles.tabActive),
                  Icon(collapsed ? Icons.expand_more : Icons.expand_less, size: 18, color: Palette.ink40),
                ],
              ),
            ),
          ),
          if (!collapsed) ...[
            if (n > 0 && ch.cats == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                child: Row(
                  children: [
                    _chip('MIN', '${fmt(mn)}$unit'),
                    _chip('AVG', '${fmt(s / n)}$unit'),
                    _chip('MAX', '${fmt(mx)}$unit'),
                    if (ch.overlay != null && onTotal > 0)
                      _chip(_overlayName[ch.overlay]!.toUpperCase(), '${(onCount / onTotal * 100).round()}%'),
                  ],
                ),
              ),
            if (n > 0 && ch.cats != null && onTotal >= 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                child: Text(_netSummary(a, f, b0, b1), style: TextStyles.meta),
              ),
            SizedBox(
              height: (w * 0.52).clamp(160, 240),
              child: n == 0
                  ? Center(child: Text('No ${ch.title.toLowerCase()} data', style: TextStyles.meta))
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(4, 4, 12, 8),
                      child: LineChart(_data(ch, a, b0, b1), duration: Duration.zero),
                    ),
            ),
          ],
        ],
      ),
    );
  }

  String _netSummary(Agg a, int f, int b0, int b1) {
    final secs = <int, double>{};
    for (var b = b0; b < b1; b++) {
      final k = f * a.n + b;
      if (a.cnt[k] > 0) secs.update(a.last[k].round(), (v) => v + a.slot / 1000, ifAbsent: () => a.slot / 1000);
    }
    const names = {0: 'none', 1: '2G', 2: '3G', 3: '4G', 4: '5G', 5: 'WiFi'};
    final parts = secs.entries.toList()..sort((x, y) => y.value.compareTo(x.value));
    return parts.take(3).map((e) => '${names[e.key]} ${span(e.value)}').join('  ·  ');
  }

  Widget _chip(String k, String v) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(k, style: TextStyles.tag.copyWith(fontSize: 9), maxLines: 1, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(v, style: TextStyles.tabActive.copyWith(fontSize: 13), maxLines: 1),
        ),
      ],
    ),
  );

  List<FlSpot> _series(Agg a, int f, int b0, int b1, double Function(int) v) => [
    for (var b = b0; b < b1; b++)
      if (a.cnt[f * a.n + b] > 0) FlSpot(a.x(b).toDouble(), v(f * a.n + b)),
  ];

  LineChartBarData _bar(
    List<FlSpot> s,
    Color c, {
    double width = 0,
    bool step = false,
    bool endDot = false,
    bool fill = false,
  }) => LineChartBarData(
    spots: s,
    color: width == 0 ? Colors.transparent : c,
    barWidth: max(width, 0.01),
    isStepLineChart: step,
    isCurved: !step && width > 0,
    curveSmoothness: 0.25,
    preventCurveOverShooting: true,
    dotData: FlDotData(
      show: endDot,
      checkToShowDot: (spot, d) => spot == d.spots.last,
      getDotPainter: (sp, _, bar, i) => FlDotCirclePainter(radius: 4, color: c, strokeWidth: 0),
    ),
    belowBarData: BarAreaData(show: fill, color: c),
  );

  LineChartData _data(_Chart ch, Agg a, int b0, int b1) {
    final f = ch.f;
    final x0 = (a.start + b0 * a.slot).toDouble(), x1 = (a.start + b1 * a.slot).toDouble();
    final step = ch.cats != null;
    final mean = _series(a, f, b0, b1, (k) => step ? a.last[k] : a.sum[k] / a.cnt[k]);
    final lo = _series(a, f, b0, b1, (k) => a.mn[k]);
    final hi = _series(a, f, b0, b1, (k) => a.mx[k]);
    final ov = ch.overlay == null ? null : _series(a, ch.overlay!, b0, b1, (k) => a.mx[k]);
    var dataMax = 1.0;
    for (final s in hi) {
      dataMax = max(dataMax, s.y);
    }
    final maxY = ch.maxY ?? dataMax * 1.2;
    final iv = max((x1 - x0) / 3, 1.0);
    return LineChartData(
      minX: x0,
      maxX: x1,
      minY: ch.minY,
      maxY: maxY,
      clipData: const FlClipData.all(),
      rangeAnnotations: RangeAnnotations(
        horizontalRangeAnnotations: [
          if (ch.zones != null)
            for (final z in ch.zones!)
              HorizontalRangeAnnotation(y1: ch.minY ?? 0, y2: z.$1, color: z.$2.withValues(alpha: 0.06)),
        ],
      ),
      extraLinesData: ExtraLinesData(verticalLines: _days(x0, x1)),
      betweenBarsData: [BetweenBarsData(fromIndex: 1, toIndex: 2, color: ch.color.withValues(alpha: 0.16))],
      gridData: FlGridData(
        drawVerticalLine: false,
        horizontalInterval: step ? 1 : null,
        getDrawingHorizontalLine: (_) => const FlLine(color: Palette.line, strokeWidth: 1),
      ),
      borderData: FlBorderData(show: false),
      titlesData: FlTitlesData(
        topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        leftTitles: AxisTitles(
          sideTitles: SideTitles(
            showTitles: true,
            reservedSize: 40,
            interval: step ? 1 : null,
            getTitlesWidget: (v, m) => v > m.max - 0.01 && !step
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Text(
                      ch.cats?[v.toInt()] ?? v.toStringAsFixed(0),
                      style: _axis,
                      textAlign: TextAlign.right,
                      maxLines: 1,
                    ),
                  ),
          ),
        ),
        bottomTitles: AxisTitles(
          sideTitles: SideTitles(
            showTitles: true,
            reservedSize: 26,
            interval: iv,
            minIncluded: false,
            getTitlesWidget: (v, m) => v != m.max && (m.max - v < iv * 0.6 || v - m.min < iv * 0.4)
                ? const SizedBox.shrink()
                : SideTitleWidget(
                    axisSide: m.axisSide,
                    space: 6,
                    fitInside: SideTitleFitInsideData.fromTitleMeta(m, distanceFromEdge: 0),
                    child: Text(_axisTime(v.toInt(), x1, x1 - x0), style: _axis, maxLines: 1),
                  ),
          ),
        ),
      ),
      lineTouchData: LineTouchData(
        touchTooltipData: LineTouchTooltipData(
          fitInsideHorizontally: true,
          fitInsideVertically: true,
          getTooltipColor: (_) => Palette.black,
          getTooltipItems: (ts) => [for (final t in ts) t.barIndex == 0 ? _tip(ch, a, t.x) : null],
        ),
      ),
      lineBarsData: [
        _bar(mean, ch.color, width: 2.4, step: step, endDot: true),
        _bar(lo, ch.color, step: step),
        _bar(hi, ch.color, step: step),
        if (ov != null)
          _bar(
            ov.map((p) => FlSpot(p.x, p.y * maxY)).toList(),
            Palette.read.withValues(alpha: 0.1),
            step: true,
            fill: true,
          ),
      ],
    );
  }

  String _axisTime(int ms, double end, double spanMs) {
    final fromEnd = end - ms;
    if (fromEnd < 1000) return 'now';
    if (spanMs <= 90 * 60000) return '${span(_round(fromEnd / 1000))} ago';
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    if (spanMs > 5 * 86400000) return '${t.day}/${t.month}';
    return clockTime(t);
  }

  double _round(double s) => s < 90 ? (s / 15).round() * 15 : (s / 60).round() * 60;

  LineTooltipItem _tip(_Chart ch, Agg a, double x) {
    final b = ((x - a.start) ~/ a.slot).clamp(0, a.n - 1);
    final k = ch.f * a.n + b;
    String fmt(double v) => ch.cats?[v.round()] ?? v.toStringAsFixed(1);
    final t = DateTime.fromMillisecondsSinceEpoch(a.start + b * a.slot);
    final ok = ch.overlay == null ? 0 : ch.overlay! * a.n + b;
    final ov = ch.overlay == null || a.cnt[ok] == 0
        ? ''
        : '\n${_overlayName[ch.overlay]}: ${(a.sum[ok] / a.cnt[ok] * 100).round()}% of slot';
    return LineTooltipItem(
      '${daySeparator(t)} ${clockTime(t)} · ${a.cnt[k]} readings\n'
      '${ch.cats != null ? fmt(a.last[k]) : 'avg ${fmt(a.sum[k] / a.cnt[k])} · min ${fmt(a.mn[k])} · max ${fmt(a.mx[k])}'}$ov',
      TextStyles.tag.copyWith(color: Palette.white, fontSize: 11),
    );
  }

  List<VerticalLine> _days(double lo, double hi) {
    final out = <VerticalLine>[];
    final s = DateTime.fromMillisecondsSinceEpoch(lo.toInt());
    for (
      var d = DateTime(s.year, s.month, s.day + 1);
      d.millisecondsSinceEpoch < hi;
      d = DateTime(d.year, d.month, d.day + 1)
    ) {
      if (out.length > 31) break;
      out.add(
        VerticalLine(x: d.millisecondsSinceEpoch.toDouble(), color: Palette.ink30, strokeWidth: 1, dashArray: [3, 4]),
      );
    }
    return out;
  }
}
