import 'package:shared_preferences/shared_preferences.dart';

/// Kunci penyimpanan lokal yang dipisah per akun, agar data akun satu tidak
/// terbaca oleh akun lain di perangkat yang sama.
class UserScopedStorage {
  const UserScopedStorage._();

  /// Tanpa [userKey] (mis. di unit test) kunci lama dipakai apa adanya.
  static String key(String baseKey, String? userKey) =>
      (userKey == null || userKey.isEmpty) ? baseKey : '${baseKey}__$userKey';

  /// Memindahkan data versi lama (satu kunci untuk semua akun) ke kunci milik akun
  /// yang pertama kali login setelah pembaruan, lalu menghapus kunci lama.
  static Future<void> migrateLegacy(
    SharedPreferences prefs,
    String baseKey,
    String? userKey,
  ) async {
    if (userKey == null || userKey.isEmpty) return;
    final legacy = prefs.getString(baseKey);
    if (legacy == null) return;
    final scoped = key(baseKey, userKey);
    if (!prefs.containsKey(scoped)) {
      await prefs.setString(scoped, legacy);
    }
    await prefs.remove(baseKey);
  }
}
