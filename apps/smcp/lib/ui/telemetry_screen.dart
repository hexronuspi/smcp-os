import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core_storage/telemetry_store.dart';
import '../services.dart';
import 'fields.dart';
import 'pin_gate.dart';
import 'telemetry_graphs.dart';
import 'telemetry_location.dart';
import 'telemetry_summary.dart';
import 'telemetry_model.dart';
import 'theme.dart';

const _ranges = [
  ('15M', Duration(minutes: 15)),
  ('1H', Duration(hours: 1)),
  ('1D', Duration(days: 1)),
  ('7D', Duration(days: 7)),
  ('1M', Duration(days: 30)),
  ('Custom', Duration.zero),
];
const _secure = MethodChannel('smcp/keystore');

Future<void> secureScreen(bool on) async {
  try {
    await _secure.invokeMethod('secure', on);
  } catch (_) {}
}

class TelemetryScreen extends StatefulWidget {
  const TelemetryScreen({super.key, required this.services, required this.userId, required this.title});
  final Services services;
  final String userId;
  final String title;

  @override
  State<TelemetryScreen> createState() => _TelemetryScreenState();
}

class _TelemetryScreenState extends State<TelemetryScreen> {
  late final _load = TelemetryLoad(widget.services, widget.userId);
  int _range = 0;
  DateTimeRange? _custom;
  double? _export;
  Timer? _live;

  @override
  void initState() {
    super.initState();
    secureScreen(true);
    _reload();
    _live = Timer.periodic(const Duration(seconds: 30), (_) => _tick());
  }

  @override
  void dispose() {
    secureScreen(false);
    _live?.cancel();
    _load.dispose();
    super.dispose();
  }

  (int, int) get _window {
    if (_range == 5 && _custom != null) {
      return (_custom!.start.millisecondsSinceEpoch, _custom!.end.millisecondsSinceEpoch);
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    return (now - _ranges[_range].$2.inMilliseconds, now);
  }

  void _reload() {
    final (a, b) = _window;
    _load.load(a, b);
  }

  Future<void> _tick() async {
    if (_range == 5 || _load.busy) return;
    if (await _load.refresh() && _ranges[_range].$2 <= const Duration(days: 1)) _reload();
  }

  Future<void> _setRange(int i) async {
    if (i == 5) {
      final now = DateTime.now();
      final r = await showDateRangePicker(
        context: context,
        firstDate: now.subtract(const Duration(days: 365)),
        lastDate: now,
        initialDateRange: _custom ?? DateTimeRange(start: now.subtract(const Duration(days: 2)), end: now),
      );
      if (r == null) return;
      final end = DateTime(r.end.year, r.end.month, r.end.day, 23, 59, 59);
      _custom = DateTimeRange(start: r.start, end: end.isAfter(now) ? now : end);
    }
    setState(() => _range = i);
    _reload();
  }

  void _open(Widget w) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => w));

  Future<void> _gated(String why, Future<void> Function() then) async {
    if (await requirePin(context, widget.services, subtitle: why) && mounted) await then();
  }

  String get _label => _range == 5 && _custom != null
      ? '${_custom!.start.day}/${_custom!.start.month}–${_custom!.end.day}/${_custom!.end.month}'
      : _ranges[_range].$1;

  Future<void> _csv() async {
    final (a, b) = _window;
    setState(() => _export = 0);
    try {
      await exportCsv(
        widget.services,
        widget.userId,
        a,
        b,
        '${widget.title}_telemetry_${_label.replaceAll('/', '-')}.csv',
        telemetryColumns,
        (p) => mounted ? setState(() => _export = p) : null,
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Export failed: $e')));
    }
    if (mounted) setState(() => _export = null);
  }

  Future<void> _clear() async {
    final all = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Clear cached telemetry', style: TextStyles.headline),
        content: Text(
          'Removes downloaded copies from this phone only. Server data stays and re-downloads when needed.',
          style: TextStyles.body,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text('Cancel', style: TextStyles.tab),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: Text(widget.title, style: TextStyles.tabActive),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text('All guards', style: TextStyles.tabActive),
          ),
        ],
      ),
    );
    if (all == null || !mounted) return;
    await _gated('Confirm clearing cache', () async {
      _load.cancel();
      await widget.services.telemetry.clearCache(all ? null : widget.userId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Cache cleared')));
      _reload();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Palette.white,
      appBar: AppBar(
        backgroundColor: Palette.white,
        elevation: 0,
        iconTheme: const IconThemeData(color: Palette.black),
        shape: const Border(bottom: BorderSide(color: Palette.line)),
        titleSpacing: 0,
        title: Text(
          'Telemetry · ${widget.title}',
          style: TextStyles.headline,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: RefreshIndicator(
        onRefresh: () async => _reload(),
        child: LayoutBuilder(
          builder: (_, c) {
            final cols = c.maxWidth >= 900
                ? 3
                : c.maxWidth >= Layout.sm
                ? 2
                : 1;
            final w = (c.maxWidth - 32 - (cols - 1) * 12) / cols;
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SegmentedTabs(labels: [for (final r in _ranges) r.$1], selected: _range, onChanged: _setRange),
                const SizedBox(height: 12),
                ListenableBuilder(
                  listenable: _load,
                  builder: (_, _) => TelemetrySummary(load: _load),
                ),
                const SizedBox(height: 16),
                ListenableBuilder(
                  listenable: _load,
                  builder: (_, _) => Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [for (final t in _tiles()) SizedBox(width: w, child: t)],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  List<Widget> _tiles() {
    final s = widget.services;
    return [
      _tile(
        Icons.show_chart,
        'Graphs',
        'Battery, signal, network, movement, speed',
        () => _open(TelemetryGraphs(load: _load)),
      ),
      _tile(Icons.place_outlined, 'Location log', 'Stays, table & JSON · PIN', () {
        final (a, b) = _window;
        _gated(
          'Unlock location log',
          () async => _open(TelemetryLocation(services: s, user: widget.userId, name: widget.title, start: a, end: b)),
        );
      }),
      _tile(
        Icons.download_outlined,
        _export == null ? 'Export CSV' : 'Exporting ${(_export! * 100).toStringAsFixed(0)}%',
        'Exact raw readings, $_label · PIN',
        _export != null || _load.busy ? null : () => _gated('Confirm CSV export', _csv),
      ),
      _tile(Icons.delete_sweep_outlined, 'Clear cached telemetry', 'This phone only · PIN', _clear),
    ];
  }

  Widget _tile(IconData i, String title, String sub, VoidCallback? onTap) => Material(
    color: Palette.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: const BorderSide(color: Palette.line),
    ),
    clipBehavior: Clip.antiAlias,
    child: ListTile(
      onTap: onTap,
      enabled: onTap != null,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      leading: Icon(i, color: Palette.black),
      title: Text(title, style: TextStyles.tabActive),
      subtitle: Text(sub, style: TextStyles.meta, maxLines: 2),
      trailing: const Icon(Icons.chevron_right, color: Palette.ink30),
    ),
  );
}
