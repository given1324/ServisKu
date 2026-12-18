import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serviceku/models/service_history.dart';
import 'package:serviceku/providers/service_provider.dart';
import 'package:serviceku/repositories/service_repository.dart';
import 'package:serviceku/services/reminder_scheduler.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingScheduler implements ReminderScheduler {
  final List<String> scheduled = [];
  final List<String> cancelled = [];
  int cancelAllCount = 0;
  List<ServiceHistory> lastSync = [];

  @override
  Future<void> schedule(ServiceHistory service) async => scheduled.add(service.id);
  @override
  Future<void> cancel(String serviceId) async => cancelled.add(serviceId);
  @override
  Future<void> syncAll(List<ServiceHistory> services) async => lastSync = services;
  @override
  Future<void> cancelAll() async => cancelAllCount++;
}

ServiceHistory _servis(String id, {DateTime? jadwal}) => ServiceHistory(
      id: id,
      jenisServis: 'Ganti Oli',
      odometer: 2500,
      totalBiaya: 65000,
      status: 'Selesai',
      createdAt: DateTime(2026, 12, 1),
      jadwalBerikutnya: jadwal,
    );

void main() {
  group('Aturan waktu pengingat H-2', () {
    test('pengingat jatuh 2 hari sebelum tanggal perawatan pukul 08.00', () {
      final moment = ReminderRules.reminderMoment(DateTime(2026, 12, 20));
      expect(moment, DateTime(2026, 12, 18, 8));
    });

    test('melintasi pergantian bulan', () {
      expect(ReminderRules.reminderMoment(DateTime(2026, 3, 1)), DateTime(2026, 2, 27, 8));
    });

    test('tanggal masih jauh: dijadwalkan pada momen H-2', () {
      final now = DateTime(2026, 12, 10, 9);
      expect(ReminderRules.fireAt(DateTime(2026, 12, 20), now), DateTime(2026, 12, 18, 8));
    });

    test('tanggal tinggal 1 hari: dikirim 1 menit setelah disimpan', () {
      final now = DateTime(2026, 12, 19, 10);
      expect(ReminderRules.fireAt(DateTime(2026, 12, 20), now), now.add(const Duration(minutes: 1)));
    });

    test('sinkronisasi ulang tidak memunculkan pengingat yang sudah lewat', () {
      final now = DateTime(2026, 12, 19, 10);
      expect(ReminderRules.fireAt(DateTime(2026, 12, 20), now, allowImmediate: false), isNull);
    });

    test('tanggal sudah lewat atau kosong: tidak dijadwalkan', () {
      final now = DateTime(2026, 12, 21, 10);
      expect(ReminderRules.fireAt(DateTime(2026, 12, 20), now), isNull);
      expect(ReminderRules.fireAt(null, now), isNull);
    });

    test('hari H masih dijadwalkan (belum lewat)', () {
      final now = DateTime(2026, 12, 20, 6);
      expect(ReminderRules.fireAt(DateTime(2026, 12, 20), now), isNotNull);
    });

    test('jendela pengingat: H-2 sampai hari H', () {
      final jadwal = DateTime(2026, 12, 20);
      expect(ReminderRules.isInReminderWindow(jadwal, DateTime(2026, 12, 17, 23)), isFalse);
      expect(ReminderRules.isInReminderWindow(jadwal, DateTime(2026, 12, 18, 0, 1)), isTrue);
      expect(ReminderRules.isInReminderWindow(jadwal, DateTime(2026, 12, 20, 12)), isTrue);
      expect(ReminderRules.isInReminderWindow(jadwal, DateTime(2026, 12, 21)), isFalse);
      expect(ReminderRules.isInReminderWindow(null, DateTime(2026, 12, 18)), isFalse);
    });

    test('ID notifikasi stabil dan positif', () {
      expect(ReminderRules.notificationId('abc'), ReminderRules.notificationId('abc'));
      expect(ReminderRules.notificationId('abc'), isNonNegative);
    });
  });

  group('Model ServiceHistory', () {
    test('tanggal perawatan berikutnya ikut tersimpan dan dipulihkan', () {
      final item = _servis('a', jadwal: DateTime(2026, 12, 25));
      expect(ServiceHistory.fromMap(item.toMap()).jadwalBerikutnya, DateTime(2026, 12, 25));
    });

    test('data lama tanpa tanggal tetap terbaca', () {
      final map = _servis('a').toMap();
      expect(map.containsKey('jadwalBerikutnya'), isFalse);
      expect(ServiceHistory.fromMap(map).jadwalBerikutnya, isNull);
    });

    test('copyWith mempertahankan, mengganti, dan menghapus tanggal', () {
      final item = _servis('a', jadwal: DateTime(2026, 12, 25));
      expect(item.copyWith(status: 'Selesai').jadwalBerikutnya, DateTime(2026, 12, 25));
      expect(item.copyWith(jadwalBerikutnya: DateTime(2027)).jadwalBerikutnya, DateTime(2027));
      expect(item.copyWith(clearJadwalBerikutnya: true).jadwalBerikutnya, isNull);
    });
  });

  group('Kolom Supabase jadwal_berikutnya', () {
    test('tanggal dikirim sebagai yyyy-MM-dd, kosong sebagai null', () {
      expect(ServiceRepository.toCloudDate(DateTime(2027, 1, 5)), '2027-01-05');
      expect(ServiceRepository.toCloudDate(null), isNull);
    });

    test('baris cloud dibaca kembali menjadi tanggal', () {
      final item = ServiceRepository.mapCloudRowToHistory({
        'id': 'c1',
        'jenis_servis': 'Ganti Oli',
        'jadwal_berikutnya': '2027-01-05',
      });
      expect(item.jadwalBerikutnya, DateTime(2027, 1, 5));
    });

    test('baris cloud tanpa tanggal tetap terbaca', () {
      final item = ServiceRepository.mapCloudRowToHistory(
          {'id': 'c2', 'jenis_servis': 'Ganti Oli', 'jadwal_berikutnya': null});
      expect(item.jadwalBerikutnya, isNull);
    });
  });

  group('Penjadwalan lewat provider', () {
    Future<(ProviderContainer, _RecordingScheduler)> setup() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final fake = _RecordingScheduler();
      final c = ProviderContainer(overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        reminderSchedulerProvider.overrideWithValue(fake),
      ]);
      await c.read(authProvider.future);
      await c.read(serviceHistoryProvider.future);
      return (c, fake);
    }

    test('tambah, ubah, dan hapus servis menjadwalkan / membatalkan pengingat', () async {
      final (c, fake) = await setup();
      final notifier = c.read(serviceHistoryProvider.notifier);
      final item = _servis('s1', jadwal: DateTime.now().add(const Duration(days: 30)));

      await notifier.addService(item);
      expect(fake.scheduled, ['s1']);

      await notifier.updateService(item.copyWith(clearJadwalBerikutnya: true));
      expect(fake.scheduled, ['s1', 's1']);

      await notifier.deleteService('s1');
      expect(fake.cancelled, ['s1']);
      c.dispose();
    });

    test('logout membatalkan semua pengingat di HP', () async {
      final (c, fake) = await setup();
      await c.read(authProvider.notifier).logout();
      expect(fake.cancelAllCount, 1);
      c.dispose();
    });

    test('masuk H-2 memunculkan notifikasi di daftar aplikasi, tanpa duplikat', () async {
      final (c, _) = await setup();
      final soon = DateTime.now().add(const Duration(days: 2));
      await c.read(serviceHistoryProvider.notifier).addService(_servis('s2', jadwal: soon));

      var notifs = await c.read(notificationProvider.future);
      expect(notifs.where((n) => n.id.startsWith('notif-date-s2')).length, 1);

      // evaluasi ulang (mis. ubah catatan) tidak menggandakan notifikasi
      final history = await c.read(serviceHistoryProvider.future);
      await c.read(notificationProvider.notifier).evaluateServiceReminders(
            history,
            const [],
            onlyDateReminders: true,
          );
      notifs = await c.read(notificationProvider.future);
      expect(notifs.where((n) => n.id.startsWith('notif-date-s2')).length, 1);
      c.dispose();
    });

    test('tanggal masih jauh tidak memunculkan notifikasi di aplikasi', () async {
      final (c, _) = await setup();
      final far = DateTime.now().add(const Duration(days: 30));
      await c.read(serviceHistoryProvider.notifier).addService(_servis('s3', jadwal: far));
      final notifs = await c.read(notificationProvider.future);
      expect(notifs.where((n) => n.id.startsWith('notif-date-')), isEmpty);
      c.dispose();
    });
  });
}
