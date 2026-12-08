import 'dart:convert';
import 'dart:typed_data';

import 'package:sqflite_common/sqlite_api.dart';

import '../core_crypto/crypto.dart';
import '../core_crypto/mnemonic.dart';

class CreateResult {
  final List<String> words;
  final Uint8List recoveryBlob;
  const CreateResult(this.words, this.recoveryBlob);
}

String _e(Uint8List b) => base64.encode(b);
Uint8List _d(Object s) => base64.decode(s as String);

class Vault {
  final AppCrypto _c;
  final Mnemonic _mn;
  final Database _db;

  SecureKey? _mk;
  Identity? _identity;
  Map<String, String> _settings = {};

  Vault(this._c, this._mn, this._db);

  bool get isUnlocked => _mk != null;
  Identity get identity => _identity!;
  String? setting(String key) => _settings[key];

  Future<bool> isInitialized() async => (await _get('pin_blob')) != null;

  String _pass(String pin, Uint8List device) => '$pin:${_e(device)}';

  Future<CreateResult> create({
    required String pin,
    required Uint8List deviceSecret,
    required Identity identity,
    required Map<String, String> settings,
  }) async {
    final mk = _c.randomKey();
    await _put('pin_blob', _c.wrapKey(mk, _pass(pin, deviceSecret), _c.newSalt()));
    await _storeIdentity(identity, mk);
    await _putEnc('settings', utf8.encode(jsonEncode(settings)), mk);
    final words = _mn.generate(_c.randomBytes(_mn.randomBytesNeeded));
    final blob = _buildRecovery(mk, identity, words);
    _mk = mk;
    _identity = identity;
    _settings = {...settings};
    return CreateResult(words, blob);
  }

  Future<bool> unlock(String pin, Uint8List deviceSecret) async {
    final pb = await _get('pin_blob');
    if (pb == null) return false;
    try {
      _mk = _c.unwrapKey(pb, _pass(pin, deviceSecret));
    } catch (_) {
      return false;
    }
    _identity = await _loadIdentity(_mk!);
    _settings = await _loadSettings(_mk!);
    return true;
  }

  Future<bool> recover({
    required List<String> words,
    required Uint8List deviceSecret,
    required String newPin,
    required Uint8List recoveryBlob,
  }) async {
    final p = jsonDecode(utf8.decode(recoveryBlob)) as Map<String, dynamic>;
    SecureKey mk;
    try {
      mk = _c.unwrapKey(_d(p['mk_wrap']), _mn.normalize(words));
    } catch (_) {
      return false;
    }
    final bundle = jsonDecode(utf8.decode(
            _c.decrypt(Sealed(_d(p['id_cipher']), _d(p['id_nonce'])), mk)))
        as Map<String, dynamic>;
    final identity = Identity(
      _c.keyPairFrom(_d(bundle['box_pub']), _d(bundle['box_sec'])),
      _c.keyPairFrom(_d(bundle['sign_pub']), _d(bundle['sign_sec'])),
    );
    await _storeIdentity(identity, mk);
    await _put('pin_blob', _c.wrapKey(mk, _pass(newPin, deviceSecret), _c.newSalt()));
    _mk = mk;
    _identity = identity;
    _settings = {};
    return true;
  }

  Future<void> saveSettings(Map<String, String> settings) async {
    _settings = {..._settings, ...settings};
    await _putEnc('settings', utf8.encode(jsonEncode(_settings)), _mk!);
  }

  Uint8List sign(Uint8List data) => _c.sign(data, _identity!.sign.secretKey);
  Uint8List signLogin(Uint8List nonce) => sign(nonce);

  Sealed encryptData(Uint8List data) => _c.encrypt(data, _mk!);
  Uint8List decryptData(Sealed box) => _c.decrypt(box, _mk!);

  void lock() {
    _mk?.dispose();
    _mk = null;
    _identity = null;
    _settings = {};
  }

  Uint8List _buildRecovery(SecureKey mk, Identity id, List<String> words) {
    final mkWrap = _c.wrapKey(mk, _mn.normalize(words), _c.newSalt());
    final bundle = jsonEncode({
      'box_pub': _e(id.box.publicKey),
      'box_sec': _e(id.box.secretKey.extractBytes()),
      'sign_pub': _e(id.sign.publicKey),
      'sign_sec': _e(id.sign.secretKey.extractBytes()),
    });
    final sealed = _c.encrypt(utf8.encode(bundle), mk);
    return utf8.encode(jsonEncode({
      'mk_wrap': _e(mkWrap),
      'id_nonce': _e(sealed.nonce),
      'id_cipher': _e(sealed.cipher),
    }));
  }

  Future<void> _storeIdentity(Identity id, SecureKey mk) async {
    await _putEnc('id_box_sec', id.box.secretKey.extractBytes(), mk);
    await _put('id_box_pub', id.box.publicKey);
    await _putEnc('id_sign_sec', id.sign.secretKey.extractBytes(), mk);
    await _put('id_sign_pub', id.sign.publicKey);
  }

  Future<Identity> _loadIdentity(SecureKey mk) async => Identity(
        _c.keyPairFrom((await _get('id_box_pub'))!, await _getEnc('id_box_sec', mk)),
        _c.keyPairFrom((await _get('id_sign_pub'))!, await _getEnc('id_sign_sec', mk)),
      );

  Future<Map<String, String>> _loadSettings(SecureKey mk) async {
    final raw = await _get('settings');
    if (raw == null) return {};
    return Map<String, String>.from(jsonDecode(utf8.decode(await _getEnc('settings', mk))));
  }

  Future<Uint8List?> _get(String k) async {
    final rows = await _db.query('vault', columns: ['v'], where: 'k=?', whereArgs: [k], limit: 1);
    return rows.isEmpty ? null : rows.first['v'] as Uint8List;
  }

  Future<void> _put(String k, Uint8List v) =>
      _db.insert('vault', {'k': k, 'v': v}, conflictAlgorithm: ConflictAlgorithm.replace);

  Future<void> _putEnc(String k, List<int> data, SecureKey mk) {
    final s = _c.encrypt(Uint8List.fromList(data), mk);
    return _put(k, Uint8List.fromList([...s.nonce, ...s.cipher]));
  }

  Future<Uint8List> _getEnc(String k, SecureKey mk) async {
    final raw = (await _get(k))!;
    final n = _c.nonceBytes;
    return _c.decrypt(Sealed(raw.sublist(n), raw.sublist(0, n)), mk);
  }
}
