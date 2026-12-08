import 'dart:convert';
import 'dart:typed_data';

import 'package:sodium_libs/sodium_libs_sumo.dart';

export 'package:sodium_libs/sodium_libs_sumo.dart' show SecureKey, KeyPair;

class Identity {
  final KeyPair box;
  final KeyPair sign;
  const Identity(this.box, this.sign);
}

class Sealed {
  final Uint8List cipher;
  final Uint8List nonce;
  const Sealed(this.cipher, this.nonce);
}

class AppCrypto {
  final SodiumSumo _s;
  const AppCrypto._(this._s);

  static Future<AppCrypto> init() async => AppCrypto._(await SodiumSumoInit.init());

  static AppCrypto fromSodium(SodiumSumo s) => AppCrypto._(s);

  Aead get _aead => _s.crypto.aeadXChaCha20Poly1305IETF;

  Identity generateIdentity() =>
      Identity(_s.crypto.box.keyPair(), _s.crypto.sign.keyPair());

  SecureKey randomKey() => _aead.keygen();

  SecureKey secureKeyFromBytes(Uint8List b) => SecureKey.fromList(_s, b);

  KeyPair keyPairFrom(Uint8List pub, Uint8List secret) =>
      KeyPair(publicKey: pub, secretKey: SecureKey.fromList(_s, secret));

  Uint8List randomBytes(int n) => _s.randombytes.buf(n);

  Uint8List hash(Uint8List data) => _s.crypto.genericHash(message: data);

  int get saltBytes => _s.crypto.pwhash.saltBytes;
  int get nonceBytes => _aead.nonceBytes;

  Uint8List newSalt() => _s.randombytes.buf(saltBytes);

  SecureKey deriveKey(String passphrase, Uint8List salt) => _s.crypto.pwhash(
        outLen: _aead.keyBytes,
        password: Int8List.fromList(utf8.encode(passphrase)),
        salt: salt,
        opsLimit: _s.crypto.pwhash.opsLimitModerate,
        memLimit: _s.crypto.pwhash.memLimitModerate,
      );

  Sealed encrypt(Uint8List data, SecureKey key, {Uint8List? aad}) {
    final nonce = _s.randombytes.buf(_aead.nonceBytes);
    return Sealed(
      _aead.encrypt(message: data, additionalData: aad, nonce: nonce, key: key),
      nonce,
    );
  }

  Uint8List decrypt(Sealed box, SecureKey key, {Uint8List? aad}) => _aead.decrypt(
        cipherText: box.cipher,
        additionalData: aad,
        nonce: box.nonce,
        key: key,
      );

  Uint8List sealTo(Uint8List data, Uint8List recipientPub) =>
      _s.crypto.box.seal(message: data, publicKey: recipientPub);

  Uint8List sealOpen(Uint8List cipher, KeyPair recipient) => _s.crypto.box.sealOpen(
        cipherText: cipher,
        publicKey: recipient.publicKey,
        secretKey: recipient.secretKey,
      );

  Future<T> openIsolated<T, A>(
          List<Uint8List> ciphers, KeyPair recipient, A arg, T Function(List<Map<String, dynamic>?>, A) f) =>
      _s.runIsolated((s, _, kp) => f(_openAll(s, ciphers, kp.first), arg), keyPairs: [recipient]);

  Uint8List wrapKey(SecureKey key, String passphrase, Uint8List salt) {
    final dk = deriveKey(passphrase, salt);
    final sealed = key.runUnlockedSync((raw) => encrypt(Uint8List.fromList(raw), dk));
    dk.dispose();
    return Uint8List.fromList([...salt, ...sealed.nonce, ...sealed.cipher]);
  }

  SecureKey unwrapKey(Uint8List blob, String passphrase) {
    final salt = blob.sublist(0, saltBytes);
    final nonce = blob.sublist(saltBytes, saltBytes + nonceBytes);
    final cipher = blob.sublist(saltBytes + nonceBytes);
    final dk = deriveKey(passphrase, salt);
    final raw = decrypt(Sealed(cipher, nonce), dk);
    dk.dispose();
    return SecureKey.fromList(_s, raw);
  }

  Uint8List sign(Uint8List data, SecureKey signSecret) =>
      _s.crypto.sign.detached(message: data, secretKey: signSecret);

  bool verify(Uint8List data, Uint8List sig, Uint8List signPub) =>
      _s.crypto.sign.verifyDetached(signature: sig, message: data, publicKey: signPub);
}

List<Map<String, dynamic>?> _openAll(Sodium s, List<Uint8List> ciphers, KeyPair kp) => [
      for (final c in ciphers) _openJson(s, c, kp),
    ];

Map<String, dynamic>? _openJson(Sodium s, Uint8List c, KeyPair kp) {
  try {
    return jsonDecode(utf8.decode(
        s.crypto.box.sealOpen(cipherText: c, publicKey: kp.publicKey, secretKey: kp.secretKey))) as Map<String, dynamic>;
  } catch (_) {
    return null;
  }
}
