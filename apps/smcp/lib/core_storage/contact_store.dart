import 'dart:typed_data';

import 'package:sqflite_common/sqlite_api.dart';

class Contact {
  final String userId;
  final String phone;
  final String displayName;
  final Uint8List identityPub;
  final Uint8List signingPub;
  const Contact({
    required this.userId,
    required this.phone,
    required this.displayName,
    required this.identityPub,
    required this.signingPub,
  });
}

class ContactStore {
  final Database _db;
  ContactStore(this._db);

  Future<void> upsert(Contact c) => _db.insert(
        'contacts',
        {
          'user_id': c.userId,
          'phone': c.phone,
          'display_name': c.displayName,
          'identity_pub': c.identityPub,
          'signing_pub': c.signingPub,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

  Future<List<Contact>> list() async => (await _db.query('contacts', orderBy: 'display_name')).map(_row).toList();

  Future<Contact?> get(String userId) async {
    final r = await _db.query('contacts', where: 'user_id=?', whereArgs: [userId], limit: 1);
    return r.isEmpty ? null : _row(r.first);
  }

  Future<void> delete(String userId) => _db.delete('contacts', where: 'user_id=?', whereArgs: [userId]);

  Contact _row(Map<String, Object?> r) => Contact(
        userId: r['user_id'] as String,
        phone: r['phone'] as String? ?? '',
        displayName: r['display_name'] as String? ?? '',
        identityPub: r['identity_pub'] as Uint8List,
        signingPub: r['signing_pub'] as Uint8List,
      );
}
