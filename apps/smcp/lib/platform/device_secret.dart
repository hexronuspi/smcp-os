import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class DeviceSecret {
  static const _ch = MethodChannel('smcp/keystore');
  static final _rand = Random.secure();

  static Future<Uint8List> get() async {
    try {
      final b64 = await _ch.invokeMethod<String>('deviceSecret');
      return base64.decode(b64!);
    } on MissingPluginException {
      return _fileFallback();
    } on PlatformException {
      return _fileFallback();
    }
  }

  static Future<Uint8List> _fileFallback() async {
    final dir = await getApplicationSupportDirectory();
    final f = File(p.join(dir.path, 'device.secret'));
    if (await f.exists()) return f.readAsBytes();
    final s = Uint8List.fromList(List.generate(32, (_) => _rand.nextInt(256)));
    await f.writeAsBytes(s, flush: true);
    return s;
  }
}
