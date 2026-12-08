import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

class WsClient {
  final String baseUrl;
  final String token;
  WebSocketChannel? _ch;
  StreamSubscription? _sub;
  final _events = StreamController<Map<String, dynamic>>.broadcast();
  bool _closed = false;
  Duration _backoff = const Duration(seconds: 1);

  WsClient({required this.baseUrl, required this.token});

  Stream<Map<String, dynamic>> get events => _events.stream;

  void connect() {
    if (_closed) return;
    final url = '${baseUrl.replaceFirst(RegExp(r'^http'), 'ws')}/ws?token=$token';
    _ch = WebSocketChannel.connect(Uri.parse(url));
    _sub = _ch!.stream.listen(
      (d) {
        _backoff = const Duration(seconds: 1);
        final m = jsonDecode(d as String);
        if (m is Map<String, dynamic>) _events.add(m);
      },
      onDone: _retry,
      onError: (_) => _retry(),
      cancelOnError: true,
    );
  }

  void _retry() {
    _sub?.cancel();
    if (_closed) return;
    Timer(_backoff, connect);
    _backoff = Duration(seconds: (_backoff.inSeconds * 2).clamp(1, 30));
  }

  void _send(Map<String, dynamic> m) => _ch?.sink.add(jsonEncode(m));

  void typing(String to, String conversationId) =>
      _send({'type': 'typing', 'to': to, 'conversation_id': conversationId});

  void read(String to, String conversationId) =>
      _send({'type': 'read', 'to': to, 'conversation_id': conversationId});

  void delivered(String to, String conversationId) =>
      _send({'type': 'delivered', 'to': to, 'conversation_id': conversationId});

  void signal(String to, Map<String, dynamic> data) =>
      _send({'type': 'signal', 'to': to, 'data': data});

  void close() {
    _closed = true;
    _sub?.cancel();
    _ch?.sink.close();
    _events.close();
  }
}
