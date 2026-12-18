import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';
import 'package:timezone/timezone.dart' as tz;
import '../models/service_history.dart';
import '../utils/app_logger.dart';

/// Penjadwal notifikasi HP untuk pengingat perawatan berdasarkan tanggal.
abstract class ReminderScheduler {
  /// Mendaftarkan (atau mengganti) pengingat untuk satu catatan servis.
  /// Jika catatan sudah selesai, pengingat lama dibatalkan.
  Future<void> schedule(ServiceHistory service);

  Future<void> cancel(String serviceId);

  /// Membatalkan semua pengingat lalu mendaftarkan ulang dari [services].
  Future<void> syncAll(List<ServiceHistory> services);

  Future<void> cancelAll();
}

/// Aturan waktu pengingat (murni, mudah diuji).
class ReminderRules {
  ReminderRules._();

  /// Jam notifikasi muncul pada hari H-2.
  static const int reminderHour = 8;

  /// Saat pengingat dikirim: [ServiceHistory.reminderDaysBefore] hari sebelum
  /// tanggal perawatan, pukul 08.00 waktu setempat.
  static DateTime reminderMoment(DateTime jadwal) {
    final day = DateTime(jadwal.year, jadwal.month, jadwal.day);
    return day
        .subtract(const Duration(days: ServiceHistory.reminderDaysBefore))
        .add(const Duration(hours: reminderHour));
  }

  /// Menentukan kapan notifikasi dijadwalkan, atau null jika tidak perlu
  /// (tidak ada tanggal, atau tanggal perawatan sudah lewat).
  ///
  /// Jika momen H-2 sudah terlewat tetapi perawatan belum lewat (misalnya
  /// tanggal diisi untuk lusa), notifikasi langsung ditampilkan saat disimpan,
  /// kecuali [allowImmediate] false (dipakai saat sinkronisasi ulang agar
  /// pengingat yang sudah lewat tidak muncul lagi setiap aplikasi dibuka).
  static DateTime? fireAt(DateTime? jadwal, DateTime now, {bool allowImmediate = true}) {
    if (jadwal == null) return null;
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(jadwal.year, jadwal.month, jadwal.day);
    if (day.isBefore(today)) return null;
    final moment = reminderMoment(jadwal);
    if (moment.isAfter(now)) return moment;
    if (!allowImmediate) return null;
    return now.add(const Duration(minutes: 1));
  }

  /// true jika hari ini sudah masuk jendela pengingat (H-2 sampai hari H).
  static bool isInReminderWindow(DateTime? jadwal, DateTime now) {
    if (jadwal == null) return false;
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(jadwal.year, jadwal.month, jadwal.day);
    final daysLeft = day.difference(today).inDays;
    return daysLeft >= 0 && daysLeft <= ServiceHistory.reminderDaysBefore;
  }

  static String body(ServiceHistory service) {
    final tanggal = DateFormat('dd MMMM yyyy').format(service.createdAt);
    return 'Jadwal perawatan ${service.jenisServis} pada $tanggal. '
        'Siapkan motor dan jadwalkan ke bengkel.';
  }

  /// ID notifikasi (int positif) yang stabil untuk satu catatan servis.
  static int notificationId(String serviceId) => serviceId.hashCode & 0x7fffffff;
}

/// Implementasi nyata memakai flutter_local_notifications (Android).
/// Di web / lingkungan tes, semua operasi dilewati dengan aman.
class LocalReminderScheduler implements ReminderScheduler {
  LocalReminderScheduler();

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  bool _available = !kIsWeb;

  static const _channel = AndroidNotificationDetails(
    'servisku_pengingat',
    'Pengingat perawatan',
    channelDescription: 'Pengingat 2 hari sebelum tanggal perawatan motor',
    importance: Importance.high,
    priority: Priority.high,
  );

  Future<bool> _ensureInit() async {
    if (!_available) return false;
    if (_initialized) return true;
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        ),
      );
      _initialized = true;
      AppLogger.info('PENGINGAT', 'Layanan notifikasi siap');
      return true;
    } catch (e) {
      // Tidak ada platform plugin (misalnya saat flutter test).
      _available = false;
      AppLogger.warning('PENGINGAT', 'Notifikasi terjadwal tidak tersedia di platform ini', error: e);
      return false;
    }
  }

  @override
  Future<void> schedule(ServiceHistory service) =>
      _schedule(service, userInitiated: true);

  Future<void> _schedule(ServiceHistory service, {required bool userInitiated}) async {
    if (!await _ensureInit()) return;
    final id = ReminderRules.notificationId(service.id);
    try {
      // Saat sinkronisasi ulang jangan cancel: itu juga menghapus notifikasi yang
      // sudah tampil atau yang masih menunggu dikirim.
      if (userInitiated) await _plugin.cancel(id: id);
      final jadwal = service.needsDateReminder ? service.createdAt : null;
      final fireAt = ReminderRules.fireAt(
        jadwal,
        DateTime.now(),
        allowImmediate: userInitiated,
      );
      if (fireAt == null) {
        if (userInitiated) {
          AppLogger.info(
            'PENGINGAT',
            jadwal == null
                ? '"${service.jenisServis}" berstatus Selesai, tidak ada pengingat tanggal'
                : '"${service.jenisServis}": tanggal ${DateFormat('dd MMM yyyy').format(jadwal)} sudah lewat',
          );
        }
        return;
      }

      // Izin notifikasi hanya diminta saat pengguna sendiri mengisi tanggal.
      if (userInitiated) {
        final granted = await _plugin
            .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
            ?.requestNotificationsPermission();
        AppLogger.info('PENGINGAT', 'Izin notifikasi HP: ${granted == false ? 'DITOLAK' : 'diizinkan'}');
      }

      final title = '🔧 Waktunya perawatan ${service.jenisServis}';
      const details = NotificationDetails(android: _channel);

      // Momen H-2 sudah lewat: tampilkan sekarang, tanpa lewat alarm (alarm
      // tidak presisi bisa tertunda lama).
      if (!ReminderRules.reminderMoment(service.createdAt).isAfter(DateTime.now())) {
        await _plugin.show(
          id: id,
          title: title,
          body: ReminderRules.body(service),
          notificationDetails: details,
        );
        AppLogger.success('PENGINGAT', 'Pengingat "${service.jenisServis}" ditampilkan sekarang');
        return;
      }

      // Waktu absolut (UTC) dihitung dari selisih sekarang, sehingga tidak
      // bergantung pada pengaturan zona waktu paket timezone.
      final delay = fireAt.difference(DateTime.now());
      final when = tz.TZDateTime.now(tz.UTC).add(delay);

      await _plugin.zonedSchedule(
        id: id,
        scheduledDate: when,
        notificationDetails: details,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        title: title,
        body: ReminderRules.body(service),
      );
      AppLogger.success(
        'PENGINGAT',
        'Pengingat "${service.jenisServis}" dijadwalkan ${DateFormat('dd MMM yyyy HH:mm').format(fireAt)}',
      );
    } catch (e) {
      AppLogger.warning('PENGINGAT', 'Gagal menjadwalkan pengingat "${service.jenisServis}"', error: e);
    }
  }

  @override
  Future<void> cancel(String serviceId) async {
    if (!await _ensureInit()) return;
    try {
      await _plugin.cancel(id: ReminderRules.notificationId(serviceId));
    } catch (e) {
      AppLogger.warning('PENGINGAT', 'Gagal membatalkan pengingat', error: e);
    }
  }

  @override
  Future<void> syncAll(List<ServiceHistory> services) async {
    if (!await _ensureInit()) return;
    try {
      // Buang hanya jadwal tertunda yang tidak lagi dimiliki akun ini.
      final wanted = {
        for (final s in services)
          if (s.needsDateReminder) ReminderRules.notificationId(s.id),
      };
      for (final pending in await _plugin.pendingNotificationRequests()) {
        if (!wanted.contains(pending.id)) await _plugin.cancel(id: pending.id);
      }
    } catch (e) {
      AppLogger.warning('PENGINGAT', 'Gagal membersihkan pengingat lama', error: e);
    }
    for (final service in services) {
      if (service.needsDateReminder) {
        await _schedule(service, userInitiated: false);
      }
    }
  }

  @override
  Future<void> cancelAll() async {
    if (!await _ensureInit()) return;
    try {
      await _plugin.cancelAll();
    } catch (e) {
      AppLogger.warning('PENGINGAT', 'Gagal membatalkan semua pengingat', error: e);
    }
  }
}

/// Penjadwal kosong untuk tes.
class NoopReminderScheduler implements ReminderScheduler {
  @override
  Future<void> schedule(ServiceHistory service) async {}
  @override
  Future<void> cancel(String serviceId) async {}
  @override
  Future<void> syncAll(List<ServiceHistory> services) async {}
  @override
  Future<void> cancelAll() async {}
}
