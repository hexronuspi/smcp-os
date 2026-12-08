import 'dart:convert';
import 'dart:ffi' show DynamicLibrary;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smcp/api/api_client.dart';
import 'package:smcp/core_crypto/crypto.dart';
import 'package:smcp/core_crypto/mnemonic.dart';
import 'package:smcp/core_storage/chat_store.dart';
import 'package:smcp/core_storage/contact_store.dart';
import 'package:smcp/core_storage/db.dart';
import 'package:smcp/core_storage/telemetry_store.dart';
import 'package:smcp/core_storage/vault.dart';
import 'package:smcp/services.dart';
import 'package:smcp/services/messaging.dart';
import 'package:sodium/sodium_sumo.dart' as so;
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Services s;
  late Messaging m;
  late Identity peer;
  var tomb = <String>[];
  var limited = false;
  var emerg = false;
  final posted = <String, dynamic>{};

  Map<String, dynamic> intro(String text) {
    final key = s.crypto.randomKey();
    final sealed = s.crypto.encrypt(Uint8List.fromList(utf8.encode(text)), key);
    final wrapped = s.crypto.sealTo(key.extractBytes(), s.vault.identity.box.publicKey);
    return {'intro': base64.encode(sealed.cipher), 'intro_nonce': base64.encode(sealed.nonce), 'intro_key': base64.encode(wrapped)};
  }

  http.Response serve(http.Request r) {
    final body = r.body.isEmpty ? null : jsonDecode(r.body);
    posted[r.url.path] = body;
    return switch (r.url.path) {
      '/contacts/requests' => http.Response(
          jsonEncode([
            {
              'request_id': 'r1', 'user_id': 'peer', 'display_name': 'Ravi', 'phone': '+911', 'at': DateTime.now().toUtc().toIso8601String(),
              'identity_pub': base64.encode(peer.box.publicKey), 'signing_pub': base64.encode(peer.sign.publicKey), ...intro('hello boss'),
            }
          ]),
          200),
      '/contacts/accept' => http.Response(jsonEncode({'conversation_id': 'c1'}), 200),
      '/contacts/request' => limited ? http.Response('{"error":"daily request limit"}', 429) : http.Response('{"request_id":"x"}', 201),
      '/conversations/tombstones' => http.Response(jsonEncode((body['ack'] as List).isEmpty ? tomb : <String>[]), 200),
      '/emergency/pending' => http.Response(
          emerg ? jsonEncode([{'id': 'e1', 'from': 'peer', 'name': 'Ravi', 'reason': 'Possible fall detected', 'at': DateTime.now().toUtc().toIso8601String()}]) : '[]', 200),
      _ => http.Response(r.method == 'GET' ? '[]' : '{}', 200),
    };
  }

  setUpAll(() async {
    sqfliteFfiInit();
    final crypto = AppCrypto.fromSodium(await so.SodiumSumoInit.init(() => DynamicLibrary.open('libsodium.so.23')));
    final db = await openDb(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
    final vault = Vault(crypto, await Mnemonic.load(), db);
    final secret = crypto.randomBytes(32);
    await vault.create(pin: '123456', deviceSecret: secret, identity: crypto.generateIdentity(), settings: {});
    peer = crypto.generateIdentity();
    s = Services(
        crypto: crypto, mnemonic: await Mnemonic.load(), vault: vault, deviceSecret: secret,
        chat: ChatStore(db, vault), contacts: ContactStore(db), telemetry: TelemetryStore(db))
      ..api = (ApiClient(baseUrl: 'https://test', apiKey: 'k', client: MockClient((r) async => serve(r)))
        ..token = 't'
        ..userId = 'me');
    m = Messaging(s);
  });

  test('incoming request decrypts with name, number and message; not a contact yet', () async {
    await m.refreshRequests();
    expect(m.requests.single.text, 'hello boss');
    expect(m.requests.single.phone, '+911');
    expect(await s.contacts.get('peer'), isNull);
  });

  test('accept adds contact and opens chat with the first message', () async {
    final cid = await m.accept(m.requests.single);
    expect(cid, 'c1');
    expect(m.requests, isEmpty);
    expect((await s.contacts.get('peer'))!.displayName, 'Ravi');
    expect((await s.chat.listMessages('c1')).single.text, 'hello boss');
  });

  test('reject is sent to server and removed locally', () async {
    await m.refreshRequests();
    await m.reject(m.requests.single);
    expect(posted['/contacts/reject'], {'request_id': 'r1'});
    expect(m.requests, isEmpty);
  });

  test('sending a request keeps it in Chats as waiting; 429 surfaces the limit', () async {
    await m.sendRequest('peer2', peer.box.publicKey, 'Asha', 'hi there');
    expect(await s.chat.type('req:peer2'), 'request_out');
    expect(posted['/contacts/request']['target_id'], 'peer2');
    limited = true;
    expect(() => m.sendRequest('peer2', peer.box.publicKey, 'Asha', 'again'), throwsA(predicate((e) => e is ApiException && e.status == 429)));
  });

  test('peer delete (tombstone) wipes chat and contact, then acks', () async {
    tomb = ['c1'];
    m.start();
    await Future.delayed(const Duration(milliseconds: 500));
    expect(await s.chat.type('c1'), isNull);
    expect(await s.contacts.get('peer'), isNull);
    expect(posted['/conversations/tombstones'], {'ack': ['c1']});
    m.stop();
  });

  test('delete chat calls server then wipes locally', () async {
    await s.chat.upsertConversation('c2', 'direct');
    await m.deleteConversation('c2');
    expect(posted['/conversations/delete'], {'conversation_id': 'c2'});
    expect(await s.chat.type('c2'), isNull);
  });

  test('incoming emergency becomes a high-priority chat message, once', () async {
    emerg = true;
    await m.sync();
    final conv = await s.chat.findDirect('me', 'peer') ?? 'sos:peer';
    final msgs = await s.chat.listMessages(conv);
    expect(msgs.where((x) => x.text.contains('EMERGENCY') && x.text.contains('Possible fall')), isNotEmpty);
    final before = (await s.chat.listMessages(conv)).length;
    await m.sync();
    expect((await s.chat.listMessages(conv)).length, before);
  });
}
