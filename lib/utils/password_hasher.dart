import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Hash kata sandi untuk akun lokal (mode offline).
///
/// Kata sandi tidak pernah disimpan apa adanya: yang disimpan hanya salt acak dan
/// hasil SHA-256 berulang (key stretching) dari salt + kata sandi.
class PasswordHasher {
  const PasswordHasher._();

  static const int _iterations = 10000;

  static String generateSalt() {
    final rnd = Random.secure();
    final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));
    return base64Url.encode(bytes);
  }

  static String hash(String password, String salt) {
    var digest = sha256.convert(utf8.encode('$salt:$password')).bytes;
    for (var i = 1; i < _iterations; i++) {
      digest = sha256.convert([...digest, ...utf8.encode(salt)]).bytes;
    }
    return base64Url.encode(digest);
  }

  /// Membuat data kata sandi yang aman untuk disimpan: {'salt': ..., 'passwordHash': ...}
  static Map<String, String> createRecord(String password) {
    final salt = generateSalt();
    return {'salt': salt, 'passwordHash': hash(password, salt)};
  }

  /// Memeriksa kata sandi terhadap data akun tersimpan.
  static bool verify(Map<String, dynamic> userMap, String password) {
    final salt = userMap['salt']?.toString();
    final stored = userMap['passwordHash']?.toString();
    if (salt == null || stored == null) return false;
    return _constantTimeEquals(hash(password, salt), stored);
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}
