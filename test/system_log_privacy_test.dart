import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:serviceku/utils/app_logger.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppLogger.init(await SharedPreferences.getInstance());
    await AppLogger.clear();
    AppLogger.setActiveUser(null);
  });

  test('log akun A tidak terlihat oleh akun B, log sistem terlihat oleh semua', () {
    AppLogger.info('STARTUP', 'Aplikasi dimulai');
    AppLogger.setActiveUser('user-a');
    AppLogger.success('SERVICE_REPO', 'Riwayat akun A tersimpan');
    AppLogger.setActiveUser('user-b');
    AppLogger.success('SERVICE_REPO', 'Riwayat akun B tersimpan');

    final visibleB = AppLogger.visibleEntries.map((e) => e.message).toList();
    expect(visibleB, contains('Riwayat akun B tersimpan'));
    expect(visibleB, contains('Aplikasi dimulai'));
    expect(visibleB, isNot(contains('Riwayat akun A tersimpan')));

    AppLogger.setActiveUser('user-a');
    final visibleA = AppLogger.visibleEntries.map((e) => e.message).toList();
    expect(visibleA, contains('Riwayat akun A tersimpan'));
    expect(visibleA, isNot(contains('Riwayat akun B tersimpan')));
  });

  test('userId eksplisit menandai log login ke akun yang baru masuk', () {
    AppLogger.success('AUTH', 'Login berhasil', userId: 'user-a');
    expect(AppLogger.entries.first.userId, 'user-a');
  });

  test('bersihkan log hanya menghapus log akun aktif dan log sistem', () async {
    AppLogger.setActiveUser('user-a');
    AppLogger.info('GPS', 'Log akun A');
    AppLogger.setActiveUser('user-b');
    AppLogger.info('GPS', 'Log akun B');

    await AppLogger.clearVisible();

    expect(AppLogger.entries.map((e) => e.message), ['Log akun A']);
  });

  test('log lama v1 (gabungan semua akun) dibuang saat init', () async {
    SharedPreferences.setMockInitialValues({
      AppLogger.legacyStorageKey: '[{"id":"x","tag":"AUTH","message":"Login untuk akun: rahasia@gmail.com"}]',
    });
    final prefs = await SharedPreferences.getInstance();
    await AppLogger.clear();
    await AppLogger.init(prefs);

    expect(prefs.containsKey(AppLogger.legacyStorageKey), isFalse);
    expect(AppLogger.entries.any((e) => e.message.contains('rahasia@gmail.com')), isFalse);
  });

  test('userId ikut tersimpan dan dipulihkan', () {
    final entry = LogEntry(
      id: 'log-1',
      timestamp: _fixedTime,
      level: LogLevel.info,
      tag: 'GPS',
      message: 'tes',
      userId: 'user-a',
    );
    expect(LogEntry.fromMap(entry.toMap()).userId, 'user-a');
  });

  test('email disamarkan', () {
    expect(AppLogger.maskEmail('illya@gmail.com'), 'il***@gmail.com');
    expect(AppLogger.maskEmail('a@b.com'), 'a***@b.com');
    expect(AppLogger.maskEmail('bukan-email'), '***');
  });

  test('tag dikelompokkan ke kategori fitur', () {
    LogEntry e(String tag) => LogEntry(
          id: tag,
          timestamp: _fixedTime,
          level: LogLevel.info,
          tag: tag,
          message: '',
        );
    expect(e('AUTH').category, 'Login');
    expect(e('BENGKEL').category, 'Bengkel');
    expect(e('JARAK').category, 'Bengkel');
    expect(e('SERVICE_REPO').category, 'Servis');
    expect(e('PROFILE_REPO').category, 'Motor');
    expect(e('COMPONENT_REPO').category, 'Komponen');
    expect(e('GPS').category, 'GPS');
    expect(e('STARTUP').category, 'Sistem');
  });
}

final DateTime _fixedTime = DateTime(2026, 12, 18, 9);
