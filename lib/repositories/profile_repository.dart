import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/vehicle_info.dart';
import '../services/supabase_service.dart';
import '../utils/app_logger.dart';
import '../utils/user_scoped_storage.dart';

/// Repository khusus untuk mengelola request API (Supabase Cloud) dan
/// penyimpanan lokal profil kendaraan (VehicleInfo).
/// Memisahkan tanggung jawab request API dari UI (ProfileForm).
class ProfileRepository {
  static const String vehicleStorageKey = 'servisku_vehicle_info_v1';

  final SharedPreferences? prefs;

  /// ID akun yang sedang login; profil motor disimpan terpisah per akun.
  final String? userKey;

  ProfileRepository({this.prefs, this.userKey});

  SupabaseClient? get _supabase => SupabaseService.client;
  String? get _currentUserId => _supabase?.auth.currentUser?.id;
  String? get _currentUserEmail => _supabase?.auth.currentUser?.email;

  /// Cloud hanya dipakai jika ada sesi Supabase yang sah (lihat ServiceRepository).
  bool get _hasCloudSession {
    final email = _currentUserEmail;
    return _supabase != null && email != null && email.isNotEmpty;
  }

  String get _vehicleKey => UserScopedStorage.key(vehicleStorageKey, userKey);

  Future<SharedPreferences> _getPrefs() async {
    final p = prefs ?? await SharedPreferences.getInstance();
    await p.reload();
    await UserScopedStorage.migrateLegacy(p, vehicleStorageKey, userKey);
    return p;
  }

  /// Memuat profil kendaraan dari Cloud API (Supabase) dengan fallback ke cache lokal.
  Future<VehicleInfo> fetchVehicleInfo() async {
    final cloudVehicle = await _fetchVehicleFromCloud();
    if (cloudVehicle != null) {
      await _saveVehicleToLocal(cloudVehicle);
      return cloudVehicle;
    }
    return _fetchVehicleFromLocal();
  }

  /// Menyimpan profil kendaraan ke Cloud API (Supabase) dan cache lokal.
  Future<void> saveVehicleInfo(VehicleInfo info) async {
    await _saveVehicleToCloud(info);
    await _saveVehicleToLocal(info);
  }

  // ===========================================================================
  // FUNGSI KECIL FOKUS PADA REQUEST API & MAPPING (Single Responsibility)
  // ===========================================================================

  /// Mengambil data profil kendaraan dari tabel `vehicle_info` di Supabase.
  Future<VehicleInfo?> _fetchVehicleFromCloud([String? userEmail]) async {
    if (!_hasCloudSession) return null;

    try {
      final email = userEmail ?? _currentUserEmail!;
      final response =
          await _supabase!.from('vehicle_info').select().eq('user_email', email).limit(1);
      if (response.isNotEmpty) {
        final v = mapCloudRowToVehicle(Map<String, dynamic>.from(response.first));
        AppLogger.success('PROFILE_REPO', 'Berhasil memuat profil motor dari cloud: ${v.namaMotor}');
        return v;
      }
    } catch (e) {
      AppLogger.warning('PROFILE_REPO', 'Gagal memuat info motor dari cloud, beralih ke lokal', error: e);
    }
    return null;
  }

  /// Mengirim request upsert profil kendaraan ke tabel `vehicle_info` di Supabase.
  Future<void> _saveVehicleToCloud(VehicleInfo info, [String? userEmail]) async {
    if (!_hasCloudSession) return;

    try {
      final email = userEmail ?? _currentUserEmail!;
      final payload = buildVehiclePayload(
        info: info,
        userEmail: email,
        userId: _currentUserId,
      );
      await _supabase!.from('vehicle_info').upsert(payload);
      AppLogger.success('PROFILE_REPO', 'Info motor (${info.namaMotor} - ${info.platNomor}) tersimpan di cloud');
    } catch (e) {
      AppLogger.warning('PROFILE_REPO', 'Gagal menyimpan info motor ke cloud', error: e);
    }
  }

  /// Membaca profil kendaraan dari SharedPreferences lokal.
  Future<VehicleInfo> _fetchVehicleFromLocal() async {
    final p = await _getPrefs();
    final jsonString = p.getString(_vehicleKey);
    if (jsonString == null || jsonString.trim().isEmpty) {
      return VehicleInfo.defaultVehicle;
    }
    try {
      return VehicleInfo.fromJson(jsonString);
    } catch (_) {
      return VehicleInfo.defaultVehicle;
    }
  }

  /// Menyimpan profil kendaraan ke SharedPreferences lokal.
  Future<void> _saveVehicleToLocal(VehicleInfo info) async {
    final p = await _getPrefs();
    await p.setString(_vehicleKey, info.toJson());
  }

  /// Memetakan baris respons API/Supabase menjadi objek [VehicleInfo].
  static VehicleInfo mapCloudRowToVehicle(Map<String, dynamic> item) {
    return VehicleInfo(
      namaMotor: item['nama_motor']?.toString() ?? VehicleInfo.defaultVehicle.namaMotor,
      platNomor: item['plat_nomor']?.toString() ?? VehicleInfo.defaultVehicle.platNomor,
      tahun: (item['tahun'] as num?)?.toInt() ?? VehicleInfo.defaultVehicle.tahun,
    );
  }

  /// Menyusun payload JSON untuk request API penyimpanan profil kendaraan.
  static Map<String, dynamic> buildVehiclePayload({
    required VehicleInfo info,
    required String userEmail,
    String? userId,
  }) {
    final payload = <String, dynamic>{
      'user_email': userEmail,
      'nama_motor': info.namaMotor,
      'plat_nomor': info.platNomor,
      'tahun': info.tahun,
      'updated_at': DateTime.now().toIso8601String(),
    };
    if (userId != null && userId.isNotEmpty) {
      payload['user_id'] = userId;
    }
    return payload;
  }
}

