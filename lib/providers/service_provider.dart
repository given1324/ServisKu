import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/service_history.dart';
import '../models/service_component.dart';
import '../models/vehicle_info.dart';
import '../models/user_model.dart';
import '../models/service_notification.dart';
import '../models/workshop_model.dart';
import '../repositories/profile_repository.dart';
import '../repositories/service_repository.dart';
import '../services/api_service.dart';
import '../services/gps_helper.dart';
import '../services/reminder_scheduler.dart';
import '../services/supabase_service.dart';
import '../utils/app_logger.dart';
import '../utils/component_calculator.dart';
import '../utils/password_hasher.dart';
import '../utils/user_scoped_storage.dart';

// Provider untuk instance SharedPreferences opsional (dapat di-override di main/test)
final sharedPreferencesProvider = Provider<SharedPreferences?>((ref) {
  return null;
});

// Provider untuk instance ApiService opsional (dapat di-override di test dengan mock http client)
final apiServiceProvider = Provider<ApiService?>((ref) {
  return null;
});

// ID akun yang sedang login. Semua data (riwayat, komponen, motor, notifikasi) bergantung
// pada provider ini, sehingga otomatis dimuat ulang ketika pengguna logout / ganti akun.
final currentUserIdProvider = Provider<String?>((ref) {
  return ref.watch(authProvider.select((auth) => auth.value?.id));
});

// Provider khusus untuk ProfileRepository (request API & penyimpanan profil kendaraan)
final profileRepositoryProvider = Provider<ProfileRepository>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  final userId = ref.watch(currentUserIdProvider);
  return ProfileRepository(prefs: prefs, userKey: userId);
});

// Provider untuk ServiceRepository yang menghubungkan Notifier ke Backend API & local cache
final serviceRepositoryProvider = Provider<ServiceRepository>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  final api = ref.watch(apiServiceProvider);
  final profileRepo = ref.watch(profileRepositoryProvider);
  final userId = ref.watch(currentUserIdProvider);
  return ServiceRepository(
    prefs: prefs,
    apiService: api,
    profileRepository: profileRepo,
    userKey: userId,
  );
});

// Penjadwal notifikasi HP untuk pengingat perawatan (H-2). Di tes dapat di-override.
final reminderSchedulerProvider = Provider<ReminderScheduler>((ref) {
  return LocalReminderScheduler();
});

// AsyncNotifier untuk mengelola state data riwayat servis
class ServiceHistoryNotifier extends AsyncNotifier<List<ServiceHistory>> {
  @override
  Future<List<ServiceHistory>> build() async {
    ref.watch(serviceRepositoryProvider);
    final list = await _fetchData();
    // Daftarkan ulang pengingat milik akun ini (juga membuang milik akun sebelumnya).
    await ref.read(reminderSchedulerProvider).syncAll(list);
    // Jika sudah masuk H-2 sampai hari H, tampilkan juga di daftar notifikasi aplikasi.
    if (list.any((e) => e.needsDateReminder)) {
      await ref.read(notificationProvider.future);
      await ref.read(notificationProvider.notifier).evaluateServiceReminders(
            list,
            const [],
            onlyDateReminders: true,
          );
    }
    return list;
  }

  Future<List<ServiceHistory>> _fetchData() async {
    final repository = ref.read(serviceRepositoryProvider);
    return await repository.fetchServiceHistory();
  }

  // Fungsi untuk merefresh/memuat ulang data dari local persistence
  Future<void> refreshData() async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(() => _fetchData());
  }

  // Fungsi untuk menambah data servis (Create)
  Future<void> addService(ServiceHistory service) async {
    final repository = ref.read(serviceRepositoryProvider);
    await repository.addServiceHistory(service);
    await ref.read(reminderSchedulerProvider).schedule(service);
    
    // Update local state secara reaktif tanpa menduplikasi data
    List<ServiceHistory> updatedHistory;
    if (state.hasValue) {
      final currentList = state.value!.where((e) => e.id != service.id).toList();
      updatedHistory = [service, ...currentList];
      state = AsyncValue.data(updatedHistory);
    } else {
      ref.invalidateSelf();
      updatedHistory = [service];
    }

    // Evaluasi dan kirim notifikasi pengingat servis secara otomatis
    final components = ref.read(serviceComponentsProvider).value ?? ServiceComponent.defaultPresets;
    await ref.read(notificationProvider.notifier).evaluateServiceReminders(
          updatedHistory,
          components,
          newlyAddedService: service,
        );
  }

  // Fungsi untuk memperbarui data servis (Update)
  Future<void> updateService(ServiceHistory service) async {
    final repository = ref.read(serviceRepositoryProvider);
    await repository.updateServiceHistory(service);
    await ref.read(reminderSchedulerProvider).schedule(service);
    
    List<ServiceHistory> updatedHistory;
    if (state.hasValue) {
      updatedHistory = state.value!.map((e) => e.id == service.id ? service : e).toList();
      state = AsyncValue.data(updatedHistory);
    } else {
      ref.invalidateSelf();
      updatedHistory = [service];
    }

    final components = ref.read(serviceComponentsProvider).value ?? ServiceComponent.defaultPresets;
    await ref.read(notificationProvider.notifier).evaluateServiceReminders(
          updatedHistory,
          components,
        );
  }

  // Fungsi untuk menghapus data servis (Delete)
  Future<void> deleteService(String id) async {
    final repository = ref.read(serviceRepositoryProvider);
    await repository.deleteServiceHistory(id);
    await ref.read(reminderSchedulerProvider).cancel(id);
    
    if (state.hasValue) {
      final updatedList = state.value!.where((e) => e.id != id).toList();
      state = AsyncValue.data(updatedList);
    } else {
      ref.invalidateSelf();
    }
  }
}

// Provider untuk ServiceHistoryNotifier
final serviceHistoryProvider = AsyncNotifierProvider<ServiceHistoryNotifier, List<ServiceHistory>>(() {
  return ServiceHistoryNotifier();
});

// AsyncNotifier untuk profil kendaraan (motor)
class VehicleInfoNotifier extends AsyncNotifier<VehicleInfo> {
  @override
  Future<VehicleInfo> build() async {
    final repository = ref.watch(serviceRepositoryProvider);
    return await repository.fetchVehicleInfo();
  }

  // Fungsi untuk memperbarui data motor
  Future<void> updateVehicleInfo(VehicleInfo newInfo) async {
    final repository = ref.read(serviceRepositoryProvider);
    await repository.saveVehicleInfo(newInfo);
    state = AsyncValue.data(newInfo);
  }
}

// Provider untuk VehicleInfoNotifier
final vehicleInfoProvider = AsyncNotifierProvider<VehicleInfoNotifier, VehicleInfo>(() {
  return VehicleInfoNotifier();
});

// AsyncNotifier untuk daftar komponen servis berkala
class ServiceComponentsNotifier extends AsyncNotifier<List<ServiceComponent>> {
  @override
  Future<List<ServiceComponent>> build() async {
    final repository = ref.watch(serviceRepositoryProvider);
    return await repository.fetchComponents();
  }

  // Tambah komponen servis baru
  Future<void> addComponent(ServiceComponent component) async {
    final repository = ref.read(serviceRepositoryProvider);
    await repository.addComponent(component);
    if (state.hasValue) {
      final current = state.value!.where((e) => e.id != component.id).toList();
      state = AsyncValue.data([...current, component]);
    } else {
      ref.invalidateSelf();
    }
  }

  // Update komponen servis
  Future<void> updateComponent(ServiceComponent component) async {
    final repository = ref.read(serviceRepositoryProvider);
    await repository.updateComponent(component);
    if (state.hasValue) {
      final updated = state.value!.map((e) => e.id == component.id ? component : e).toList();
      state = AsyncValue.data(updated);
    } else {
      ref.invalidateSelf();
    }
  }

  // Hapus komponen servis
  Future<void> deleteComponent(String id) async {
    final repository = ref.read(serviceRepositoryProvider);
    await repository.deleteComponent(id);
    if (state.hasValue) {
      final updated = state.value!.where((e) => e.id != id).toList();
      state = AsyncValue.data(updated);
    } else {
      ref.invalidateSelf();
    }
  }
}

// Provider untuk ServiceComponentsNotifier
final serviceComponentsProvider = AsyncNotifierProvider<ServiceComponentsNotifier, List<ServiceComponent>>(() {
  return ServiceComponentsNotifier();
});

// =============================================================================
// ADVANCE FEATURE 1: AUTHENTICATION (Supabase Auth & Sesi Pengguna)
// =============================================================================
class AuthNotifier extends AsyncNotifier<UserModel?> {
  static const String authStorageKey = 'servisku_auth_user_v1';
  static const String registeredUsersStorageKey = 'servisku_registered_users_v2';

  @override
  Future<UserModel?> build() async {
    // Setiap kali status login berubah, log sistem ikut berpindah ke akun yang aktif,
    // sehingga log satu akun tidak terlihat oleh akun lain di perangkat yang sama.
    listenSelf((_, next) => AppLogger.setActiveUser(next.value?.id));

    final prefs = ref.watch(sharedPreferencesProvider) ?? await SharedPreferences.getInstance();
    
    // Pastikan akun default tersedia untuk mode demo/offline
    await _ensureDefaultRegisteredUsers(prefs);

    // 1. Cek sesi aktif di Supabase Auth
    final sbClient = SupabaseService.client;
    if (sbClient != null) {
      final sbUser = sbClient.auth.currentUser;
      if (sbUser != null) {
        return UserModel(
          id: sbUser.id,
          nama: sbUser.userMetadata?['nama']?.toString() ?? sbUser.email?.split('@').first.toUpperCase() ?? 'Pengguna',
          email: sbUser.email ?? '',
          createdAt: DateTime.tryParse(sbUser.createdAt) ?? DateTime.now(),
          isGuest: false,
        );
      }
    }

    // 2. Cek penyimpanan sesi lokal
    final jsonStr = prefs.getString(authStorageKey);
    if (jsonStr != null && jsonStr.isNotEmpty) {
      try {
        final user = UserModel.fromJson(jsonStr);
        // Abaikan dan bersihkan jika merupakan sisa sesi akun dummy
        if (user.email == 'budi.rider@gmail.com' || user.id == 'usr-001') {
          await prefs.remove(authStorageKey);
          return null;
        }
        return user;
      } catch (_) {}
    }

    // Jika belum login, return null agar mewajibkan login terlebih dahulu
    return null;
  }

  Future<void> _ensureDefaultRegisteredUsers(SharedPreferences prefs) async {
    final raw = prefs.getString(registeredUsersStorageKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final List<dynamic> decoded = json.decode(raw);
        // Hapus akun dummy budi.rider jika masih ada di cache lokal
        final filtered = decoded.where((e) {
          final email = (e as Map)['email']?.toString().toLowerCase() ?? '';
          return email != 'budi.rider@gmail.com' && e['id'] != 'usr-001';
        }).map((e) {
          // Migrasi: ganti kata sandi teks biasa (versi lama) menjadi hash + salt
          final map = Map<String, dynamic>.from(e as Map);
          final legacyPassword = map.remove('password');
          if (legacyPassword != null && map['passwordHash'] == null) {
            map.addAll(PasswordHasher.createRecord(legacyPassword.toString()));
          }
          return map;
        }).toList();
        await prefs.setString(registeredUsersStorageKey, json.encode(filtered));
        return;
      } catch (_) {}
    }
    await prefs.setString(registeredUsersStorageKey, json.encode([]));
  }

  /// Mendapatkan daftar akun yang sudah terdaftar
  Future<List<Map<String, dynamic>>> getRegisteredUsers() async {
    final prefs = ref.read(sharedPreferencesProvider) ?? await SharedPreferences.getInstance();
    await _ensureDefaultRegisteredUsers(prefs);
    final raw = prefs.getString(registeredUsersStorageKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final List<dynamic> decoded = json.decode(raw);
        return decoded.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      } catch (_) {}
    }
    return [];
  }

  /// Menyinkronkan akun Supabase yang berhasil login ke daftar akun lokal browser
  Future<void> _syncLocalRegisteredUser(
    SharedPreferences prefs,
    UserModel user,
    String password,
  ) async {
    final users = await getRegisteredUsers();
    final idx = users.indexWhere(
      (u) => (u['email'] as String? ?? '').toLowerCase() == user.email.toLowerCase(),
    );
    final userMap = {
      'id': user.id,
      'nama': user.nama,
      'email': user.email.toLowerCase(),
      ...PasswordHasher.createRecord(password),
      'createdAt': user.createdAt.toIso8601String(),
      'isGuest': false,
    };
    if (idx == -1) {
      users.add(userMap);
    } else {
      users[idx] = userMap;
    }
    await prefs.setString(registeredUsersStorageKey, json.encode(users));
  }

  /// Login dengan Email dan Password (Terhubung ke Supabase Auth dengan fallback lokal)
  Future<void> login(String email, String password) async {
    final trimmedEmail = email.trim().toLowerCase();
    final trimmedPassword = password.trim();

    // 1. Coba login melalui Supabase Auth
    final sbClient = SupabaseService.client;
    String? supabaseErrorMsg;
    if (sbClient != null) {
      try {
        final res = await sbClient.auth.signInWithPassword(
          email: trimmedEmail,
          password: trimmedPassword,
        );
        final sbUser = res.user;
        if (sbUser != null) {
          final user = UserModel(
            id: sbUser.id,
            nama: sbUser.userMetadata?['nama']?.toString() ?? trimmedEmail.split('@').first.toUpperCase(),
            email: sbUser.email ?? trimmedEmail,
            createdAt: DateTime.tryParse(sbUser.createdAt) ?? DateTime.now(),
            isGuest: false,
          );
          final prefs = ref.read(sharedPreferencesProvider) ?? await SharedPreferences.getInstance();
          await prefs.setString(authStorageKey, user.toJson());
          await _syncLocalRegisteredUser(prefs, user, trimmedPassword);
          state = AsyncValue.data(user);
          AppLogger.success(
            'AUTH',
            'Login Supabase berhasil untuk akun ${AppLogger.maskEmail(trimmedEmail)}',
            userId: user.id,
          );
          return;
        }
      } on AuthException catch (e) {
        AppLogger.warning(
          'AUTH',
          'Supabase menolak login (${AppLogger.maskEmail(trimmedEmail)}): ${e.message} (code: ${e.code})',
        );
        final msgLower = e.message.toLowerCase();
        // Supabase hanya mengembalikan 'Email not confirmed' jika email & password VALID
        // namun fitur Confirm Email di dashboard Supabase masih aktif dan belum diklik.
        if (msgLower.contains('email not confirmed') || e.code == 'email_not_confirmed') {
          final user = UserModel(
            id: 'sb-${trimmedEmail.hashCode.abs()}',
            nama: trimmedEmail.split('@').first.toUpperCase(),
            email: trimmedEmail,
            createdAt: DateTime.now(),
            isGuest: false,
          );
          final prefs = ref.read(sharedPreferencesProvider) ?? await SharedPreferences.getInstance();
          await prefs.setString(authStorageKey, user.toJson());
          await _syncLocalRegisteredUser(prefs, user, trimmedPassword);
          state = AsyncValue.data(user);
          return;
        }
        supabaseErrorMsg = e.message;
      } catch (e) {
        debugPrint('⚠️ [Supabase Auth] Login via Supabase: $e. Memeriksa database akun lokal...');
      }
    }

    // 2. Fallback verifikasi akun lokal
    await Future.delayed(const Duration(milliseconds: 200));
    final users = await getRegisteredUsers();
    final matchedIndex = users.indexWhere(
      (u) => (u['email'] as String? ?? '').toLowerCase() == trimmedEmail,
    );

    if (matchedIndex == -1) {
      if (supabaseErrorMsg != null && supabaseErrorMsg.toLowerCase().contains('invalid login credentials')) {
        throw Exception(
          'Email atau kata sandi salah, atau akun ($trimmedEmail) belum terdaftar di Supabase.',
        );
      }
      throw Exception('Akun ($trimmedEmail) belum terdaftar! Silakan lakukan pendaftaran akun terlebih dahulu.');
    }

    final userMap = users[matchedIndex];

    // Akun yang sudah tersambung ke Supabase (id bukan 'usr-...') wajib mengikuti keputusan Supabase:
    // jika Supabase menolak kata sandinya, kata sandi lama yang tersimpan di perangkat tidak boleh dipakai.
    final isLocalOnlyAccount = (userMap['id']?.toString() ?? '').startsWith('usr-');
    if (supabaseErrorMsg != null &&
        supabaseErrorMsg.toLowerCase().contains('invalid login credentials') &&
        !isLocalOnlyAccount) {
      throw Exception('Email atau kata sandi salah. Silakan periksa kembali kata sandi Anda.');
    }

    if (!PasswordHasher.verify(userMap, trimmedPassword)) {
      throw Exception('Kata sandi salah. Silakan periksa kembali kata sandi Anda.');
    }

    final user = UserModel.fromMap(userMap);
    final prefs = ref.read(sharedPreferencesProvider) ?? await SharedPreferences.getInstance();
    await prefs.setString(authStorageKey, user.toJson());

    // Pastikan tidak ada sesi Supabase milik akun lain yang masih aktif
    try {
      await sbClient?.auth.signOut();
    } catch (_) {}

    // Coba daftarkan otomatis ke Supabase di latar belakang agar akun tersinkron
    if (sbClient != null) {
      try {
        await sbClient.auth.signUp(
          email: trimmedEmail,
          password: trimmedPassword,
          data: {'nama': user.nama},
        );
      } catch (_) {}
    }

    state = AsyncValue.data(user);
    AppLogger.success(
      'AUTH',
      'Login lokal berhasil untuk akun ${AppLogger.maskEmail(trimmedEmail)}',
      userId: user.id,
    );
  }

  /// Registrasi Akun Baru (Daftarkan ke Supabase Auth & lokal)
  Future<void> register(String nama, String email, String password) async {
    final trimmedEmail = email.trim().toLowerCase();
    final trimmedPassword = password.trim();
    final trimmedNama = nama.trim();

    final prefs = ref.read(sharedPreferencesProvider) ?? await SharedPreferences.getInstance();
    final users = await getRegisteredUsers();
    final exists = users.any(
      (u) => (u['email'] as String? ?? '').toLowerCase() == trimmedEmail,
    );

    if (exists) {
      throw Exception('Email ($trimmedEmail) sudah terdaftar. Silakan langsung masuk (login).');
    }

    String generatedId = 'usr-${DateTime.now().millisecondsSinceEpoch}';

    final sbClient = SupabaseService.client;
    if (sbClient != null) {
      try {
        final res = await sbClient.auth.signUp(
          email: trimmedEmail,
          password: trimmedPassword,
          data: {'nama': trimmedNama},
        );
        final sbUser = res.user;
        if (sbUser != null) {
          generatedId = sbUser.id;
        }
      } catch (e) {
        debugPrint('⚠️ [Supabase Auth] SignUp cloud info: $e');
      }
    }

    final newUserMap = {
      'id': generatedId,
      'nama': trimmedNama,
      'email': trimmedEmail,
      ...PasswordHasher.createRecord(trimmedPassword),
      'createdAt': DateTime.now().toIso8601String(),
      'isGuest': false,
    };

    users.add(newUserMap);
    await prefs.setString(registeredUsersStorageKey, json.encode(users));

    final user = UserModel.fromMap(newUserMap);
    await prefs.setString(authStorageKey, user.toJson());
    state = AsyncValue.data(user);
  }

  Future<void> loginAsGuest() async {
    state = const AsyncValue.loading();
    try {
      await SupabaseService.client?.auth.signOut();
    } catch (_) {}
    await Future.delayed(const Duration(milliseconds: 150));
    final prefs = ref.read(sharedPreferencesProvider) ?? await SharedPreferences.getInstance();
    await prefs.setString(authStorageKey, UserModel.guestUser.toJson());
    state = AsyncValue.data(UserModel.guestUser);
  }

  /// Keluar dari akun (Sign Out dari Supabase & Sesi Lokal)
  Future<void> logout() async {
    AppLogger.info('AUTH', 'Pengguna keluar dari akun');
    await ref.read(reminderSchedulerProvider).cancelAll();
    try {
      await SupabaseService.client?.auth.signOut();
    } catch (_) {}
    final prefs = ref.read(sharedPreferencesProvider) ?? await SharedPreferences.getInstance();
    await prefs.remove(authStorageKey);
    state = const AsyncValue.data(null);
  }
}

final authProvider = AsyncNotifierProvider<AuthNotifier, UserModel?>(() {
  return AuthNotifier();
});

// =============================================================================
// ADVANCE FEATURE 2: NOTIFIKASI PENGINGAT SERVIS (Service Reminder & Permissions)
// =============================================================================
enum NotificationPermissionStatus { notDetermined, granted, denied }

class NotificationPermissionNotifier extends Notifier<NotificationPermissionStatus> {
  @override
  NotificationPermissionStatus build() => NotificationPermissionStatus.granted;

  void setStatus(NotificationPermissionStatus status) => state = status;
}

final notificationPermissionProvider = NotifierProvider<NotificationPermissionNotifier, NotificationPermissionStatus>(() {
  return NotificationPermissionNotifier();
});

class NotificationNotifier extends AsyncNotifier<List<ServiceNotification>> {
  static const String storageKey = 'servisku_notifications_v1';

  String get _storageKey => UserScopedStorage.key(storageKey, ref.read(currentUserIdProvider));

  @override
  Future<List<ServiceNotification>> build() async {
    final prefs = ref.watch(sharedPreferencesProvider);
    final userId = ref.watch(currentUserIdProvider);
    if (prefs == null) {
      return [];
    }
    await UserScopedStorage.migrateLegacy(prefs, storageKey, userId);
    final jsonStr = prefs.getString(UserScopedStorage.key(storageKey, userId));
    if (jsonStr != null && jsonStr.isNotEmpty) {
      try {
        final List<dynamic> decoded = json.decode(jsonStr) as List<dynamic>;
        return decoded.map((e) => ServiceNotification.fromMap(e as Map<String, dynamic>)).toList();
      } catch (_) {}
    }

    // Tidak ada notifikasi bawaan dummy, mulai dari daftar kosong
    return [];
  }

  Future<void> addNotification(ServiceNotification notification) async {
    if (state.hasValue) {
      final current = state.value!;
      final updated = [notification, ...current];
      state = AsyncValue.data(updated);
      _persist(updated);
    }
  }

  /// Mengevaluasi riwayat servis & komponen untuk menghasilkan notifikasi otomatis
  Future<void> evaluateServiceReminders(
    List<ServiceHistory> historyList,
    List<ServiceComponent> components, {
    ServiceHistory? newlyAddedService,
    bool onlyDateReminders = false,
  }) async {
    final perm = ref.read(notificationPermissionProvider);
    if (perm != NotificationPermissionStatus.granted) return;

    final currentList = List<ServiceNotification>.from(state.value ?? []);
    final List<ServiceNotification> newNotifications = [];

    // 1. Notifikasi pencatatan servis baru
    if (newlyAddedService != null && !onlyDateReminders) {
      final matchedComp = components.where(
        (c) => newlyAddedService.jenisServis.toLowerCase().contains(c.nama.toLowerCase()),
      );
      final nextKmText = matchedComp.isNotEmpty
          ? ' Jadwal ${matchedComp.first.nama} berikutnya pada ${newlyAddedService.odometer + matchedComp.first.intervalKm} km.'
          : '';

      newNotifications.add(
        ServiceNotification(
          id: 'notif-add-${newlyAddedService.id}',
          title: '✅ Servis ${newlyAddedService.jenisServis} Tercatat',
          message:
              'Servis pada odometer ${newlyAddedService.odometer} km berhasil disimpan.$nextKmText',
          timestamp: DateTime.now(),
          isRead: false,
          type: 'success',
          componentName: matchedComp.isNotEmpty ? matchedComp.first.nama : newlyAddedService.jenisServis,
          isUrgent: false,
        ),
      );
    }

    // 1b. Pengingat tanggal untuk servis yang belum selesai (H-2 sampai hari H)
    final now = DateTime.now();
    for (final item in historyList) {
      if (!item.needsDateReminder) continue;
      if (!ReminderRules.isInReminderWindow(item.createdAt, now)) continue;
      final dateId = 'notif-date-${item.id}-${item.createdAt.toIso8601String().substring(0, 10)}';
      final alreadyExists = currentList.any((n) => n.id == dateId) ||
          newNotifications.any((n) => n.id == dateId);
      if (alreadyExists) continue;
      final today = DateTime(now.year, now.month, now.day);
      final day = DateTime(item.createdAt.year, item.createdAt.month, item.createdAt.day);
      final daysLeft = day.difference(today).inDays;
      final when = daysLeft == 0 ? 'hari ini' : '$daysLeft hari lagi';
      newNotifications.add(
        ServiceNotification(
          id: dateId,
          title: '📅 Perawatan ${item.jenisServis} $when',
          message: ReminderRules.body(item),
          timestamp: now,
          isRead: false,
          type: 'reminder',
          componentName: item.jenisServis,
          isUrgent: daysLeft == 0,
        ),
      );
    }

    // 2. Evaluasi kondisi semua komponen terhadap odometer tertinggi saat ini
    if (historyList.isNotEmpty && !onlyDateReminders) {
      final int currentOdo = historyList
          .map((e) => e.odometer)
          .reduce((a, b) => a > b ? a : b);

      for (final comp in components) {
        final schedule = ComponentCalculator.evaluate(
          component: comp,
          historyList: historyList,
          currentOdo: currentOdo,
        );
        final int nextServiceKm = schedule.nextServiceKm;
        final int kmRemaining = schedule.kmRemaining;

        if (schedule.isOverdue) {
          final overdueId = 'notif-overdue-${comp.id}-$nextServiceKm';
          final alreadyExists = currentList.any((n) => n.id == overdueId) ||
              newNotifications.any((n) => n.id == overdueId);
          if (!alreadyExists) {
            newNotifications.add(
              ServiceNotification(
                id: overdueId,
                title: '🚨 Waktunya Servis ${comp.nama}!',
                message:
                    'Odometer saat ini ($currentOdo km) telah melewati jadwal servis ${comp.nama} ($nextServiceKm km). Segera lakukan pengecekan/penggantian.',
                timestamp: DateTime.now(),
                isRead: false,
                type: 'warning',
                componentName: comp.nama,
                isUrgent: true,
              ),
            );
          }
        } else if (schedule.isWarning && currentOdo > 0) {
          final warnId = 'notif-warn-${comp.id}-$nextServiceKm';
          final alreadyExists = currentList.any((n) => n.id == warnId) ||
              newNotifications.any((n) => n.id == warnId);
          if (!alreadyExists) {
            newNotifications.add(
              ServiceNotification(
                id: warnId,
                title: '⏳ Pengingat Servis: ${comp.nama}',
                message:
                    'Jadwal servis ${comp.nama} tinggal $kmRemaining km lagi (target: $nextServiceKm km). Siapkan jadwal perawatan motor Anda.',
                timestamp: DateTime.now(),
                isRead: false,
                type: 'reminder',
                componentName: comp.nama,
                isUrgent: false,
              ),
            );
          }
        }
      }
    }

    if (newNotifications.isNotEmpty) {
      final updated = [...newNotifications, ...currentList];
      state = AsyncValue.data(updated);
      await _persist(updated);
    }
  }

  Future<void> markAsRead(String id) async {
    if (state.hasValue) {
      final updated = state.value!.map((n) => n.id == id ? n.copyWith(isRead: true) : n).toList();
      state = AsyncValue.data(updated);
      _persist(updated);
    }
  }

  Future<void> markAllAsRead() async {
    if (state.hasValue) {
      final updated = state.value!.map((n) => n.copyWith(isRead: true)).toList();
      state = AsyncValue.data(updated);
      _persist(updated);
    }
  }

  Future<void> clearAll() async {
    state = const AsyncValue.data([]);
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs?.remove(_storageKey);
  }

  Future<void> _persist(List<ServiceNotification> list) async {
    final prefs = ref.read(sharedPreferencesProvider);
    if (prefs == null) return;
    final jsonList = list.map((e) => e.toMap()).toList();
    await prefs.setString(_storageKey, json.encode(jsonList));
  }
}

final notificationProvider = AsyncNotifierProvider<NotificationNotifier, List<ServiceNotification>>(() {
  return NotificationNotifier();
});

// =============================================================================
// ADVANCE FEATURE 3: LOKASI & BENGKEL GOOGLE MAPS (GPS & Permission Handling)
// =============================================================================
enum LocationPermissionState {
  unknown,
  requesting,
  granted,
  denied,
  cancelled,
}

class LocationState {
  final LocationPermissionState permission;
  final double latitude;
  final double longitude;
  final String locationName;
  final String? errorMessage;

  const LocationState({
    required this.permission,
    required this.latitude,
    required this.longitude,
    required this.locationName,
    this.errorMessage,
  });

  // Default coordinate: Balikpapan, Kalimantan Timur
  static const defaultLocation = LocationState(
    permission: LocationPermissionState.granted,
    latitude: -1.2379,
    longitude: 116.8529,
    locationName: 'Balikpapan, Kalimantan Timur (GPS Aktif)',
  );
}

class LocationNotifier extends Notifier<LocationState> {
  static const String locationStorageKey = 'servisku_user_location_v4';

  @override
  LocationState build() {
    Future.microtask(() => detectRealLocation(useSavedIfAvailable: true));
    return LocationState.defaultLocation;
  }

  Future<void> _saveLocation(double lat, double lng, String name) async {
    try {
      final prefs = ref.read(sharedPreferencesProvider) ?? await SharedPreferences.getInstance();
      await prefs.setString(
        locationStorageKey,
        json.encode({'lat': lat, 'lng': lng, 'name': name}),
      );
    } catch (_) {}
  }

  /// Mengubah koordinat GPS (lat, lng) menjadi Nama Kecamatan/Area + Nama Jalan + Kota
  /// Contoh hasil: "Legok, Jl. Raya Legok, Tangerang (GPS Aktif)"
  Future<String> _reverseGeocodeClean(double lat, double lng) async {
    // Susun format lengkap: "Nama Jalan/Perumahan, Desa/Kelurahan, Kec. Kecamatan, Kota/Kabupaten"
    String roadName = '';
    String villageName = '';
    String districtName = '';
    String cityName = '';

    // 1. Ambil Nama Jalan, Desa/Kelurahan, & Kecamatan presisi dari Nominatim OpenStreetMap (zoom=18)
    try {
      final nomUrl = Uri.parse(
        'https://nominatim.openstreetmap.org/reverse?format=json&lat=$lat&lon=$lng&zoom=18&addressdetails=1&accept-language=id',
      );
      final nomRes = await http.get(
        nomUrl,
        headers: {if (!kIsWeb) 'User-Agent': 'ServisKuApp/1.0 (Flutter)'},
      ).timeout(const Duration(seconds: 4));

      if (nomRes.statusCode == 200) {
        final data = json.decode(nomRes.body) as Map<String, dynamic>;
        final addr = data['address'] as Map<String, dynamic>?;
        if (addr != null) {
          roadName = (addr['road'] ??
                  addr['pedestrian'] ??
                  addr['residential'] ??
                  addr['neighbourhood'] ??
                  '')
              .toString()
              .trim();
          villageName = (addr['village'] ??
                  addr['suburb'] ??
                  addr['hamlet'] ??
                  '')
              .toString()
              .trim();
          districtName = (addr['municipality'] ??
                  addr['city_district'] ??
                  addr['town'] ??
                  '')
              .toString()
              .trim();
          cityName = (addr['city'] ??
                  addr['regency'] ??
                  addr['county'] ??
                  addr['state'] ??
                  '')
              .toString()
              .trim();
        }
      }
    } catch (_) {}

    // 2. Jika nama jalan atau kecamatan masih kosong, lengkapi dari Photon Komoot Reverse Geocode CDN
    if (roadName.isEmpty || districtName.isEmpty) {
      try {
        final photonUrl = Uri.parse(
          'https://photon.komoot.io/reverse?lat=$lat&lon=$lng',
        );
        final photonRes = await http.get(photonUrl).timeout(const Duration(seconds: 4));
        if (photonRes.statusCode == 200) {
          final data = json.decode(photonRes.body) as Map<String, dynamic>;
          final features = data['features'] as List<dynamic>? ?? [];
          if (features.isNotEmpty) {
            final props = (features.first as Map<String, dynamic>)['properties'] as Map<String, dynamic>?;
            if (props != null) {
              if (roadName.isEmpty) {
                roadName = (props['street'] ?? props['name'] ?? '').toString().trim();
              }
              if (villageName.isEmpty) {
                villageName = (props['locality'] ?? '').toString().trim();
              }
              if (districtName.isEmpty) {
                districtName = (props['district'] ?? '').toString().trim();
              }
              if (cityName.isEmpty) {
                cityName = (props['city'] ?? props['county'] ?? props['state'] ?? '').toString().trim();
              }
            }
          }
        }
      } catch (_) {}
    }

    // 3. Fallback ke BigDataCloud jika Nominatim & Photon sedang offline
    if (villageName.isEmpty && districtName.isEmpty && cityName.isEmpty) {
      try {
        final url = Uri.parse(
          'https://api.bigdatacloud.net/data/reverse-geocode-client?latitude=$lat&longitude=$lng&localityLanguage=id',
        );
        final res = await http.get(url).timeout(const Duration(seconds: 5));
        if (res.statusCode == 200) {
          final data = json.decode(res.body) as Map<String, dynamic>;
          districtName = (data['locality'] ?? '').toString().trim();
          cityName = (data['city'] ?? data['principalSubdivision'] ?? '').toString().trim();
          if (cityName.toLowerCase() == 'jawa') {
            cityName = 'Tangerang';
          }
        }
      } catch (_) {}
    }

    final rawParts = <String>[
      if (roadName.isNotEmpty) roadName,
      if (villageName.isNotEmpty) villageName,
      if (districtName.isNotEmpty) districtName,
      if (cityName.isNotEmpty && cityName.toLowerCase() != 'jawa') cityName,
    ];
    final parts = <String>[];
    for (final p in rawParts) {
      if (!parts.any((existing) => existing.toLowerCase() == p.toLowerCase())) {
        parts.add(p);
      }
    }

    if (parts.isNotEmpty) {
      return '${parts.join(', ')} (GPS Aktif)';
    }
    return 'Titik GPS (${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)})';
  }

  /// Mendeteksi lokasi pengguna secara presisi menggunakan HTML5 Browser GPS (navigator.geolocation)
  Future<void> detectRealLocation({bool useSavedIfAvailable = false}) async {
    if (useSavedIfAvailable) {
      try {
        final prefs = ref.read(sharedPreferencesProvider) ?? await SharedPreferences.getInstance();
        final saved = prefs.getString(locationStorageKey);
        if (saved != null && saved.isNotEmpty) {
          final map = json.decode(saved) as Map<String, dynamic>;
          final lat = (map['lat'] as num).toDouble();
          final lng = (map['lng'] as num).toDouble();
          final name = map['name']?.toString() ?? '';
          if (name.isNotEmpty && !name.startsWith('Mendeteksi') && !name.startsWith('Mencari')) {
            state = LocationState(
              permission: LocationPermissionState.granted,
              latitude: lat,
              longitude: lng,
              locationName: name,
            );
          }
        }
      } catch (_) {}
    }

    // Ambil koordinat GPS asli dari perangkat/browser (navigator.geolocation)
    AppLogger.info('GPS', 'Meminta pembacaan sensor GPS perangkat...');
    final gpsPos = await getBrowserGpsPosition();
    if (gpsPos != null) {
      final cleanName = await _reverseGeocodeClean(gpsPos.lat, gpsPos.lng);
      AppLogger.success(
        'GPS',
        'Lokasi GPS terkunci: $cleanName (${gpsPos.lat.toStringAsFixed(5)}, ${gpsPos.lng.toStringAsFixed(5)})',
      );
      state = LocationState(
        permission: LocationPermissionState.granted,
        latitude: gpsPos.lat,
        longitude: gpsPos.lng,
        locationName: cleanName,
      );
      await _saveLocation(gpsPos.lat, gpsPos.lng, cleanName);
      return;
    }

    AppLogger.warning('GPS', 'Sensor GPS belum mengembalikan koordinat baru, menggunakan lokasi aktif: ${state.locationName}');

    // Jika GPS browser belum diizinkan, gunakan lokasi tersimpan atau default yang bersih
    state = LocationState(
      permission: LocationPermissionState.granted,
      latitude: state.latitude,
      longitude: state.longitude,
      locationName: state.locationName,
    );
  }

  /// Mencari dan mengatur titik koordinat berdasarkan nama Kota / Kecamatan
  Future<bool> searchAndSetLocation(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return false;

    // 1. Cek daftar kota utama Indonesia (instan & 100% akurat)
    for (final entry in Workshop.indonesiaCities.entries) {
      if (entry.key.toLowerCase() == trimmed.toLowerCase() ||
          entry.value.fullName.toLowerCase().contains(trimmed.toLowerCase())) {
        final label = '${entry.value.fullName} (GPS Aktif)';
        state = LocationState(
          permission: LocationPermissionState.granted,
          latitude: entry.value.lat,
          longitude: entry.value.lng,
          locationName: label,
        );
        await _saveLocation(entry.value.lat, entry.value.lng, label);
        return true;
      }
    }

    // 2. Geocode via OpenStreetMap Nominatim untuk kecamatan/kota lainnya
    try {
      final url = Uri.parse(
        'https://nominatim.openstreetmap.org/search?format=json&q=${Uri.encodeComponent(trimmed)}&countrycodes=id&limit=1&accept-language=id',
      );
      final res = await http.get(url).timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final List<dynamic> results = json.decode(res.body) as List<dynamic>;
        if (results.isNotEmpty) {
          final item = results.first as Map<String, dynamic>;
          final double lat = double.parse(item['lat'].toString());
          final double lng = double.parse(item['lon'].toString());
          final cleanName = await _reverseGeocodeClean(lat, lng);

          state = LocationState(
            permission: LocationPermissionState.granted,
            latitude: lat,
            longitude: lng,
            locationName: cleanName,
          );
          await _saveLocation(lat, lng, cleanName);
          return true;
        }
      }
    } catch (e) {
      debugPrint('⚠️ [Location] Pencarian gagal: $e');
    }

    final fallbackName = '$trimmed (GPS Aktif)';
    state = LocationState(
      permission: LocationPermissionState.granted,
      latitude: state.latitude,
      longitude: state.longitude,
      locationName: fallbackName,
    );
    await _saveLocation(state.latitude, state.longitude, fallbackName);
    return true;
  }

  void requestPermission() {
    state = LocationState(
      permission: LocationPermissionState.requesting,
      latitude: state.latitude,
      longitude: state.longitude,
      locationName: state.locationName,
    );
  }

  void grantPermission({double? lat, double? lng, String? locName}) {
    final newLat = lat ?? state.latitude;
    final newLng = lng ?? state.longitude;
    final newName = locName ?? state.locationName;
    state = LocationState(
      permission: LocationPermissionState.granted,
      latitude: newLat,
      longitude: newLng,
      locationName: newName,
    );
    _saveLocation(newLat, newLng, newName);
  }

  void denyPermission() {
    state = const LocationState(
      permission: LocationPermissionState.denied,
      latitude: -6.2000,
      longitude: 106.8166,
      locationName: 'Lokasi Default (Izin Ditolak)',
      errorMessage: 'Akses izin lokasi ditolak oleh pengguna. Menggunakan lokasi default.',
    );
  }

  void cancelPermission() {
    state = const LocationState(
      permission: LocationPermissionState.cancelled,
      latitude: -6.2000,
      longitude: 106.8166,
      locationName: 'Lokasi Default (Permintaan Dibatalkan)',
      errorMessage: 'Permintaan akses lokasi dibatalkan.',
    );
  }
}

final locationProvider = NotifierProvider<LocationNotifier, LocationState>(() {
  return LocationNotifier();
});

// Filter kategori bengkel
class WorkshopFilterCategoryNotifier extends Notifier<String> {
  @override
  String build() => 'Semua';

  void setCategory(String category) => state = category;
}

final workshopFilterCategoryProvider = NotifierProvider<WorkshopFilterCategoryNotifier, String>(() {
  return WorkshopFilterCategoryNotifier();
});

class WorkshopSearchQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void setQuery(String query) => state = query;
}

final workshopSearchQueryProvider = NotifierProvider<WorkshopSearchQueryNotifier, String>(() {
  return WorkshopSearchQueryNotifier();
});

/// Membangun query Overpass QL untuk semua POI bengkel motor / tambal ban / dealer motor
/// dalam radius [radiusM] meter dari titik GPS pengguna.
String _buildOverpassQuery(double lat, double lng, int radiusM) {
  final around = '(around:$radiusM,$lat,$lng)';
  // Hanya filter tag persis (tanpa regex nama) agar query ringan & cepat di server publik.
  // Bengkel yang hanya bisa dikenali dari namanya dilengkapi oleh pencarian Photon.
  return '[out:json][timeout:20];('
      'nwr["shop"="motorcycle_repair"]$around;'
      'nwr["shop"="motorcycle"]$around;'
      'nwr["shop"="tyres"]$around;'
      'nwr["craft"="motorcycle_repair"]$around;'
      ');out center tags 80;';
}

// Server publik Overpass sering penuh/gangguan, jadi disiapkan beberapa cadangan.
const _overpassEndpoints = [
  'https://overpass-api.de/api/interpreter',
  'https://maps.mail.ru/osm/tools/overpass/api/interpreter',
  'https://overpass.kumi.systems/api/interpreter',
  'https://overpass.private.coffee/api/interpreter',
];

/// Mengambil bengkel asli dari OpenStreetMap (Overpass API) di sekitar koordinat.
/// Mencoba beberapa server cadangan; mengembalikan null jika semua server gagal.
Future<List<Workshop>?> _fetchOverpassWorkshops(
  double lat,
  double lng,
  int radiusM,
  String fallbackArea,
) async {
  final query = _buildOverpassQuery(lat, lng, radiusM);
  for (final endpoint in _overpassEndpoints) {
    try {
      final res = await http
          .post(
            Uri.parse(endpoint),
            headers: {
              'Content-Type': 'application/x-www-form-urlencoded',
              'Accept': 'application/json',
              if (!kIsWeb) 'User-Agent': 'ServisKuApp/1.0 (Flutter)',
            },
            body: {'data': query},
          )
          .timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) {
        AppLogger.warning('Bengkel', 'Overpass $endpoint merespon ${res.statusCode}');
        continue;
      }
      final decoded = json.decode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      final elements = decoded['elements'] as List<dynamic>? ?? [];
      final list = <Workshop>[];
      for (final raw in elements) {
        if (raw is Map<String, dynamic>) {
          final ws = Workshop.fromOverpassElement(raw, fallbackArea);
          if (ws != null) list.add(ws);
        }
      }
      return list;
    } catch (e) {
      AppLogger.warning('Bengkel', 'Overpass $endpoint gagal: $e');
    }
  }
  return null;
}

/// Provider asinkron yang memindai titik bengkel motor asli di sekitar GPS pengguna.
/// Sumber utama: OpenStreetMap Overpass API (pencarian POI berdasarkan radius).
/// Sumber tambahan: Photon Komoot (pencarian teks) untuk melengkapi hasil.
final liveOverpassWorkshopsProvider = FutureProvider<List<Workshop>>((ref) async {
  final location = ref.watch(locationProvider.select((l) => (l.latitude, l.longitude)));
  final locationName = ref.read(locationProvider).locationName;
  final lat = location.$1;
  final lng = location.$2;

  final results = <Workshop>[];
  final seenNames = <String>{};

  void addUnique(Workshop ws) {
    // Hanya bengkel dalam radius maksimal 15 km yang dianggap "terdekat"
    if (ws.hitungJarak(lat, lng) > 15 * 1.18) return;
    final key = ws.nama.toLowerCase().trim();
    if (seenNames.add(key)) results.add(ws);
  }

  // 1. Overpass: mulai radius 3 km, perluas bertahap jika bengkel yang ditemukan masih sedikit
  Future<List<Workshop>> scanOverpass() async {
    final found = <Workshop>[];
    for (final radius in const [3000, 7000, 15000]) {
      final res = await _fetchOverpassWorkshops(lat, lng, radius, locationName);
      if (res == null) break; // semua server gagal
      found
        ..clear()
        ..addAll(res);
      if (found.length >= 5) break;
    }
    return found;
  }

  // 2. Photon: pencarian teks berbasis lokasi untuk bengkel yang tidak ber-tag di OSM
  Future<List<Workshop>> scanPhoton() async {
    final found = <Workshop>[];
    const keywords = ['bengkel motor', 'ahass', 'tambal ban', 'yamaha'];
    await Future.wait(keywords.map((keyword) async {
      try {
        final uri = Uri.parse(
          'https://photon.komoot.io/api/?q=${Uri.encodeComponent(keyword)}&lat=$lat&lon=$lng&limit=15',
        );
        final res = await http
            .get(uri, headers: {'Accept': 'application/json'})
            .timeout(const Duration(seconds: 6));
        if (res.statusCode != 200) return;
        final decoded = json.decode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
        final features = decoded['features'] as List<dynamic>? ?? [];
        for (final raw in features) {
          if (raw is Map<String, dynamic>) {
            final ws = Workshop.fromPhotonFeature(raw, lat, lng, locationName);
            if (ws != null) found.add(ws);
          }
        }
      } catch (_) {
        // Abaikan jika jaringan lambat; hasil Overpass tetap dipakai
      }
    }));
    return found;
  }

  AppLogger.info('Bengkel', 'Memindai bengkel di sekitar ($lat, $lng) via OpenStreetMap...');
  final scans = await Future.wait([scanOverpass(), scanPhoton()]);
  scans[0].forEach(addUnique); // hasil Overpass (tag resmi) diutamakan
  scans[1].forEach(addUnique);

  AppLogger.success('Bengkel', 'Ditemukan ${results.length} bengkel asli di sekitar lokasi');
  return results;
});

// Gabungan bengkel hasil pemindaian real-time + bengkel kurasi kota (belum difilter)
final _combinedWorkshopsProvider = Provider<List<Workshop>>((ref) {
  final location = ref.watch(locationProvider);
  final liveOsmWorkshops = ref.watch(liveOverpassWorkshopsProvider).value ?? [];

  final curated = Workshop.generateForLocation(
    location.latitude,
    location.longitude,
    location.locationName,
  );

  // Template generik (id: ws-01..ws-08) hanyalah data contoh yang dibuat mengelilingi titik GPS,
  // BUKAN bengkel asli, sehingga tidak boleh ditampilkan sebagai "bengkel terdekat".
  // Data kurasi kota tetap dipakai hanya jika memang berada dekat dengan pengguna.
  final isGenericTemplate = curated.isNotEmpty && curated.first.id.startsWith('ws-0');
  final baseList = isGenericTemplate
      ? <Workshop>[]
      : curated
          .where((w) => w.hitungJarak(location.latitude, location.longitude) <= 25)
          .toList();

  // Gabungkan bengkel kurasi dan bengkel real-time OSM tanpa duplikasi nama
  final combined = <Workshop>[...liveOsmWorkshops];
  final existingNames = liveOsmWorkshops.map((w) => w.nama.toLowerCase().trim()).toSet();
  for (final ws in baseList) {
    if (existingNames.add(ws.nama.toLowerCase().trim())) {
      combined.add(ws);
    }
  }
  return combined;
});

/// Server publik OSRM (data jalan OpenStreetMap). Server demo hanya menyediakan profil
/// "driving" (mobil); rute motor umumnya mengikuti jalan yang sama.
const _osrmTableBase = 'https://router.project-osrm.org/table/v1/driving';
const _osrmMaxDestinations = 90;

/// Menghitung jarak jalan asli (km) dari posisi pengguna ke tiap bengkel memakai OSRM Table API.
/// Satu permintaan menghitung jarak ke banyak bengkel sekaligus.
/// Hasil: Map id bengkel -> jarak jalan (km). Bengkel yang gagal dihitung tidak dimasukkan,
/// sehingga tetap memakai jarak perkiraan.
final roadDistancesProvider = FutureProvider<Map<String, double>>((ref) async {
  final coords = ref.watch(locationProvider.select((l) => (l.latitude, l.longitude)));
  final workshops = ref.watch(_combinedWorkshopsProvider);
  if (workshops.isEmpty) return const {};

  final userLat = coords.$1;
  final userLng = coords.$2;

  // Prioritaskan bengkel yang paling dekat secara garis lurus jika jumlahnya melebihi batas server
  final candidates = [...workshops]
    ..sort((a, b) => a.hitungJarak(userLat, userLng).compareTo(b.hitungJarak(userLat, userLng)));

  final result = <String, double>{};
  for (var start = 0; start < candidates.length; start += _osrmMaxDestinations) {
    final chunk = candidates.skip(start).take(_osrmMaxDestinations).toList();
    final points = <String>[
      '${userLng.toStringAsFixed(6)},${userLat.toStringAsFixed(6)}',
      for (final w in chunk) '${w.longitude.toStringAsFixed(6)},${w.latitude.toStringAsFixed(6)}',
    ];
    final uri = Uri.parse('$_osrmTableBase/${points.join(';')}?sources=0&annotations=distance');
    try {
      final res = await http.get(uri, headers: {
        'Accept': 'application/json',
        if (!kIsWeb) 'User-Agent': 'ServisKuApp/1.0 (Flutter)',
      }).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) {
        AppLogger.warning('Jarak', 'OSRM merespon ${res.statusCode}, memakai jarak perkiraan');
        break;
      }
      final decoded = json.decode(res.body) as Map<String, dynamic>;
      if (decoded['code'] != 'Ok') break;
      final row = (decoded['distances'] as List<dynamic>?)?.first as List<dynamic>?;
      if (row == null) break;
      // Indeks 0 adalah titik pengguna sendiri; bengkel dimulai dari indeks 1
      for (var i = 0; i < chunk.length && i + 1 < row.length; i++) {
        final meters = row[i + 1];
        if (meters is num) {
          result[chunk[i].id] = double.parse((meters / 1000).toStringAsFixed(1));
        }
      }
    } catch (e) {
      AppLogger.warning('Jarak', 'OSRM gagal ($e), memakai jarak perkiraan');
      break;
    }
  }
  if (result.isNotEmpty) {
    AppLogger.success('Jarak', 'Jarak jalan asli dihitung untuk ${result.length} bengkel');
  }
  return result;
});

// List bengkel terdekat (sudah difilter) dengan jarak jalan asli dari OSRM bila tersedia,
// diurutkan dari yang terdekat.
final nearbyWorkshopsProvider = Provider<List<Workshop>>((ref) {
  final location = ref.watch(locationProvider);
  final category = ref.watch(workshopFilterCategoryProvider);
  final search = ref.watch(workshopSearchQueryProvider).toLowerCase();
  final combined = ref.watch(_combinedWorkshopsProvider);
  final roadDistances = ref.watch(roadDistancesProvider).value ?? const <String, double>{};

  var list = combined.map((w) {
    final road = roadDistances[w.id];
    return road != null ? w.copyWith(customDistanceKm: road) : w;
  }).toList();

  if (category != 'Semua') {
    list = list.where((w) => w.kategori == category || (category == 'Resmi' && w.isOfficial)).toList();
  }

  if (search.isNotEmpty) {
    list = list.where((w) =>
        w.nama.toLowerCase().contains(search) ||
        w.alamat.toLowerCase().contains(search) ||
        w.kategori.toLowerCase().contains(search)).toList();
  }

  // Urutkan dari jarak jalan terdekat ke terjauh terhadap koordinat pengguna
  list.sort((a, b) => a.hitungJarak(location.latitude, location.longitude)
      .compareTo(b.hitungJarak(location.latitude, location.longitude)));

  return list;
});
