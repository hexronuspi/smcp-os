import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

class ApiException implements Exception {
  final int status;
  final String message;
  ApiException(this.status, this.message);
  @override
  String toString() => 'ApiException($status): $message';
}

typedef Signer = Uint8List Function(Uint8List nonce);

String _b64(Uint8List b) => base64.encode(b);

class ApiClient {
  final String baseUrl;
  final String apiKey;
  final http.Client _http;
  String? token;
  String? userId;
  bool isAdmin = false;

  ApiClient({required this.baseUrl, required this.apiKey, http.Client? client}) : _http = client ?? http.Client() {
    if (!baseUrl.startsWith('https://')) throw ApiException(0, 'Server address must start with https://');
  }

  Map<String, String> _headers({bool auth = true}) => {
    'content-type': 'application/json',
    'x-api-key': apiKey,
    if (auth && token != null) 'authorization': 'Bearer $token',
  };

  dynamic _check(http.Response r) {
    final body = r.body.isEmpty ? null : jsonDecode(r.body);
    if (r.statusCode >= 400) {
      final msg = body is Map && body['error'] != null ? '${body['error']}' : 'HTTP ${r.statusCode}';
      throw ApiException(r.statusCode, msg);
    }
    return body;
  }

  Future<dynamic> _post(String path, Object body, {bool auth = true}) async => _check(
    await _http.post(
      Uri.parse('$baseUrl$path'),
      headers: _headers(auth: auth),
      body: jsonEncode(body),
    ),
  );

  Future<dynamic> _get(String path) async => _check(await _http.get(Uri.parse('$baseUrl$path'), headers: _headers()));

  Future<String> signup({
    required String phone,
    required String inviteCode,
    required String displayName,
    required Uint8List identityPub,
    required Uint8List signingPub,
    required Uint8List recoveryBlob,
    required String deviceId,
  }) async {
    final r = await _post('/signup', {
      'phone': phone,
      'invite_code': inviteCode,
      'display_name': displayName,
      'identity_pub': _b64(identityPub),
      'signing_pub': _b64(signingPub),
      'recovery_blob': _b64(recoveryBlob),
      'device_id': deviceId,
    }, auth: false);
    return r['user_id'] as String;
  }

  Future<void> login(String phone, Signer sign, String deviceId) async {
    final start = await _post('/login/start', {'phone': phone}, auth: false);
    final nonce = base64.decode(start['nonce'] as String);
    final sig = sign(Uint8List.fromList(nonce));
    final v = await _post('/login/verify', {
      'challenge_id': start['challenge_id'],
      'signature': _b64(sig),
      'device_id': deviceId,
    }, auth: false);
    token = v['token'] as String;
    userId = v['user_id'] as String;
    isAdmin = v['is_admin'] == true;
  }

  Future<Uint8List> fetchRecovery(String phone) async {
    final r = await _post('/recovery', {'phone': phone}, auth: false);
    return base64.decode(r['recovery_blob'] as String);
  }

  Future<String> addUser({
    required String phone,
    required String displayName,
    required int ts,
    required Uint8List sig,
  }) async {
    final r = await _post('/admin/users', {'phone': phone, 'display_name': displayName, 'ts': ts, 'sig': _b64(sig)});
    return r['invite_code'] as String;
  }

  Future<Map<String, dynamic>?> lookup(String phone) async {
    try {
      return Map<String, dynamic>.from(await _post('/contacts/lookup', {'phone': phone}));
    } on ApiException catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  Future<String> requestContact(String targetId, Uint8List ciphertext, Uint8List nonce, Uint8List wrappedKey) async =>
      (await _post('/contacts/request', {
            'target_id': targetId,
            'ciphertext': _b64(ciphertext),
            'nonce': _b64(nonce),
            'wrapped_key': _b64(wrappedKey),
          }))['request_id']
          as String;

  Future<void> rejectContact(String requestId) async => _post('/contacts/reject', {'request_id': requestId});

  Future<List<dynamic>> acceptedRequests() async => await _get('/contacts/accepted') as List;

  Future<void> deleteConversation(String id) async => _post('/conversations/delete', {'conversation_id': id});

  Future<List<String>> tombstones(List<String> ack) async =>
      List<String>.from(await _post('/conversations/tombstones', {'ack': ack}) as List);

  Future<String> acceptContact(String requestId) async =>
      (await _post('/contacts/accept', {'request_id': requestId}))['conversation_id'] as String;

  Future<List<dynamic>> pendingRequests() async => await _get('/contacts/requests') as List;

  Future<String> createConversation(String type, List<String> members) async =>
      (await _post('/conversations', {'type': type, 'members': members}))['conversation_id'] as String;

  Future<String> sendMessage({
    required String conversationId,
    required Uint8List ciphertext,
    required Uint8List nonce,
    required List<Map<String, String>> envelopes,
  }) async {
    final r = await _post('/messages', {
      'conversation_id': conversationId,
      'ciphertext': _b64(ciphertext),
      'nonce': _b64(nonce),
      'envelopes': envelopes,
    });
    return r['message_id'] as String;
  }

  Future<List<dynamic>> pendingMessages() async => await _get('/messages/pending') as List;

  Future<void> markRead(List<String> messageIds) async => _post('/messages/read', {'message_ids': messageIds});

  Future<String> createMedia({
    required String conversationId,
    String? storagePath,
    Uint8List? inline,
    required Uint8List nonce,
    required int sizeBytes,
    required List<Map<String, String>> envelopes,
  }) async {
    final r = await _post('/media', {
      'conversation_id': conversationId,
      'storage_path': ?storagePath,
      if (inline != null) 'inline': _b64(inline),
      'nonce': _b64(nonce),
      'size_bytes': sizeBytes,
      'envelopes': envelopes,
    });
    return r['media_id'] as String;
  }

  Future<String> uploadBlob(String conversationId, Uint8List bytes) async {
    final r = await _http.post(
      Uri.parse('$baseUrl/media/blob?conversation_id=$conversationId'),
      headers: {
        'content-type': 'application/octet-stream',
        'x-api-key': apiKey,
        if (token != null) 'authorization': 'Bearer $token',
      },
      body: bytes,
    );
    return (_check(r))['storage_path'] as String;
  }

  Future<Uint8List> downloadBlob(String mediaId) async {
    final r = await _http.get(Uri.parse('$baseUrl/media/blob?id=$mediaId'), headers: _headers());
    if (r.statusCode >= 400) _check(r);
    return r.bodyBytes;
  }

  Future<List<dynamic>> pendingMedia() async => await _get('/media/pending') as List;

  Future<void> mediaFetched(String mediaId) async => _post('/media/fetched', {'media_id': mediaId});

  Future<int> ingestTelemetry(List<Map<String, dynamic>> items) async =>
      (await _post('/telemetry', {'items': items}))['stored'] as int;

  Future<List<dynamic>> adminUsers() async => await _get('/admin/users') as List;

  Future<List<dynamic>> adminAudit() async => await _get('/admin/audit') as List;

  Future<List<dynamic>> adminTelemetry(
    String userId, {
    DateTime? since,
    DateTime? before,
    int? afterId,
    int limit = 1000,
  }) async => await _get(
    Uri(
      path: '/admin/telemetry',
      queryParameters: {
        'user_id': userId,
        'limit': '$limit',
        'after_id': ?afterId?.toString(),
        'since': ?since?.toUtc().toIso8601String(),
        'before': ?before?.toUtc().toIso8601String(),
      },
    ).toString(),
  ) as List;

  Future<Map<String, dynamic>> adminPubkey() async => Map<String, dynamic>.from(await _get('/admin/pubkey'));

  Future<Map<String, dynamic>> presence(String userId) async =>
      Map<String, dynamic>.from(await _get('/presence?user_id=$userId'));

  Future<String> mintTelemetryToken() async => (await _post('/telemetry/token', {}))['token'] as String;

  Future<void> revokeTelemetryToken() async => _post('/telemetry/revoke', {});

  Future<List<dynamic>> pendingEmergencies() async => await _get('/emergency/pending') as List;

  Future<Map<String, dynamic>> safety() async => Map<String, dynamic>.from(await _get('/admin/safety'));

  Future<Map<String, dynamic>> setSafety(Map<String, dynamic> cfg) async =>
      Map<String, dynamic>.from(await _post('/admin/safety', cfg));

  void close() => _http.close();
}
