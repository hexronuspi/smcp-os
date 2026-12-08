import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core_crypto/crypto.dart';
import '../core_storage/chat_store.dart';
import '../core_storage/contact_store.dart';
import '../platform/notify.dart';
import '../services.dart';

class Messaging {
  final Services s;
  Timer? _poll;
  StreamSubscription? _ws;
  final _changes = StreamController<String?>.broadcast();
  final _typing = StreamController<String>.broadcast();
  final _presence = StreamController<Map<String, dynamic>>.broadcast();
  final _lastTyping = <String, int>{};
  String? activeConversationId;

  Messaging(this.s);

  Stream<String?> get changes => _changes.stream;
  Stream<String> get typing => _typing.stream;
  Stream<Map<String, dynamic>> get presence => _presence.stream;
  String get me => s.api!.userId!;

  void start() {
    s.chat.mergeDuplicateDirects(me).then((_) {
      _changes.add(null);
      sync();
      _tombstones();
      _accepted();
      _requestsChanged();
    });
    _poll = Timer.periodic(const Duration(seconds: 60), (_) => sync());
    _ws = s.ws?.events.listen((e) async {
      final conv = e['conversation_id'] as String?;
      switch (e['type']) {
        case 'message':
          await _ingestPushed(e);
          break;
        case 'presence':
          _presence.add(e);
          break;
        case 'request':
          await _requestsChanged();
          break;
        case 'accepted':
          await _accepted();
          break;
        case 'conv_deleted':
          await _tombstones();
          break;
        case 'emergency':
          await _onEmergency(e);
          break;
        case 'signal':
          if (e['data'] is Map && e['data']['kind'] == 'media') sync();
          break;
        case 'typing':
          if (conv != null) _typing.add(conv);
          break;
        case 'delivered':
          if (conv != null) await s.chat.markOutgoing(conv, me, 2);
          _changes.add(conv);
          break;
        case 'read':
          if (conv != null) await s.chat.markOutgoing(conv, me, 3);
          _changes.add(conv);
          break;
      }
    });
  }

  void stop() {
    _poll?.cancel();
    _ws?.cancel();
  }

  Future<String> directWith(String userId, {String? title}) async {
    final local = await s.chat.findDirect(me, userId);
    if (local != null) return local;
    final cid = await s.api!.createConversation('direct', [userId]);
    await s.chat.upsertConversation(cid, 'direct', title: title);
    await s.chat.setMembers(cid, [me, userId]);
    return cid;
  }

  Future<String> openDirect(Contact c) => directWith(c.userId, title: c.displayName.isEmpty ? c.phone : c.displayName);

  Future<String> createGroup(String title, List<Contact> members) async {
    final ids = members.map((c) => c.userId).toList();
    final cid = await s.api!.createConversation('group', ids);
    await s.chat.upsertConversation(cid, 'group', title: title);
    await s.chat.setMembers(cid, [me, ...ids]);
    return cid;
  }

  Future<String> title(Map<String, Object?> row) async {
    final t = row['title'] as String?;
    if (t != null && t.isNotEmpty) return t;
    for (final id in await s.chat.members(row['id'] as String)) {
      if (id == me) continue;
      final c = await s.contacts.get(id);
      return c == null ? 'Chat' : (c.displayName.isEmpty ? c.phone : c.displayName);
    }
    return 'Chat';
  }

  Future<List<Map<String, String>>> _envelopes(String conversationId, Uint8List raw) async {
    final envelopes = <Map<String, String>>[];
    for (final id in await s.chat.members(conversationId)) {
      if (id == me) continue;
      final c = await s.contacts.get(id);
      if (c == null) continue;
      envelopes.add({'recipient': id, 'wrapped_key': base64.encode(s.crypto.sealTo(raw, c.identityPub))});
    }
    return envelopes;
  }

  static const _inlineLimit = 512 * 1024;

  Future<String> _putMedia(
    String conversationId,
    Uint8List data,
    Future<List<Map<String, String>>> Function(Uint8List raw) buildEnvelopes,
  ) async {
    final key = s.crypto.randomKey();
    final sealed = s.crypto.encrypt(data, key);
    final raw = key.extractBytes();
    key.dispose();
    final envelopes = await buildEnvelopes(raw);
    final small = sealed.cipher.length <= _inlineLimit;
    final path = small ? null : await s.api!.uploadBlob(conversationId, sealed.cipher);
    final id = await s.api!.createMedia(
      conversationId: conversationId,
      storagePath: path,
      inline: small ? sealed.cipher : null,
      nonce: sealed.nonce,
      sizeBytes: data.length,
      envelopes: envelopes,
    );
    for (final e in envelopes) {
      s.ws?.signal(e['recipient']!, {'kind': 'media', 'conversation_id': conversationId});
    }
    return id;
  }

  static const _tags = {'audio': 0, 'image': 1, 'video': 2};
  static const _kinds = ['audio', 'image', 'video'];
  static const _exts = {'audio': 'm4a', 'image': 'jpg', 'video': 'mp4'};

  Future<void> sendMedia(String conversationId, Uint8List data, String kind) async {
    final tagged = Uint8List.fromList([_tags[kind] ?? 1, ...data]);
    final id = await _putMedia(conversationId, tagged, (raw) => _envelopes(conversationId, raw));
    final path = await _saveMediaFile(id, kind, data);
    await s.chat.insertMessage(
      Message(
        id: id,
        conversationId: conversationId,
        sender: me,
        text: '',
        createdAt: DateTime.now(),
        state: 1,
        kind: kind,
        mediaPath: path,
      ),
    );
    _changes.add(conversationId);
  }

  Future<String> _saveMediaFile(String id, String kind, Uint8List data) async {
    final dir = Directory(p.join((await getApplicationDocumentsDirectory()).path, 'media'));
    await dir.create(recursive: true);
    final f = File(p.join(dir.path, '$id.${_exts[kind] ?? 'bin'}'));
    await f.writeAsBytes(data);
    return f.path;
  }

  Future<List<ReceivedMedia>> fetchPendingMedia() async {
    final out = <ReceivedMedia>[];
    if (s.api?.token == null) return out;
    final box = s.vault.identity.box;
    for (final m in await s.api!.pendingMedia()) {
      try {
        final raw = s.crypto.sealOpen(base64.decode(m['wrapped_key'] as String), box);
        final key = s.crypto.secureKeyFromBytes(raw);
        final cipher = await s.api!.downloadBlob(m['id'] as String);
        final tagged = s.crypto.decrypt(Sealed(cipher, base64.decode(m['nonce'] as String)), key);
        key.dispose();
        final tag = tagged.isEmpty ? 1 : tagged.first;
        final kind = (tag & 0x7f) >= _kinds.length ? 'image' : _kinds[tag & 0x7f];
        final data = Uint8List.sublistView(tagged, tagged.isEmpty ? 0 : 1);
        out.add(
          ReceivedMedia(
            m['id'] as String,
            m['conversation_id'] as String,
            m['sender'] as String,
            data,
            kind,
            tag & 0x80 != 0,
          ),
        );
        await s.api!.mediaFetched(m['id'] as String);
      } catch (_) {}
    }
    return out;
  }

  Future<void> sendText(String conversationId, String text) async {
    final id = 'tmp-${DateTime.now().microsecondsSinceEpoch}';
    await s.chat.insertMessage(
      Message(id: id, conversationId: conversationId, sender: me, text: text, createdAt: DateTime.now(), state: 0),
    );
    _changes.add(conversationId);
    unawaited(_dispatchText(conversationId, text, id));
  }

  Future<void> _dispatchText(String conversationId, String text, String id) async {
    try {
      final key = s.crypto.randomKey();
      final sealed = s.crypto.encrypt(Uint8List.fromList(utf8.encode(text)), key);
      final raw = key.extractBytes();
      key.dispose();
      final envelopes = await _envelopes(conversationId, raw);
      await s.api!.sendMessage(
        conversationId: conversationId,
        ciphertext: sealed.cipher,
        nonce: sealed.nonce,
        envelopes: envelopes,
      );
      await s.chat.setState(id, 1);
    } catch (_) {
      await s.chat.setState(id, -1);
    }
    _changes.add(conversationId);
  }

  Future<void> _ingestPushed(Map<String, dynamic> e) async {
    final id = e['id'] as String?;
    if (id == null || await s.chat.exists(id)) return;
    try {
      final raw = s.crypto.sealOpen(base64.decode(e['wrapped_key'] as String), s.vault.identity.box);
      final key = s.crypto.secureKeyFromBytes(raw);
      final text = utf8.decode(
        s.crypto.decrypt(Sealed(base64.decode(e['ciphertext'] as String), base64.decode(e['nonce'] as String)), key),
      );
      key.dispose();
      final conv = e['conversation_id'] as String;
      final sender = e['sender'] as String;
      await s.chat.upsertConversation(conv, 'direct');
      await s.chat.setMembers(conv, [sender, me]);
      await s.chat.insertMessage(
        Message(
          id: id,
          conversationId: conv,
          sender: sender,
          text: text,
          createdAt: DateTime.parse(e['created_at'] as String).toLocal(),
          state: 2,
        ),
      );
      s.ws?.delivered(sender, conv);
      _changes.add(conv);
      _notifyIncoming(conv, sender, text);
    } catch (_) {}
  }

  Future<void> sync() async {
    final api = s.api;
    if (api?.token == null) return;
    List<dynamic> pending;
    try {
      pending = await api!.pendingMessages();
    } catch (_) {
      return;
    }
    final box = s.vault.identity.box;
    final read = <String>[];
    for (final m in pending) {
      final id = m['id'] as String;
      if (await s.chat.exists(id)) {
        read.add(id);
        continue;
      }
      try {
        final raw = s.crypto.sealOpen(base64.decode(m['wrapped_key'] as String), box);
        final key = s.crypto.secureKeyFromBytes(raw);
        final text = utf8.decode(
          s.crypto.decrypt(Sealed(base64.decode(m['ciphertext'] as String), base64.decode(m['nonce'] as String)), key),
        );
        key.dispose();
        final conv = m['conversation_id'] as String;
        await s.chat.upsertConversation(conv, 'direct');
        await s.chat.setMembers(conv, [m['sender'] as String, me]);
        await s.chat.insertMessage(
          Message(
            id: id,
            conversationId: conv,
            sender: m['sender'] as String,
            text: text,
            createdAt: DateTime.parse(m['created_at'] as String).toLocal(),
            state: 2,
          ),
        );
        read.add(id);
        s.ws?.delivered(m['sender'] as String, conv);
        _changes.add(conv);
        _notifyIncoming(conv, m['sender'] as String, text);
      } catch (_) {}
    }
    if (read.isNotEmpty) {
      try {
        await api.markRead(read);
      } catch (_) {}
    }
    await _syncMedia();
    await _syncEmergencies();
  }

  Future<void> _syncMedia() async {
    for (final rm in await fetchPendingMedia()) {
      if (await s.chat.exists(rm.id)) continue;
      final path = await _saveMediaFile(rm.id, rm.kind, rm.bytes);
      final conv = rm.capture ? 'cap:${rm.sender}' : rm.conversationId;
      await s.chat.upsertConversation(conv, rm.capture ? 'capture' : 'direct');
      await s.chat.setMembers(conv, [rm.sender, me]);
      await s.chat.insertMessage(
        Message(
          id: rm.id,
          conversationId: conv,
          sender: rm.sender,
          text: '',
          createdAt: DateTime.now(),
          state: 2,
          kind: rm.kind,
          mediaPath: path,
        ),
      );
      if (!rm.capture) s.ws?.delivered(rm.sender, rm.conversationId);
      _changes.add(conv);
      _notifyIncoming(conv, rm.sender, rm.capture ? 'Capture received: ${_mediaLabel(rm.kind)}' : _mediaLabel(rm.kind));
    }
  }

  String _mediaLabel(String kind) => kind == 'video' ? '🎥 Video' : (kind == 'audio' ? '🎙 Audio' : '📷 Photo');

  Future<void> _notifyIncoming(String conv, String sender, String preview) async {
    if (conv == activeConversationId) return;
    final c = await s.contacts.get(sender);
    final name = c == null ? 'New message' : (c.displayName.isEmpty ? c.phone : c.displayName);
    await notifyMessage(name, preview);
  }

  final _notified = <String>{};
  List<ChatRequest> requests = [];

  String _open(Uint8List c, Uint8List n, Uint8List k) {
    final key = s.crypto.secureKeyFromBytes(s.crypto.sealOpen(k, s.vault.identity.box));
    try {
      return utf8.decode(s.crypto.decrypt(Sealed(c, n), key));
    } finally {
      key.dispose();
    }
  }

  Future<void> _requestsChanged() async {
    try {
      final out = <ChatRequest>[];
      for (final m in await s.api!.pendingRequests()) {
        Uint8List b(String k) => base64.decode(m[k] as String);
        String text;
        try {
          text = _open(b('intro'), b('intro_nonce'), b('intro_key'));
        } catch (_) {
          text = '';
        }
        final r = ChatRequest(
          m['request_id'] as String,
          m['user_id'] as String,
          m['display_name'] as String,
          m['phone'] as String,
          text,
          DateTime.parse(m['at'] as String).toLocal(),
          b('identity_pub'),
          b('signing_pub'),
        );
        out.add(r);
        if (_notified.add('${r.id}${m['at']}')) {
          unawaited(
            notifyMessage(
              'Chat request · ${r.name.isEmpty ? r.phone : '${r.name} (${r.phone})'}',
              text,
            ).catchError((_) {}),
          );
        }
      }
      requests = out;
      _changes.add(null);
    } catch (_) {}
  }

  Future<void> refreshRequests() => _requestsChanged();

  Future<void> sendRequest(String targetId, Uint8List targetPub, String title, String text) async {
    final key = s.crypto.randomKey();
    final sealed = s.crypto.encrypt(Uint8List.fromList(utf8.encode(text)), key);
    final raw = key.extractBytes();
    key.dispose();
    await s.api!.requestContact(targetId, sealed.cipher, sealed.nonce, s.crypto.sealTo(raw, targetPub));
    final conv = 'req:$targetId';
    await s.chat.upsertConversation(conv, 'request_out', title: title);
    await s.chat.setMembers(conv, [me, targetId]);
    await s.chat.insertMessage(
      Message(
        id: 'req-${DateTime.now().microsecondsSinceEpoch}',
        conversationId: conv,
        sender: me,
        text: text,
        createdAt: DateTime.now(),
        state: 1,
      ),
    );
    _changes.add(conv);
  }

  Future<String> accept(ChatRequest r) async {
    final cid = await s.api!.acceptContact(r.id);
    await s.contacts.upsert(
      Contact(
        userId: r.userId,
        phone: r.phone,
        displayName: r.name,
        identityPub: r.identityPub,
        signingPub: r.signingPub,
      ),
    );
    await s.chat.upsertConversation(cid, 'direct', title: r.name.isEmpty ? r.phone : r.name);
    await s.chat.setMembers(cid, [me, r.userId]);
    await s.chat.insertMessage(
      Message(id: r.id, conversationId: cid, sender: r.userId, text: r.text, createdAt: r.at, state: 3),
    );
    requests = requests.where((x) => x.id != r.id).toList();
    _changes.add(cid);
    return cid;
  }

  Future<void> reject(ChatRequest r) async {
    await s.api!.rejectContact(r.id);
    requests = requests.where((x) => x.id != r.id).toList();
    _changes.add(null);
  }

  Future<void> _accepted() async {
    try {
      for (final m in await s.api!.acceptedRequests()) {
        final uid = m['user_id'] as String;
        if (await s.chat.type('req:$uid') == null) continue;
        final cid = m['conversation_id'] as String;
        final name = m['display_name'] as String;
        await s.contacts.upsert(
          Contact(
            userId: uid,
            phone: m['phone'] as String,
            displayName: name,
            identityPub: base64.decode(m['identity_pub'] as String),
            signingPub: base64.decode(m['signing_pub'] as String),
          ),
        );
        await s.chat.upsertConversation(cid, 'direct', title: name.isEmpty ? m['phone'] as String : name);
        await s.chat.setMembers(cid, [me, uid]);
        await s.chat.moveConversation('req:$uid', cid);
        _changes.add(cid);
      }
    } catch (_) {}
  }

  Future<void> _wipe(String cid) async {
    final type = await s.chat.type(cid);
    final peers = (await s.chat.members(cid)).where((u) => u != me).toList();
    for (final path in await s.chat.deleteConversation(cid)) {
      try {
        await File(path).delete();
      } catch (_) {}
    }
    if (type == 'direct') {
      for (final u in peers) {
        await s.contacts.delete(u);
      }
    }
    _changes.add(null);
  }

  Future<void> deleteConversation(String cid) async {
    if (!cid.startsWith('req:')) await s.api!.deleteConversation(cid);
    await _wipe(cid);
  }

  Future<void> _tombstones() async {
    try {
      final ids = await s.api!.tombstones([]);
      if (ids.isEmpty) return;
      for (final id in ids) {
        await _wipe(id);
      }
      await s.api!.tombstones(ids);
    } catch (_) {}
  }

  Future<void> _syncEmergencies() async {
    try {
      for (final e in await s.api!.pendingEmergencies()) {
        await _onEmergency({'id': e['id'], 'from': e['from'], 'name': e['name'], 'reason': e['reason'], 'at': e['at']});
      }
    } catch (_) {}
  }

  Future<void> _onEmergency(Map<String, dynamic> e) async {
    final id = 'sos-${e['id']}';
    if (await s.chat.exists(id)) return;
    final from = e['from'] as String;
    final name = (e['name'] as String?) ?? 'Guard';
    final reason = (e['reason'] as String?) ?? 'Emergency';
    final at = DateTime.tryParse('${e['at']}')?.toLocal() ?? DateTime.now();
    String conv = await s.chat.findDirect(me, from) ?? 'sos:$from';
    if (conv == 'sos:$from') {
      try {
        conv = await directWith(from, title: name);
      } catch (_) {
        await s.chat.upsertConversation(conv, 'direct', title: name);
        await s.chat.setMembers(conv, [me, from]);
      }
    }
    await s.chat.insertMessage(
      Message(id: id, conversationId: conv, sender: from, text: '🚨 EMERGENCY: $reason', createdAt: at, state: 3),
    );
    _changes.add(conv);
    await notifyEmergency('🚨 EMERGENCY · $name', reason);
  }

  Future<void> sendTyping(String conversationId) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - (_lastTyping[conversationId] ?? 0) < 2500) return;
    _lastTyping[conversationId] = now;
    for (final id in await s.chat.members(conversationId)) {
      if (id != me) s.ws?.typing(id, conversationId);
    }
  }

  Future<void> markConversationRead(String conversationId) async {
    final n = await s.chat.markIncomingRead(conversationId, me);
    if (n == 0) return;
    for (final id in await s.chat.members(conversationId)) {
      if (id != me) s.ws?.read(id, conversationId);
    }
    _changes.add(conversationId);
  }
}

class ChatRequest {
  final String id, userId, name, phone, text;
  final DateTime at;
  final Uint8List identityPub, signingPub;
  const ChatRequest(this.id, this.userId, this.name, this.phone, this.text, this.at, this.identityPub, this.signingPub);
}

class ReceivedMedia {
  final String id;
  final String conversationId;
  final String sender;
  final Uint8List bytes;
  final String kind;
  final bool capture;
  const ReceivedMedia(this.id, this.conversationId, this.sender, this.bytes, this.kind, this.capture);
}
