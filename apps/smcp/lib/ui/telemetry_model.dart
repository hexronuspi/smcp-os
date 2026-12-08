import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core_storage/telemetry_store.dart';
import '../services.dart';

const fields = ['bat', 'chg', 'net', 'dbm', 'mov', 'ax', 'spd', 'gx', 'mg'];
const telemetryColumns = [
  't', 'evt', 'bat', 'chg', 'src', 'temp', 'volt', 'health', 'net', 'gen', 'dbm', 'lvl',
  'cell', 'op', 'roam', 'sim', 'air', 'bt', 'ring', 'store', 'wifi', 'wrssi',
  'mov', 'ax', 'av', 'gx', 'mg', 'scr', 'up', 'steps', 'mock', 'locoff', 'locperm',
  'lat', 'lon', 'acc', 'alt', 'spd', 'hdg', 'dwell', 'md', 'act', 'az', 'prs', 'balt', 'hft', 'flr', 'pkt', 'lux',
  'unl', 'sot', 'bss', 'rtt', 'fix', 'svc', 'call', 'smcc', 'sco', 'carr', 'carrn', 'nmcc', 'nco', 'cells',
];
const locationColumns = ['lat', 'lon', 'acc', 'alt', 'spd', 'hdg', 'dwell'];
const _gens = {'2G': 1.0, '3G': 2.0, '4G': 3.0, '5G': 4.0};
const _chunk = 1000;

double _num(Object? v) => v is num ? v.toDouble() : double.nan;

Float64List extractRow(Map<String, dynamic> d) {
  final dbm = _num(d['dbm']), spd = _num(d['spd']);
  return Float64List.fromList([
    _num(d['bat']),
    d['chg'] is bool ? (d['chg'] == true ? 1 : 0) : double.nan,
    switch (d['net']) { 'wifi' => 5, 'none' => 0, 'mobile' => _gens['${d['gen']}'.split(' ').first] ?? 3, _ => double.nan },
    dbm == 0 ? double.nan : dbm,
    d['mov'] is bool ? (d['mov'] == true ? 1 : 0) : double.nan,
    _num(d['ax']),
    spd >= 0 ? spd * 3.6 : double.nan,
    _num(d['gx']),
    _num(d['mg']),
  ]);
}

(Float64List, Map<String, dynamic>?, (int, List?)) _extract(List<Map<String, dynamic>?> maps, Int64List ats) {
  final out = Float64List(maps.length * fields.length)..fillRange(0, maps.length * fields.length, double.nan);
  Map<String, dynamic>? latest;
  (int, List?) cells = (-1, null);
  var best = -1;
  for (var i = 0; i < maps.length; i++) {
    final m = maps[i];
    if (m == null) continue;
    out.setAll(i * fields.length, extractRow(m));
    if (ats[i] > best && m['evt'] == null) {
      best = ats[i];
      latest = m;
    }
    if (m['cells'] is List && ats[i] > cells.$1) cells = (ats[i], m['cells'] as List);
  }
  return (out, latest, cells);
}

int slotFor(int spanMs) {
  const m = 60000;
  if (spanMs <= 15 * m) return 5000;
  if (spanMs <= 60 * m) return m;
  if (spanMs <= 1440 * m) return 10 * m;
  if (spanMs <= 7 * 1440 * m) return 60 * m;
  if (spanMs <= 31 * 1440 * m) return 180 * m;
  return max(5000, spanMs ~/ 240);
}

class Agg {
  final int start, end, slot, n;
  late final Float64List mn, mx, sum, last;
  late final Int32List cnt;
  late final Int64List lastAt;
  Map<String, dynamic>? latest;
  int latestAt = -1, samples = 0;
  (int, List?) cells = (-1, null);

  double peak(int f) {
    var m = double.negativeInfinity;
    for (var b = 0; b < n; b++) {
      m = max(m, mx[f * n + b]);
    }
    return m;
  }

  Agg(this.start, this.end) : slot = slotFor(end - start), n = max(1, ((end - start) / slotFor(end - start)).ceil()) {
    final k = n * fields.length;
    mn = Float64List(k)..fillRange(0, k, double.infinity);
    mx = Float64List(k)..fillRange(0, k, double.negativeInfinity);
    sum = Float64List(k);
    last = Float64List(k);
    cnt = Int32List(k);
    lastAt = Int64List(k);
  }

  void add(Int64List ats, Float64List vals, Map<String, dynamic>? top, [(int, List?) c = (-1, null)]) {
    if (c.$1 > cells.$1) cells = c;
    for (var i = 0; i < ats.length; i++) {
      final at = ats[i];
      if (at < start || at > end) continue;
      samples++;
      final b = min((at - start) ~/ slot, n - 1);
      for (var f = 0; f < fields.length; f++) {
        final v = vals[i * fields.length + f];
        if (v.isNaN) continue;
        final k = f * n + b;
        if (v < mn[k]) mn[k] = v;
        if (v > mx[k]) mx[k] = v;
        sum[k] += v;
        cnt[k]++;
        if (at >= lastAt[k]) {
          lastAt[k] = at;
          last[k] = v;
        }
      }
      if (at > latestAt && top != null) {
        latestAt = at;
        latest = top;
      }
    }
  }

  int x(int b) => start + b * slot + slot ~/ 2;
}

class TelemetryLoad extends ChangeNotifier {
  final Services s;
  final String user;
  TelemetryLoad(this.s, this.user);

  Agg? agg;
  double progress = 0;
  String? error;
  bool busy = false;
  int _gen = 0;

  void cancel() => _gen++;

  Future<void> _fold(int gen, List<CacheRow> rows, Agg a) async {
    if (rows.isEmpty) return;
    final ats = Int64List.fromList([for (final r in rows) r.at]);
    final (vals, top, cells) = await s.crypto.openIsolated([for (final r in rows) r.blob], s.vault.identity.box, ats, _extract);
    if (gen == _gen) a.add(ats, vals, top, cells);
  }

  Future<void> load(int start, int end) async {
    final gen = ++_gen;
    final a = agg = Agg(start, end);
    busy = true;
    progress = 0;
    error = null;
    notifyListeners();
    final span = max(1, end - start);
    void tick(double done) {
      if (gen != _gen) return;
      progress = done.clamp(0, 1);
      notifyListeners();
    }

    try {
      var cover = await s.telemetry.cover(user);
      var maxId = cover?.$2 ?? 0;
      var from = cover?.$1 ?? DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch;
      final seen = <int>{};
      if (cover != null) {
        final lo = max(start, from);
        var after = (lo - 1, 0);
        while (gen == _gen) {
          final rows = await s.telemetry.readCache(user, lo, end, after, _chunk);
          await _fold(gen, rows, a);
          if (rows.length < _chunk) break;
          after = (rows.last.at, rows.last.id);
          tick((rows.last.at - lo) / span);
        }
        tick((end - lo) / span);
        maxId = await _delta(gen, a, maxId, seen);
      }
      while (gen == _gen && from > start) {
        final page = await s.api!.adminTelemetry(user,
            since: DateTime.fromMillisecondsSinceEpoch(start), before: DateTime.fromMillisecondsSinceEpoch(from), limit: _chunk);
        final rows = _rows(page);
        if (rows.isEmpty) break;
        await s.telemetry.putCache(user, rows);
        await _fold(gen, [for (final r in rows) if (!seen.contains(r.id)) r], a);
        maxId = rows.fold(maxId, (m, r) => max(m, r.id));
        from = rows.last.at;
        await s.telemetry.setCover(user, from, maxId);
        tick((end - max(start, from)) / span);
        if (rows.length < _chunk) break;
      }
      if (gen == _gen) {
        from = min(from, start);
        await s.telemetry.setCover(user, from, maxId);
        tick(1);
      }
    } catch (e) {
      if (gen == _gen) error = '$e';
    }
    if (gen == _gen) {
      busy = false;
      notifyListeners();
    }
  }

  Future<int> _delta(int gen, Agg a, int maxId, [Set<int>? seen]) async {
    while (gen == _gen) {
      final rows = _rows(await s.api!.adminTelemetry(user, afterId: maxId, limit: _chunk));
      if (rows.isEmpty) break;
      await s.telemetry.putCache(user, rows);
      await _fold(gen, rows, a);
      seen?.addAll(rows.map((r) => r.id));
      maxId = rows.fold(maxId, (m, r) => max(m, r.id));
      final c = await s.telemetry.cover(user);
      await s.telemetry.setCover(user, c?.$1 ?? rows.first.at, maxId);
      if (rows.length < _chunk) break;
    }
    return maxId;
  }

  Future<bool> refresh() async {
    final c = await s.telemetry.cover(user);
    if (c == null || busy || agg == null) return false;
    final before = agg!.samples;
    await _delta(_gen, agg!, c.$2);
    if (agg!.samples != before) notifyListeners();
    return agg!.samples != before;
  }

  @override
  void dispose() {
    cancel();
    super.dispose();
  }
}

List<CacheRow> _rows(List<dynamic> page) => [
      for (final r in page)
        CacheRow((r['id'] as num).toInt(), DateTime.parse(r['captured_at'] as String).millisecondsSinceEpoch,
            base64Decode(r['enc_blob'] as String)),
    ];

Future<void> scanRange<T, A>(Services s, String user, int start, int end, A arg,
    T Function(List<Map<String, dynamic>?>, A) f, bool Function(T out, double progress) onChunk) async {
  var after = (start - 1, 0);
  final span = max(1, end - start);
  while (true) {
    final rows = await s.telemetry.readCache(user, start, end, after, _chunk);
    if (rows.isEmpty) return;
    final out = await s.crypto.openIsolated([for (final r in rows) r.blob], s.vault.identity.box, arg, f);
    if (!onChunk(out, (rows.last.at - start) / span) || rows.length < _chunk) return;
    after = (rows.last.at, rows.last.id);
  }
}

String _cell(Object? v) {
  if (v == null) return '';
  final s = v is List || v is Map ? jsonEncode(v) : v.toString();
  return s.contains(RegExp(r'[,"\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
}

String csvChunk(List<Map<String, dynamic>?> maps, List<String> cols) {
  final b = StringBuffer();
  for (final m in maps) {
    if (m == null) continue;
    b.writeln([for (final c in cols) _cell(m[c])].join(','));
  }
  return b.toString();
}

Future<void> exportCsv(Services s, String user, int start, int end, String name, List<String> cols,
    void Function(double) onProgress) async {
  final f = File(p.join((await getTemporaryDirectory()).path, name));
  final sink = f.openWrite()..writeln(cols.join(','));
  try {
    await scanRange<String, List<String>>(s, user, start, end, cols, csvChunk, (out, pr) {
      sink.write(out);
      onProgress(pr);
      return true;
    });
    await sink.close();
    await Share.shareXFiles([XFile(f.path, mimeType: 'text/csv')]);
  } finally {
    await sink.close();
    if (await f.exists()) await f.delete();
  }
}

String span(num secs) {
  final s = secs.toInt();
  if (s < 60) return '${s}s';
  if (s < 3600) return '${s ~/ 60}m';
  if (s < 86400) return '${s ~/ 3600}h ${s % 3600 ~/ 60}m';
  return '${s ~/ 86400}d ${s % 86400 ~/ 3600}h';
}
