import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import 'crypto_exception.dart';
import 'encrypted_payload.dart';

class BaiomyPasswordEncryption {
  BaiomyPasswordEncryption._();

  static final BaiomyPasswordEncryption instance = BaiomyPasswordEncryption._();

  static const String defaultKeyPhrase =
      'crypto_kit_default_phrase_CHANGE_ME_before_prod';

  static const String _aesKeySalt = 'CK_AES_KEY_SALT_v1';
  static const int _keyDerivationIterations = 100000;
  static const int _ivLength = 16;

  late Uint8List _aesKey;
  bool _configured = false;

  void configure({required String keyPhrase}) {
    _aesKey = _deriveKey(keyPhrase);
    _configured = true;
  }

  Uint8List get _key {
    if (!_configured) {
      _aesKey = _deriveKey(defaultKeyPhrase);
      _configured = true;
    }
    return _aesKey;
  }

  EncryptedPayload encrypt(String plainText) {
    if (plainText.isEmpty) {
      throw const CryptoException(message: 'Cannot encrypt an empty string.');
    }
    try {
      final iv = _randomBytes(_ivLength);
      final padded = _pkcs7Pad(utf8.encode(plainText), _ivLength);

      final cipher = CBCBlockCipher(AESEngine())
        ..init(true, ParametersWithIV(KeyParameter(_key), iv));

      final cipherBytes = _processBlocks(cipher, padded);
      final ivBase64 = base64Encode(iv);
      final cipherBase64 = base64Encode(cipherBytes);

      return EncryptedPayload.create(
        iv: ivBase64,
        cipherText: cipherBase64,
        combined: '$ivBase64:$cipherBase64',
      );
    } catch (e, st) {
      throw CryptoException(
        message: 'Encryption failed.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  String decrypt(String combined) {
    if (combined.isEmpty) {
      throw const CryptoException(message: 'Cannot decrypt an empty string.');
    }
    try {
      final payload = EncryptedPayload.fromCombined(combined);
      final iv = Uint8List.fromList(base64Decode(payload.iv));
      final cipherBytes = Uint8List.fromList(base64Decode(payload.cipherText));

      if (iv.length != _ivLength) {
        throw const CryptoException(message: 'Invalid IV length.');
      }

      final cipher = CBCBlockCipher(AESEngine())
        ..init(false, ParametersWithIV(KeyParameter(_key), iv));

      final paddedPlain = _processBlocks(cipher, cipherBytes);
      final plainBytes = _pkcs7Unpad(paddedPlain, _ivLength);
      return utf8.decode(plainBytes);
    } on CryptoException {
      rethrow;
    } on ArgumentError catch (e) {
      throw CryptoException(message: e.message.toString(), cause: e);
    } catch (e, st) {
      throw CryptoException(
        message:
            'Decryption failed. '
            'The key may be wrong or the data has been tampered with.',
        cause: e,
        stackTrace: st,
      );
    }
  }

  String encryptToString(String plainText) => encrypt(plainText).combined;

  bool isValidPayload(String value) {
    final parts = value.split(':');
    if (parts.length != 2) return false;
    try {
      base64Decode(parts[0]);
      base64Decode(parts[1]);
      return parts[0].isNotEmpty && parts[1].isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Uint8List _deriveKey(String passphrase) {
    return _pbkdf2(
      password: passphrase,
      salt: utf8.encode(_aesKeySalt),
      iterations: _keyDerivationIterations,
      keyLength: 32,
    );
  }

  Uint8List _pbkdf2({
    required String password,
    required List<int> salt,
    required int iterations,
    required int keyLength,
  }) {
    final params = Pbkdf2Parameters(
      Uint8List.fromList(salt),
      iterations,
      keyLength,
    );
    final kdf = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))..init(params);
    return kdf.process(Uint8List.fromList(utf8.encode(password)));
  }

  Uint8List _randomBytes(int length) {
    final rng = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(length, (_) => rng.nextInt(256)),
    );
  }

  Uint8List _processBlocks(BlockCipher cipher, Uint8List input) {
    final blockSize = cipher.blockSize;
    if (input.length % blockSize != 0) {
      throw const CryptoException(message: 'Invalid cipher block alignment.');
    }
    final output = Uint8List(input.length);
    for (var offset = 0; offset < input.length; offset += blockSize) {
      cipher.processBlock(input, offset, output, offset);
    }
    return output;
  }

  Uint8List _pkcs7Pad(List<int> data, int blockSize) {
    final padLen = blockSize - (data.length % blockSize);
    final out = Uint8List(data.length + padLen);
    out.setAll(0, data);
    out.fillRange(data.length, out.length, padLen);
    return out;
  }

  Uint8List _pkcs7Unpad(Uint8List data, int blockSize) {
    if (data.isEmpty || data.length % blockSize != 0) {
      throw const CryptoException(message: 'Invalid padded data length.');
    }
    final padLen = data.last;
    if (padLen == 0 || padLen > blockSize) {
      throw const CryptoException(message: 'Invalid PKCS7 padding.');
    }
    for (var i = data.length - padLen; i < data.length; i++) {
      if (data[i] != padLen) {
        throw const CryptoException(message: 'Invalid PKCS7 padding bytes.');
      }
    }
    return Uint8List.sublistView(data, 0, data.length - padLen);
  }
}
