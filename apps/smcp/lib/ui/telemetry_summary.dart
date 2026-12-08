import 'package:material_ui/material_ui.dart';

import 'format.dart';
import 'telemetry_model.dart';
import 'theme.dart';

const _red = Color(0xFFE5484D);
const _quality = ['No signal', 'Poor', 'Fair', 'Good', 'Great'];
const _ringer = {0: 'Silent', 1: 'Vibrate', 2: 'Ringer on'};
const _acts = {'still': 'Still', 'walk': 'Walking', 'run': 'Running', 'bike': 'Cycling', 'veh': 'In vehicle'};
const _calls = {1: 'Ringing', 2: 'In call'};
const _dirs = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
const _cellKeys = {
  'L': ['ci', 'pci', 'tac', 'ch', 'bd', 'bw', 'rsrp', 'rsrq', 'snr', 'rssi', 'cqi', 'ta'],
  'N': ['ci', 'pci', 'tac', 'ch', 'rsrp', 'rsrq', 'sinr', 'crsrp'],
  'G': ['lac', 'ci', 'ch', 'bsic', 'rssi', 'ta'],
  'W': ['lac', 'ci', 'psc', 'ch', 'rscp', 'ecno'],
};
const _cellType = {'L': '4G LTE', 'N': '5G NR', 'G': '2G GSM', 'W': '3G WCDMA'};

String _mccmnc(Object? v) => v is String && v.length >= 5 ? '${v.substring(0, 3)}-${v.substring(3)}' : '–';

void _showCells(BuildContext context, List cells) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  backgroundColor: Palette.white,
  builder: (_) => DraggableScrollableSheet(
    expand: false,
    initialChildSize: 0.6,
    builder: (_, ctl) => ListView.builder(
      controller: ctl,
      padding: const EdgeInsets.all(16),
      itemCount: cells.length,
      itemBuilder: (_, i) {
        final c = cells[i] as Map;
        final t = '${c['t']}';
        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: c['r'] == 1 ? Palette.ink5 : null,
            border: Border.all(color: Palette.line),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${_cellType[t] ?? t}${c['r'] == 1 ? ' · serving' : ''} · ${_mccmnc(c['op'])}',
                style: TextStyles.tabActive,
              ),
              const SizedBox(height: 4),
              Text(
                [
                  for (final k in _cellKeys[t] ?? const <String>[])
                    if (c[k] != null)
                      '${k.toUpperCase()} ${c[k]}${k == 'ta' ? ' (≈${((c[k] as num) * (t == 'G' ? 550 : 78)).round()} m)' : ''}',
                ].join('  ·  '),
                style: TextStyles.meta,
              ),
            ],
          ),
        );
      },
    ),
  ),
);

class TelemetrySummary extends StatelessWidget {
  const TelemetrySummary({super.key, required this.load});
  final TelemetryLoad load;

  @override
  Widget build(BuildContext context) {
    final a = load.agg, l = a?.latest;
    final at = l == null ? null : DateTime.fromMillisecondsSinceEpoch(a!.latestAt);
    final ago = at == null ? 0 : DateTime.now().difference(at).inSeconds;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: at != null && ago < 300 ? Palette.online : Palette.ink30,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  at == null
                      ? 'No recent reading'
                      : '${daySeparator(at)} ${clockTime(at)} · ${ago < 60 ? 'just now' : '${span(ago)} ago'}',
                  style: TextStyles.tabActive,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text('${a?.samples ?? 0} readings', style: TextStyles.meta),
            ],
          ),
          if (load.busy) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: load.progress,
              minHeight: 2,
              color: Palette.black,
              backgroundColor: Palette.line,
            ),
          ],
          if (load.error != null) ...[
            const SizedBox(height: 8),
            Text('Could not load: ${load.error}', style: TextStyles.meta),
          ],
          if (l == null && !load.busy) ...[
            const SizedBox(height: 8),
            Text('No telemetry in this range.', style: TextStyles.body),
          ],
          if (l != null) ...[
            ..._warnings(l),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (_, c) {
                final cols = c.maxWidth >= 520 ? 4 : 3;
                final w = (c.maxWidth - (cols - 1) * 8) / cols;
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [for (final x in _cells(context, l, a!)) SizedBox(width: w, child: x)],
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _cells(BuildContext context, Map<String, dynamic> l, Agg a) {
    num? n(String k) => l[k] is num ? l[k] as num : null;
    final bat = n('bat'), dbm = n('dbm'), lvl = n('lvl'), spd = n('spd'), temp = n('temp'), volt = n('volt');
    final net = l['net'] as String?;
    final src = l['src'] is String && l['src'] != 'none' ? ' · ${(l['src'] as String).toUpperCase()}' : '';
    final top = a.peak(6), hdg = n('az') ?? n('hdg'), flr = n('flr'), cells = a.cells.$2;
    return [
      if (bat != null)
        _Cell(
          l['chg'] == true ? Icons.battery_charging_full : Icons.battery_std,
          'Battery',
          '$bat%',
          l['chg'] == true ? 'Charging$src' : 'On battery',
          warn: bat <= 20,
        ),
      if (net != null)
        _Cell(
          net == 'wifi' ? Icons.wifi : Icons.signal_cellular_alt,
          'Network',
          net == 'mobile'
              ? '${l['gen'] ?? 'Mobile'}'
              : net == 'wifi'
              ? 'Wi-Fi'
              : net == 'none'
              ? 'Offline'
              : net,
          net == 'wifi'
              ? '${l['wifi'] ?? ''} ${l['bss'] ?? ''}'
              : '${l['op'] ?? ''}${l['roam'] == 1 ? ' · roaming' : ''}',
          warn: net == 'none',
        ),
      if (dbm != null && dbm != 0)
        _Cell(
          Icons.network_cell,
          'Signal',
          '$dbm dBm',
          lvl == null ? '' : _quality[lvl.clamp(0, 4).toInt()],
          warn: dbm <= -105,
        ),
      if (l['smcc'] != null)
        _Cell(
          Icons.sim_card_outlined,
          'SIM · network',
          _mccmnc(l['smcc']),
          '${'${l['sco'] ?? ''}'.toUpperCase()} · ${l['carrn'] ?? ''} #${l['carr'] ?? '?'} · net ${_mccmnc(l['nmcc'])}',
        ),
      if (cells != null)
        _Cell(
          Icons.cell_tower,
          'Cell towers',
          '${cells.length} visible',
          'Tap for details',
          onTap: () => _showCells(context, cells),
        ),
      _Cell(
        l['md'] == 's'
            ? Icons.bedtime_outlined
            : l['mov'] == true
            ? Icons.directions_walk
            : Icons.accessibility_new,
        'Motion',
        _acts[l['act']] ?? (l['mov'] == true ? 'Moving' : 'Still'),
        l['md'] == 's' ? 'Idle · low-power mode' : 'Active mode',
      ),
      if (spd != null && spd >= 0 && l['md'] != 's')
        _Cell(
          Icons.speed,
          'Speed',
          '${(spd * 3.6).toStringAsFixed(0)} km/h',
          top.isFinite ? 'Max ${top.toStringAsFixed(0)} km/h' : '',
        ),
      if (hdg != null)
        _Cell(Icons.explore_outlined, 'Heading', _dirs[((hdg % 360) / 45).round() % 8], '${hdg.round()}°'),
      if (flr != null)
        _Cell(
          Icons.stairs_outlined,
          'Floor',
          flr <= 0 ? (flr == 0 ? 'Ground' : 'Below ground') : 'Floor $flr',
          '${n('hft')?.toStringAsFixed(0) ?? 0} ft vs arrival',
        ),
      if (n('pkt') != null)
        _Cell(
          Icons.back_hand_outlined,
          'Carried',
          n('pkt') == 1 ? 'In pocket / bag' : 'Out / in hand',
          n('lux') == null ? '' : '${n('lux')!.round()} lux',
        ),
      if (n('dwell') != null)
        _Cell(Icons.place_outlined, 'Here for', span(n('dwell')!), n('acc') == null ? '' : '±${n('acc')!.round()} m'),
      if (temp != null)
        _Cell(
          Icons.thermostat,
          'Battery temp',
          '${temp.toStringAsFixed(1)}°C',
          [
            if (volt != null && volt > 0) '${(volt / 1000).toStringAsFixed(2)} V',
            if (l['health'] is String) '${l['health']}',
          ].join(' · '),
          warn: temp >= 45,
        ),
      if (n('scr') != null) _Cell(Icons.smartphone, 'Screen', n('scr') == 1 ? 'On' : 'Off', _ringer[n('ring')] ?? ''),
      if (n('unl') != null) _Cell(Icons.lock_open, 'Today', '${n('unl')} unlocks', 'Screen on ${span(n('sot') ?? 0)}'),
      if (n('rtt') != null)
        _Cell(Icons.timer_outlined, 'Server latency', '${n('rtt')} ms', 'Last upload', warn: n('rtt')! > 3000),
    ];
  }

  List<Widget> _warnings(Map<String, dynamic> l) {
    final w = [
      if (l['locoff'] == true) 'Location turned off',
      if (l['locperm'] == false) 'Location permission revoked',
      if (l['mock'] == true) 'Fake GPS',
      if (l['air'] == 1) 'Airplane mode',
      if (l['sim'] == 0 || l['sim'] == 'absent') 'No SIM',
      if (l['svc'] == 1) 'No service',
      if (l['svc'] == 2) 'Emergency calls only',
      if (_calls[l['call']] != null) _calls[l['call']]!,
    ];
    if (w.isEmpty) return const [];
    return [
      const SizedBox(height: 10),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final t in w)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(color: const Color(0x14E5484D), borderRadius: BorderRadius.circular(999)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.warning_amber_rounded, size: 13, color: _red),
                  const SizedBox(width: 5),
                  Text(t, style: TextStyles.meta.copyWith(color: _red)),
                ],
              ),
            ),
        ],
      ),
    ];
  }
}

class _Cell extends StatelessWidget {
  const _Cell(this.icon, this.label, this.value, this.sub, {this.warn = false, this.onTap});
  final IconData icon;
  final String label, value, sub;
  final bool warn;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(onTap: onTap, child: _box());

  Widget _box() => Container(
    padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
    decoration: BoxDecoration(
      color: warn ? const Color(0x0FE5484D) : Palette.ink5,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 13, color: warn ? _red : Palette.ink40),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                label.toUpperCase(),
                style: TextStyles.tag.copyWith(fontSize: 9),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            maxLines: 1,
            style: TextStyles.tabActive.copyWith(
              fontSize: 16,
              fontWeight: FontWeight.w500,
              color: warn ? _red : Palette.black,
            ),
          ),
        ),
        Text(
          sub.isEmpty ? ' ' : sub,
          style: TextStyles.meta.copyWith(fontSize: 11),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    ),
  );
}
