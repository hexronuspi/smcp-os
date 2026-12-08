import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

final _fln = FlutterLocalNotificationsPlugin();
var _nid = 10000;

Future<void> initNotifications() async {
  await _fln.initialize(const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')));
  final a = _fln.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
  for (final c in const [
    AndroidNotificationChannel('smcp_safety', 'Safety collection', importance: Importance.low),
    AndroidNotificationChannel('smcp_capture', 'Capture', importance: Importance.low),
    AndroidNotificationChannel('smcp_messages', 'Messages', importance: Importance.high),
    AndroidNotificationChannel('smcp_emergency', 'Emergency alerts', importance: Importance.max),
  ]) {
    await a?.createNotificationChannel(c);
  }
}

Future<void> notifyMessage(String title, String body) => _fln.show(
  _nid++,
  title,
  body,
  const NotificationDetails(
    android: AndroidNotificationDetails(
      'smcp_messages',
      'Messages',
      importance: Importance.high,
      priority: Priority.high,
    ),
  ),
);

const _native = MethodChannel('smcp/keystore');

Future<void> notifyEmergency(String title, String body) async {
  final id = _nid++;
  if (Platform.isAndroid) {
    try {
      return await _native.invokeMethod('sos', {'id': id, 'title': title, 'body': body});
    } catch (_) {}
  }
  await _fln.show(
    id,
    title,
    body,
    const NotificationDetails(
      android: AndroidNotificationDetails(
        'smcp_emergency',
        'Emergency alerts',
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.alarm,
        color: Color(0xFFE5484D),
        colorized: true,
        ongoing: true,
        autoCancel: false,
      ),
    ),
  );
}
