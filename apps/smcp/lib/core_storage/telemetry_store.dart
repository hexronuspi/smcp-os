import 'dart:typed_data';

import 'package:sqflite_common/sqlite_api.dart';

class TelemetryStore {
  final Database _db;
  TelemetryStore(this._db);
}

class CacheRow {
  final int id;
  final int at;
  final Uint8List blob;
  const CacheRow(this.id, this.at, this.blob);
}

extension TelemetryCache on TelemetryStore {
  Future<(int, int)?> cover(String user) async {
    final r = await _db.query('telemetry_cover', where: 'user_id=?', whereArgs: [user]);
    return r.isEmpty ? null : (r.first['from_ms'] as int, r.first['max_id'] as int);
  }

  Future<void> setCover(String user, int fromMs, int maxId) => _db.insert(
      'telemetry_cover', {'user_id': user, 'from_ms': fromMs, 'max_id': maxId},
      conflictAlgorithm: ConflictAlgorithm.replace);

  Future<void> putCache(String user, List<CacheRow> rows) async {
    final b = _db.batch();
    for (final r in rows) {
      b.insert('telemetry_cache', {'user_id': user, 'id': r.id, 'at': r.at, 'blob': r.blob},
          conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    await b.commit(noResult: true);
  }

  Future<List<CacheRow>> readCache(String user, int from, int to, (int, int) after, int limit) async =>
      (await _db.rawQuery(
              'select id, at, blob from telemetry_cache where user_id=? and at>=? and at<=? and (at>? or (at=? and id>?)) '
              'order by at, id limit ?',
              [user, from, to, after.$1, after.$1, after.$2, limit]))
          .map((r) => CacheRow(r['id'] as int, r['at'] as int, r['blob'] as Uint8List))
          .toList();

  Future<void> clearCache([String? user]) async {
    final w = user == null ? null : 'user_id=?';
    final a = user == null ? null : [user];
    await _db.delete('telemetry_cache', where: w, whereArgs: a);
    await _db.delete('telemetry_cover', where: w, whereArgs: a);
  }
}
