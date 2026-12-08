import 'dart:collection';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../services.dart';
import 'fields.dart';
import 'format.dart';
import 'telemetry_model.dart';
import 'theme.dart';

const _keys = ['t', 'lat', 'lon', 'acc', 'alt', 'spd', 'hdg', 'dwell', 'dbm', 'flr', 'svc', 'ev'];
final _w = _keys.length;
const _keep = 2000;

Float64List locChunk(List<Map<String, dynamic>?> maps, int _) {
  final out = <double>[];
  for (final m in maps) {
    if (m == null || m['lat'] is! num || m['t'] is! String) continue;
    out.add(DateTime.parse(m['t'] as String).millisecondsSinceEpoch.toDouble());
    for (final k in _keys.skip(1)) {
      out.add(k == 'ev' ? (m['evt'] == 'Harsh driving' ? 1 : double.nan) : m[k] is num ? (m[k] as num).toDouble() : double.nan);
    }
  }
  return Float64List.fromList(out);
}

class _Stay {
  final Float64List first;
  Float64List last;
  _Stay(this.first) : last = first;
  int get secs => max(last[7].isNaN ? 0 : last[7].toInt(), (last[0] - first[0]) ~/ 1000);
}

const _cols = [
  ('Time', 130.0), ('Lat', 100.0), ('Lon', 100.0), ('±m', 56.0), ('km/h', 60.0), ('Hdg', 52.0), ('Alt m', 64.0),
  ('Stayed', 80.0), ('dBm', 60.0), ('Floor', 56.0),
];

double _meters(Float64List a, Float64List b) {
  const r = 6371000.0, d = pi / 180;
  final x = sin((b[1] - a[1]) * d / 2), y = sin((b[2] - a[2]) * d / 2);
  return 2 * r * asin(sqrt(x * x + cos(a[1] * d) * cos(b[1] * d) * y * y));
}

class TelemetryLocation extends StatefulWidget {
  const TelemetryLocation(
      {super.key, required this.services, required this.user, required this.name, required this.start, required this.end});
  final Services services;
  final String user, name;
  final int start, end;

  @override
  State<TelemetryLocation> createState() => _TelemetryLocationState();
}

class _TelemetryLocationState extends State<TelemetryLocation> {
  int _tab = 0;
  double _progress = 0;
  bool _loading = true;
  double? _export;
  int _total = 0, _harsh = 0;
  double _dist = 0;
  Float64List? _prev;
  final _rows = ListQueue<Float64List>();
  final _dead = ListQueue<Float64List>();
  final _stays = <_Stay>[];

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Future<void> _scan() async {
    await scanRange<Float64List, int>(widget.services, widget.user, widget.start, widget.end, 0, locChunk, (out, pr) {
      if (!mounted) return false;
      for (var i = 0; i + _w <= out.length; i += _w) {
        final r = Float64List.sublistView(out, i, i + _w);
        _total++;
        if (r[11] == 1) _harsh++;
        if ((r[8] <= -110 && r[8] != 0) || r[10] == 1 || r[10] == 2) {
          _dead.addFirst(r);
          if (_dead.length > _keep) _dead.removeLast();
        }
        if (r[3] <= 50) {
          final m = _prev == null ? 0.0 : _meters(_prev!, r);
          if (_prev == null || m > 5) {
            _dist += m;
            _prev = r;
          }
        }
        _rows.addFirst(r);
        if (_rows.length > _keep) _rows.removeLast();
        final prev = _stays.isEmpty ? null : _stays.last.last[7];
        if (prev == null || (!r[7].isNaN && !prev.isNaN && r[7] < prev)) {
          _stays.add(_Stay(r));
        } else {
          _stays.last.last = r;
        }
      }
      setState(() => _progress = pr);
      return true;
    });
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _csv() async {
    setState(() => _export = 0);
    try {
      await exportCsv(widget.services, widget.user, widget.start, widget.end, '${widget.name}_location.csv',
          ['t', ...locationColumns], (p) => mounted ? setState(() => _export = p) : null);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Export failed: $e')));
    }
    if (mounted) setState(() => _export = null);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Palette.white,
        appBar: AppBar(
          backgroundColor: Palette.white,
          elevation: 0,
          iconTheme: const IconThemeData(color: Palette.black),
          shape: const Border(bottom: BorderSide(color: Palette.line)),
          title: Text('Location log', style: TextStyles.headline),
        ),
        body: Column(children: [
          if (_loading) LinearProgressIndicator(value: _progress, color: Palette.black, backgroundColor: Palette.line),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: SegmentedTabs(labels: const ['Stays', 'Table', 'Dead zones', 'JSON'], selected: _tab, onChanged: (i) => setState(() => _tab = i)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
                '${_loading ? 'Processing ${(_progress * 100).toStringAsFixed(0)}% · ' : ''}$_total points · ${_stays.length} stays'
                ' · ${(_dist / 1000).toStringAsFixed(2)} km travelled${_harsh > 0 ? ' · $_harsh harsh driving' : ''}'
                '${_total > _keep && _tab > 0 ? ' · newest $_keep shown, CSV has all' : ''}',
                style: TextStyles.meta),
          ),
          Expanded(
            child: _total == 0
                ? Center(child: Text(_loading ? 'Loading…' : 'No location in this range', style: TextStyles.body))
                : [_stayList, () => _table(_rows), () => _table(_dead), _json][_tab](),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: BlackButton(
                  label: _export == null ? 'Download CSV (all $_total rows)' : 'Exporting ${(_export! * 100).toStringAsFixed(0)}%',
                  busy: _export != null,
                  onTap: _total == 0 || _loading ? null : _csv),
            ),
          ),
        ]),
      );

  String _when(double ms) {
    final t = DateTime.fromMillisecondsSinceEpoch(ms.toInt());
    return '${daySeparator(t)} ${clockTime(t)}';
  }

  Widget _stayList() => ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: _stays.length,
        separatorBuilder: (_, _) => const Divider(height: 1, color: Palette.line),
        itemBuilder: (_, i) {
          final s = _stays[_stays.length - 1 - i];
          return ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(s.secs >= 300 ? Icons.place : Icons.directions_walk, color: Palette.black),
            title: Text('${s.first[1].toStringAsFixed(5)}, ${s.first[2].toStringAsFixed(5)}', style: TextStyles.tabActive),
            subtitle: Text(
                '${_when(s.first[0])} → ${clockTime(DateTime.fromMillisecondsSinceEpoch(s.last[0].toInt()))}  ·  ±${s.first[3].isNaN ? '?' : s.first[3].round()} m',
                style: TextStyles.meta),
            trailing: Text('Stayed ${span(s.secs)}${s.last[9].isNaN || s.last[9] == 0 ? '' : '\nFloor ${s.last[9].toInt()}'}',
                textAlign: TextAlign.end, style: TextStyles.section.copyWith(color: Palette.black)),
          );
        },
      );

  String _v(double v, int dp, [double mul = 1]) => v.isNaN ? '–' : (v * mul).toStringAsFixed(dp);

  Widget _row(List<String> cells, {bool head = false}) => Container(
        height: 36,
        decoration: BoxDecoration(color: head ? Palette.ink5 : null, border: const Border(bottom: BorderSide(color: Palette.line))),
        child: Row(children: [
          for (var i = 0; i < cells.length; i++)
            SizedBox(
                width: _cols[i].$2,
                child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(cells[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: head ? TextStyles.section : TextStyles.tag.copyWith(fontSize: 12, color: Palette.black)))),
        ]),
      );

  Widget _table(ListQueue<Float64List> src) {
    final w = _cols.fold<double>(0, (a, c) => a + c.$2);
    final rows = src.toList(growable: false);
    if (rows.isEmpty) return Center(child: Text('No weak-signal points in this range', style: TextStyles.body));
    return LayoutBuilder(
      builder: (_, c) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: max(w, c.maxWidth),
          child: Column(children: [
            _row([for (final c in _cols) c.$1], head: true),
            Expanded(
              child: ListView.builder(
                itemCount: rows.length,
                itemExtent: 36,
                itemBuilder: (_, i) {
                  final r = rows[i];
                  return _row([
                    _when(r[0]), _v(r[1], 6), _v(r[2], 6), _v(r[3], 0), _v(r[5], 1, 3.6),
                    _v(r[6], 0), _v(r[4], 0), r[7].isNaN ? '–' : span(r[7]), r[10] == 1 ? 'No svc' : _v(r[8], 0), _v(r[9], 0),
                  ]);
                },
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _json() {
    final rows = _rows.toList(growable: false);
    const enc = JsonEncoder.withIndent('  ');
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      itemCount: rows.length,
      itemBuilder: (_, i) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: Palette.ink5, borderRadius: BorderRadius.circular(12)),
        child: SelectableText(
            enc.convert({
              't': DateTime.fromMillisecondsSinceEpoch(rows[i][0].toInt(), isUtc: true).toIso8601String(),
              for (var k = 1; k < _keys.length; k++) _keys[k]: rows[i][k].isNaN ? null : rows[i][k],
            }),
            style: TextStyles.tag.copyWith(fontSize: 12, height: 1.5, color: Palette.black)),
      ),
    );
  }
}
