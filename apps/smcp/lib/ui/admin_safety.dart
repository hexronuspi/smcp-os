import 'package:material_ui/material_ui.dart';

import '../services.dart';
import 'fields.dart';
import 'pin_gate.dart';
import 'theme.dart';

typedef _Knob = (String key, String title, String help, double min, double max, int steps, String Function(double) fmt);

String _off(double v, String s) => v == 0 ? 'Off' : s;

final _knobs = <_Knob>[
  (
    'fall_g',
    'Free-fall level',
    'Below this force the phone counts as falling. Lower = stricter.',
    0.05,
    0.9,
    17,
    (v) => '${v.toStringAsFixed(2)} g',
  ),
  (
    'fall_ms',
    'Free-fall duration',
    'How long it must fall before a pre-alert is sent.',
    50,
    1000,
    19,
    (v) => '${v.round()} ms · ≈${(490.5 * v * v / 1e6).toStringAsFixed(0)} cm drop',
  ),
  (
    'impact_g',
    'Impact after fall',
    'Force on landing that confirms a fall.',
    1.5,
    16,
    29,
    (v) => '${v.toStringAsFixed(1)} g',
  ),
  (
    'shock_g',
    'Shock without fall',
    'Alert on a hard hit even with no fall. 0 = off.',
    0,
    16,
    32,
    (v) => _off(v, '${v.toStringAsFixed(1)} g'),
  ),
  (
    'spin_rad',
    'Violent rotation',
    'Sustained spin for ~1 s. 0 = off.',
    0,
    40,
    40,
    (v) => _off(v, '${v.round()} rad/s'),
  ),
  (
    'silent_s',
    'Silence alarm',
    'Alert if the phone drops off without being turned off. 0 = off.',
    0,
    600,
    30,
    (v) => _off(v, v < 60 ? '${v.round()} s' : '${(v / 60).toStringAsFixed(v % 60 == 0 ? 0 : 1)} min'),
  ),
  (
    'speed_kmh',
    'Overspeed',
    'Alert when the phone moves faster than this. 0 = off.',
    0,
    250,
    50,
    (v) => _off(v, '${v.round()} km/h'),
  ),
];

class AdminSafety extends StatefulWidget {
  const AdminSafety({super.key, required this.services});
  final Services services;

  @override
  State<AdminSafety> createState() => _AdminSafetyState();
}

class _AdminSafetyState extends State<AdminSafety> {
  Map<String, double>? _v;
  String? _err;
  bool _busy = false, _dirty = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Map<String, double> _parse(Map<String, dynamic> m) => {
    for (final k in _knobs) k.$1: (m[k.$1] as num?)?.toDouble() ?? k.$4,
  };

  Future<void> _load() async {
    try {
      final m = await widget.services.api!.safety();
      if (mounted) {
        setState(() {
          _v = _parse(m);
          _err = null;
          _dirty = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _err = '$e');
    }
  }

  Future<void> _save() async {
    if (!await requirePin(context, widget.services, subtitle: 'Confirm safety thresholds') || !mounted) return;
    setState(() => _busy = true);
    try {
      final m = await widget.services.api!.setSafety(_v!);
      if (mounted) {
        setState(() {
          _v = _parse(m);
          _dirty = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saved · pushed to connected phones')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Save failed: $e')));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final v = _v;
    if (v == null) {
      return Center(
        child: _err == null
            ? const CircularProgressIndicator(color: Palette.black)
            : Text(_err!, style: TextStyles.meta),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Text(
            'Emergency alert thresholds for every guard phone. Changes apply instantly to phones that are online.',
            style: TextStyles.body,
          ),
          const SizedBox(height: 12),
          for (final k in _knobs) _row(k, v[k.$1]!.clamp(k.$4, k.$5)),
          const SizedBox(height: 8),
          BlackButton(label: 'Save', busy: _busy, onTap: _dirty ? _save : null),
        ],
      ),
    );
  }

  Widget _row(_Knob k, double x) => Container(
    margin: const EdgeInsets.only(bottom: 10),
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: Palette.line),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: Text(k.$2, style: TextStyles.headline)),
            const SizedBox(width: 12),
            Text(k.$7(x), style: TextStyles.tabActive),
          ],
        ),
        const SizedBox(height: 2),
        Text(k.$3, style: TextStyles.meta),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: Palette.black,
            inactiveTrackColor: Palette.line,
            thumbColor: Palette.black,
            overlayShape: SliderComponentShape.noOverlay,
            tickMarkShape: SliderTickMarkShape.noTickMark,
            trackHeight: 3,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Slider(
              value: x,
              min: k.$4,
              max: k.$5,
              divisions: k.$6,
              onChanged: (n) => setState(() {
                _v![k.$1] = double.parse(n.toStringAsFixed(2));
                _dirty = true;
              }),
            ),
          ),
        ),
      ],
    ),
  );
}
