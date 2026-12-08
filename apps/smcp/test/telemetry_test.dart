import 'dart:convert';
import 'dart:ffi' show DynamicLibrary;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:smcp/api/api_client.dart';
import 'package:smcp/core_crypto/crypto.dart';
import 'package:smcp/core_crypto/mnemonic.dart';
import 'package:smcp/core_storage/chat_store.dart';
import 'package:smcp/core_storage/contact_store.dart';
import 'package:smcp/core_storage/db.dart';
import 'package:smcp/core_storage/telemetry_store.dart';
import 'package:smcp/core_storage/vault.dart';
import 'package:smcp/services.dart';
import 'package:smcp/ui/telemetry_graphs.dart';
import 'package:smcp/ui/telemetry_location.dart';
import 'package:smcp/ui/telemetry_model.dart';
import 'package:sodium/sodium_sumo.dart' as so;
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

late Services svc;
final rows = <Map<String, Object>>[];
final calls = <String>[];
final now = DateTime.now().millisecondsSinceEpoch;

void addRow(int at, Map<String, dynamic> d) => rows.add({
      'id': rows.length + 1,
      'at': at,
      'blob': base64.encode(svc.crypto.sealTo(Uint8List.fromList(utf8.encode(jsonEncode(d))), svc.vault.identity.box.publicKey)),
    });

Map<String, dynamic> sample(int at, int i) => {
      't': DateTime.fromMillisecondsSinceEpoch(at, isUtc: true).toIso8601String(),
      'bat': i == 1500 ? 99 : 50, 'chg': false, 'net': i == 700 ? 'none' : 'mobile', 'gen': '4G', 'dbm': -90,
      'mov': false, 'ax': 96.0, 'spd': 0.0, 'lat': 12.9 + (i ~/ 100) * 0.01, 'lon': 77.5, 'acc': 8.0, 'alt': 900.0,
      'hdg': 0.0, 'dwell': (i % 100) * 30,
    };

http.Response serve(http.Request r) {
  final q = r.url.queryParameters;
  calls.add(q.containsKey('after_id') ? 'delta' : 'range');
  final limit = int.parse(q['limit']!);
  Iterable<Map<String, Object>> out;
  if (q['after_id'] != null) {
    final a = int.parse(q['after_id']!);
    out = rows.where((x) => (x['id'] as int) > a).toList()..sort((x, y) => (x['id'] as int) - (y['id'] as int));
  } else {
    final s = DateTime.parse(q['since']!).millisecondsSinceEpoch, b = DateTime.parse(q['before']!).millisecondsSinceEpoch;
    out = rows.where((x) => (x['at'] as int) > s && (x['at'] as int) < b).toList()
      ..sort((x, y) => (y['at'] as int) - (x['at'] as int));
  }
  return http.Response(
      jsonEncode([
        for (final x in out.take(limit))
          {'id': x['id'], 'enc_blob': x['blob'], 'captured_at': DateTime.fromMillisecondsSinceEpoch(x['at'] as int, isUtc: true).toIso8601String()}
      ]),
      200);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    final crypto = AppCrypto.fromSodium(await so.SodiumSumoInit.init(() => DynamicLibrary.open('libsodium.so.23')));
    final db = await openDb(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
    final vault = Vault(crypto, await Mnemonic.load(), db);
    final secret = crypto.randomBytes(32);
    await vault.create(pin: '123456', deviceSecret: secret, identity: crypto.generateIdentity(), settings: {});
    svc = Services(
        crypto: crypto,
        mnemonic: await Mnemonic.load(),
        vault: vault,
        deviceSecret: secret,
        chat: ChatStore(db, vault),
        contacts: ContactStore(db),
        telemetry: TelemetryStore(db))
      ..api = ApiClient(baseUrl: 'https://test', apiKey: 'k', client: MockClient((r) async => serve(r)));
    for (var i = 0; i < 3000; i++) {
      final at = now - 86400000 + 60000 + i * 28000;
      addRow(at, sample(at, i));
    }
  });

  test('http is refused', () {
    expect(() => ApiClient(baseUrl: 'http://x', apiKey: 'k'), throwsA(isA<ApiException>()));
  });

  test('spike in 0 0 0 0 3 0 0 0 survives averaging', () {
    final a = Agg(0, 3600000);
    final ats = Int64List.fromList([for (var i = 0; i < 8; i++) i * 1000]);
    final vals = Float64List(8 * fields.length)..fillRange(0, 8 * fields.length, double.nan);
    for (var i = 0; i < 8; i++) {
      vals[i * fields.length + 5] = i == 4 ? 3 : 0;
    }
    a.add(ats, vals, null);
    final k = 5 * a.n;
    expect(a.mx[k], 3);
    expect(a.mn[k], 0);
    expect(a.sum[k] / a.cnt[k], 0.375);
  });

  test('slot sizes', () {
    const m = 60000;
    expect(slotFor(15 * m), 5000);
    expect(slotFor(60 * m), m);
    expect(slotFor(1440 * m), 10 * m);
    expect(slotFor(7 * 1440 * m), 60 * m);
    expect(slotFor(30 * 1440 * m), 180 * m);
    expect(Agg(0, 30 * 1440 * m).n, 240);
  });

  test('field extraction and csv escaping', () {
    final r = extractRow({'bat': 40, 'chg': true, 'net': 'mobile', 'gen': '5G', 'dbm': 0, 'mov': true, 'ax': 100.0, 'spd': 10.0});
    expect(r.sublist(0, 3), [40, 1, 4]);
    expect(r[3].isNaN, isTrue);
    expect(r[4], 1);
    expect(r[5], 100);
    expect(r[6], 36);
    expect(r[7].isNaN && r[8].isNaN, isTrue);
    expect(csvChunk([{'a': 'x,"y"', 'b': 2}, null], ['a', 'b']), '"x,""y""",2\n');
    expect(span(3900), '1h 5m');
  });

  test('first load back-fills, caches, keeps spikes, reaches 100%', () async {
    final l = TelemetryLoad(svc, 'u1');
    final seen = <double>[];
    l.addListener(() => seen.add(l.progress));
    await l.load(now - 86400000, now);
    final a = l.agg!;
    expect(l.error, isNull);
    expect(a.samples, 3000);
    expect(l.progress, 1);
    expect(seen.where((p) => p > 0 && p < 1), isNotEmpty);
    expect(calls.where((c) => c == 'range').length, 2);
    expect(List.generate(a.n, (b) => a.mx[b]).reduce((x, y) => x > y ? x : y), 99);
    expect(List.generate(a.n, (b) => a.mn[2 * a.n + b]).reduce((x, y) => x < y ? x : y), 0);
    expect((await svc.telemetry.cover('u1'))!.$2, 3000);
  });

  test('second load uses cache + delta only, including a late upload', () async {
    calls.clear();
    addRow(now - 3600000, sample(now - 3600000, 1));
    addRow(now - 1000, sample(now - 1000, 2));
    final l = TelemetryLoad(svc, 'u1');
    await l.load(now - 86400000 + 1000, now);
    expect(calls, ['delta']);
    expect(l.agg!.samples, 3002);
  });

  test('newer load cancels an older one', () async {
    final l = TelemetryLoad(svc, 'u1');
    final first = l.load(now - 86400000, now);
    final second = l.load(now - 3600000, now);
    await Future.wait([first, second]);
    expect(l.agg!.end - l.agg!.start, 3600000);
    expect(l.busy, isFalse);
  });

  test('csv scan streams every raw row from cache', () async {
    var lines = 0;
    await scanRange<String, List<String>>(svc, 'u1', now - 86400000, now, telemetryColumns, csvChunk, (out, _) {
      lines += '\n'.allMatches(out).length;
      return true;
    });
    expect(lines, 3002);
  });

  for (final size in [const Size(390, 844), const Size(1280, 800)]) {
    testWidgets('graphs + location render ${size.width}', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final l = TelemetryLoad(svc, 'u1');
      await t.runAsync(() => l.load(now - 86400000, now));
      await t.pumpWidget(MaterialApp(home: TelemetryGraphs(load: l)));
      expect(find.textContaining('Battery'), findsWidgets);
      expect(find.textContaining('99.0 %'), findsWidgets);
      expect(find.text('MAX'), findsWidgets);
      expect(t.takeException(), isNull);
      await t.runAsync(() async {
        await t.pumpWidget(MaterialApp(
            home: TelemetryLocation(services: svc, user: 'u1', name: 'g', start: now - 86400000, end: now)));
        await Future.delayed(const Duration(seconds: 2));
      });
      await t.pump();
      expect(find.textContaining('3002 points'), findsOneWidget);
      expect(find.textContaining('Stayed'), findsWidgets);
      await t.tap(find.text('Table'));
      await t.pump();
      expect(find.text('Lat'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
