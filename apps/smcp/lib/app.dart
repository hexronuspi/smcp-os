import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

import 'core_crypto/crypto.dart';
import 'core_crypto/mnemonic.dart';
import 'core_storage/chat_store.dart';
import 'core_storage/contact_store.dart';
import 'core_storage/db.dart';
import 'core_storage/telemetry_store.dart';
import 'core_storage/vault.dart';
import 'platform/device_secret.dart';
import 'nav.dart';
import 'services.dart';
import 'ui/home_screen.dart';
import 'ui/setup_screen.dart';
import 'ui/theme.dart';
import 'ui/unlock_screen.dart';

Future<Database> _openAppDb() async {
  late DatabaseFactory factory;
  if (Platform.isAndroid || Platform.isIOS) {
    factory = sqflite.databaseFactory;
  } else {
    sqfliteFfiInit();
    factory = databaseFactoryFfi;
  }
  final dir = await getApplicationSupportDirectory();
  return openDb(factory, p.join(dir.path, 'smcp.db'));
}

class SmcpApp extends StatelessWidget {
  const SmcpApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'SMCP',
        debugShowCheckedModeBanner: false,
        navigatorKey: navigatorKey,
        theme: buildTheme(),
        home: const _Boot(),
      );
}

class _Boot extends StatefulWidget {
  const _Boot();

  @override
  State<_Boot> createState() => _BootState();
}

enum _Phase { loading, setup, locked, ready }

class _BootState extends State<_Boot> {
  _Phase _phase = _Phase.loading;
  Services? _services;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final crypto = await AppCrypto.init();
    final mnemonic = await Mnemonic.load();
    final db = await _openAppDb();
    final vault = Vault(crypto, mnemonic, db);
    final deviceSecret = await DeviceSecret.get();
    _services = Services(
      crypto: crypto,
      mnemonic: mnemonic,
      vault: vault,
      deviceSecret: deviceSecret,
      chat: ChatStore(db, vault),
      contacts: ContactStore(db),
      telemetry: TelemetryStore(db),
    );
    final initialized = await vault.isInitialized();
    if (!mounted) return;
    setState(() => _phase = initialized ? _Phase.locked : _Phase.setup);
  }

  void _ready() {
    _services!.connect();
    setState(() => _phase = _Phase.ready);
  }

  void _lock() {
    _services!.disconnect();
    _services!.vault.lock();
    setState(() => _phase = _Phase.locked);
  }

  @override
  Widget build(BuildContext context) {
    final s = _services;
    return switch (_phase) {
      _Phase.loading => const Scaffold(body: Center(child: CircularProgressIndicator(color: Palette.black))),
      _Phase.setup => SetupScreen(services: s!, onDone: _ready),
      _Phase.locked => UnlockScreen(services: s!, onUnlocked: _ready),
      _Phase.ready => HomeScreen(services: s!, onLock: _lock),
    };
  }
}
