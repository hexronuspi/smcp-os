import 'dart:convert';
import 'dart:typed_data';

import 'package:sqflite_common/sqlite_api.dart';

import '../core_crypto/crypto.dart';
import 'vault.dart';

class Message {
  final String id;
  final String conversationId;
  final String sender;
  final String text;
  final DateTime createdAt;
  final int state;
  final String kind;
  final String? mediaPath;
  const Message({
    required this.id,
    required this.conversationId,
    required this.sender,
    required this.text,
    required this.createdAt,
    this.state = 0,
    this.kind = 'text',
    this.mediaPath,
  });

  bool get isMedia => kind == 'image' || kind == 'video';
}

class ChatStore {
  final Database _db;
  final Vault _v;
  final _textCache = <String, String>{};
  static const _cacheCap = 4000;
  ChatStore(this._db, this._v);

  String _text(String id, Uint8List body, Uint8List nonce) {
    final hit = _textCache.remove(id);
    if (hit != null) return _textCache[id] = hit;
    if (_textCache.length >= _cacheCap) _textCache.remove(_textCache.keys.first);
    return _textCache[id] = utf8.decode(_v.decryptData(Sealed(body, nonce)));
  }

  Future<void> upsertConversation(String id, String type, {String? title}) => _db.insert(
        'conversations',
        {'id': id, 'type': type, 'title': title, 'updated_at': DateTime.now().millisecondsSinceEpoch},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

  Future<List<Map<String, Object?>>> listConversations() =>
      _db.query('conversations', orderBy: 'updated_at desc');

  Future<void> insertMessage(Message m) async {
    final s = _v.encryptData(Uint8List.fromList(utf8.encode(m.text)));
    await _db.insert('messages', {
      'id': m.id,
      'conversation_id': m.conversationId,
      'sender': m.sender,
      'body': s.cipher,
      'nonce': s.nonce,
      'created_at': m.createdAt.millisecondsSinceEpoch,
      'state': m.state,
      'kind': m.kind,
      'media_path': m.mediaPath,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    await _db.update('conversations', {'updated_at': m.createdAt.millisecondsSinceEpoch},
        where: 'id=?', whereArgs: [m.conversationId]);
  }

  Message _decode(Map<String, Object?> r) => Message(
        id: r['id'] as String,
        conversationId: r['conversation_id'] as String,
        sender: r['sender'] as String,
        text: _text(r['id'] as String, r['body'] as Uint8List, r['nonce'] as Uint8List),
        createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
        state: r['state'] as int,
        kind: (r['kind'] as String?) ?? 'text',
        mediaPath: r['media_path'] as String?,
      );

  Future<List<Message>> listMessages(String conversationId, {int limit = 50, int? beforeMs}) async {
    final rows = await _db.query('messages',
        where: beforeMs == null ? 'conversation_id=?' : 'conversation_id=? and created_at<?',
        whereArgs: beforeMs == null ? [conversationId] : [conversationId, beforeMs],
        orderBy: 'created_at desc',
        limit: limit);
    return rows.reversed.map(_decode).toList();
  }

  Future<List<Message>> mediaMessages(String conversationId) async {
    final rows = await _db.query('messages',
        where: "conversation_id=? and kind<>'text'",
        whereArgs: [conversationId],
        orderBy: 'created_at desc');
    return rows.map(_decode).toList();
  }

  Future<void> setState(String id, int state) =>
      _db.update('messages', {'state': state}, where: 'id=?', whereArgs: [id]);

  Future<void> markOutgoing(String conversationId, String me, int state) => _db.rawUpdate(
      'update messages set state=? where conversation_id=? and sender=? and state<?',
      [state, conversationId, me, state]);

  Future<int> markIncomingRead(String conversationId, String me) => _db.rawUpdate(
      'update messages set state=3 where conversation_id=? and sender<>? and state<3',
      [conversationId, me]);

  Future<int> unreadCount(String conversationId, String me) async {
    final rows = await _db.rawQuery(
        'select count(*) c from messages where conversation_id=? and sender<>? and state<3',
        [conversationId, me]);
    return (rows.first['c'] as int?) ?? 0;
  }

  Future<void> setMembers(String conversationId, List<String> ids) async {
    final batch = _db.batch();
    for (final id in ids) {
      batch.insert('conversation_members', {'conversation_id': conversationId, 'user_id': id},
          conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    await batch.commit(noResult: true);
  }

  Future<List<String>> members(String conversationId) async => (await _db.query('conversation_members',
          columns: ['user_id'], where: 'conversation_id=?', whereArgs: [conversationId]))
      .map((r) => r['user_id'] as String)
      .toList();

  Future<String?> findDirect(String me, String peer) async {
    final rows = await _db.rawQuery('''
      select c.id, c.updated_at from conversations c
      join conversation_members m on m.conversation_id=c.id and m.user_id=?
      where c.type='direct'
        and (select count(*) from conversation_members x where x.conversation_id=c.id)=2
      order by c.updated_at desc''', [peer]);
    for (final r in rows) {
      final id = r['id'] as String;
      if ((await members(id)).contains(me)) return id;
    }
    return null;
  }

  Future<void> mergeDuplicateDirects(String me) async {
    final rows = await _db.rawQuery('''
      select c.id id, c.updated_at ua,
        (select user_id from conversation_members x where x.conversation_id=c.id and x.user_id<>?) peer
      from conversations c
      where c.type='direct'
        and (select count(*) from conversation_members x where x.conversation_id=c.id)=2
      order by c.updated_at''', [me]);
    final byPeer = <String, String>{};
    for (final r in rows) {
      final peer = r['peer'] as String?;
      final id = r['id'] as String;
      if (peer == null) continue;
      final keep = byPeer[peer];
      if (keep == null) {
        byPeer[peer] = id;
      } else {
        await _db.update('messages', {'conversation_id': keep},
            where: 'conversation_id=?', whereArgs: [id]);
        await _db.delete('conversation_members', where: 'conversation_id=?', whereArgs: [id]);
        await _db.delete('conversations', where: 'id=?', whereArgs: [id]);
      }
    }
  }

  Future<Message?> lastMessage(String conversationId) async {
    final rows = await _db.query('messages',
        where: 'conversation_id=?', whereArgs: [conversationId], orderBy: 'created_at desc', limit: 1);
    return rows.isEmpty ? null : _decode(rows.first);
  }

  Future<bool> exists(String id) async =>
      (await _db.query('messages', columns: ['id'], where: 'id=?', whereArgs: [id], limit: 1)).isNotEmpty;

  Future<List<String>> deleteConversation(String id) async {
    final paths = (await _db.query('messages',
            columns: ['media_path'], where: 'conversation_id=? and media_path is not null', whereArgs: [id]))
        .map((r) => r['media_path'] as String)
        .toList();
    await _db.transaction((t) async {
      await t.delete('messages', where: 'conversation_id=?', whereArgs: [id]);
      await t.delete('conversation_members', where: 'conversation_id=?', whereArgs: [id]);
      await t.delete('conversations', where: 'id=?', whereArgs: [id]);
    });
    _textCache.clear();
    return paths;
  }

  Future<void> moveConversation(String from, String to) async {
    await _db.update('messages', {'conversation_id': to}, where: 'conversation_id=?', whereArgs: [from]);
    await _db.delete('conversation_members', where: 'conversation_id=?', whereArgs: [from]);
    await _db.delete('conversations', where: 'id=?', whereArgs: [from]);
  }

  Future<String?> type(String id) async =>
      (await _db.query('conversations', columns: ['type'], where: 'id=?', whereArgs: [id])).firstOrNull?['type'] as String?;
}
