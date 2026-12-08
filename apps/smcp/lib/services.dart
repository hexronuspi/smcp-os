import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import 'api/api_client.dart';
import 'api/ws_client.dart';
import 'core_crypto/crypto.dart';
import 'core_crypto/mnemonic.dart';
import 'core_storage/chat_store.dart';
import 'core_storage/contact_store.dart';
import 'core_storage/telemetry_store.dart';
import 'core_storage/vault.dart';
import 'services/messaging.dart';

class Services {
  final AppCrypto crypto;
  final Mnemonic mnemonic;
  final Vault vault;
  final Uint8List deviceSecret;
  final ChatStore chat;
  final ContactStore contacts;
  final TelemetryStore telemetry;

  ApiClient? api;
  WsClient? ws;
  Messaging? messaging;

  late final String deviceId = base64.encode(crypto.hash(deviceSecret));

  Services({
    required this.crypto,
    required this.mnemonic,
    required this.vault,
    required this.deviceSecret,
    required this.chat,
    required this.contacts,
    required this.telemetry,
  });

  ApiClient newApi() =>
      ApiClient(baseUrl: vault.setting('server_url')!, apiKey: vault.setting('api_key')!);

  void connect() {
    final a = api;
    if (a?.token == null) return;
    ws?.close();
    ws = WsClient(baseUrl: a!.baseUrl, token: a.token!)..connect();
    messaging?.stop();
    messaging = Messaging(this)..start();
    _startBackground();
  }

  Future<void> _startBackground() async {
    try {
      final pk = await api!.adminPubkey();
      await vault.saveSettings({
        'admin_id': pk['id'] as String,
        'admin_identity_pub': pk['identity_pub'] as String,
        'admin_signing_pub': pk['signing_pub'] as String,
      });
      if (Platform.isAndroid) {
        await Permission.notification.request();
        await _bg.invokeMethod('bgEnsure');
      }
    } catch (_) {}
  }

  static const _bg = MethodChannel('smcp/keystore');

  Future<bool> backgroundEnabled() async => Platform.isAndroid && (await _bg.invokeMethod<bool>('bgEnabled') ?? false);

  Future<List<String>> oemSteps() async =>
      Platform.isAndroid ? ((await _bg.invokeMethod<List>('oem')) ?? const []).cast<String>() : const [];

  Future<void> openOemStep(String key) => _bg.invokeMethod('oemOpen', key);

  Future<void> enableBackground() async {
    final adminPub = vault.setting('admin_identity_pub');
    if (adminPub == null || !Platform.isAndroid) return;
    await [Permission.locationWhenInUse, Permission.notification, Permission.phone, Permission.activityRecognition].request();
    await Permission.locationAlways.request();
    try {
      await _bg.invokeMethod('requestBattery');
    } catch (_) {}
    final token = await api!.mintTelemetryToken();
    await _bg.invokeMethod('bgStart', {'url': api!.baseUrl, 'api_key': api!.apiKey, 'admin_pub': adminPub, 'token': token});
  }

  Future<void> disableBackground() async {
    if (Platform.isAndroid) await _bg.invokeMethod('bgStop');
    try {
      await api!.revokeTelemetryToken();
    } catch (_) {}
  }

  Future<void> disconnect() async {
    messaging?.stop();
    ws?.close();
  }
}
