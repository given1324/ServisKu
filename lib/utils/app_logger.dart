import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Level keparahan log untuk memudahkan pemfilteran saat tracing masalah di running mode.
enum LogLevel {
  info,
  success,
  warning,
  error,
}

/// Model satu entri log sistem saat aplikasi berjalan (on running mode).
class LogEntry {
  final String id;
  final DateTime timestamp;
  final LogLevel level;
  final String tag;
  final String message;
  final String? detail;

  /// ID akun yang sedang login saat log dicatat. null = log sistem umum
  /// (startup, error global) yang boleh dilihat semua akun.
  final String? userId;

  const LogEntry({
    required this.id,
    required this.timestamp,
    required this.level,
    required this.tag,
    required this.message,
    this.detail,
    this.userId,
  });

  /// Kategori untuk filter di layar log.
  static const List<String> categories = [
    'Sistem',
    'Login',
    'GPS',
    'Bengkel',
    'Servis',
    'Motor',
    'Komponen',
  ];

  /// Mengelompokkan tag teknis ke kategori fitur yang mudah dibaca.
  String get category {
    switch (tag) {
      case 'AUTH':
        return 'Login';
      case 'GPS':
        return 'GPS';
      case 'BENGKEL':
      case 'JARAK':
        return 'Bengkel';
      case 'SERVICE_REPO':
        return 'Servis';
      case 'PROFILE_REPO':
        return 'Motor';
      case 'COMPONENT_REPO':
        return 'Komponen';
      default:
        return 'Sistem';
    }
  }

  String get levelLabel {
    switch (level) {
      case LogLevel.info:
        return 'INFO';
      case LogLevel.success:
        return 'SUCCESS';
      case LogLevel.warning:
        return 'WARN';
      case LogLevel.error:
        return 'ERROR';
    }
  }

  String get levelIcon {
    switch (level) {
      case LogLevel.info:
        return 'ℹ️';
      case LogLevel.success:
        return '✅';
      case LogLevel.warning:
        return '⚠️';
      case LogLevel.error:
        return '❌';
    }
  }

  String get formattedTime {
    final h = timestamp.hour.toString().padLeft(2, '0');
    final m = timestamp.minute.toString().padLeft(2, '0');
    final s = timestamp.second.toString().padLeft(2, '0');
    final ms = timestamp.millisecond.toString().padLeft(3, '0');
    return '$h:$m:$s.$ms';
  }

  String toConsoleString() {
    final base = '[$formattedTime] $levelIcon [$levelLabel] [$tag] $message';
    if (detail != null && detail!.trim().isNotEmpty) {
      return '$base | Detail: $detail';
    }
    return base;
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'timestamp': timestamp.toIso8601String(),
      'level': level.name,
      'tag': tag,
      'message': message,
      'detail': detail,
      'userId': userId,
    };
  }

  factory LogEntry.fromMap(Map<String, dynamic> map) {
    final levelStr = map['level']?.toString() ?? 'info';
    final parsedLevel = LogLevel.values.firstWhere(
      (e) => e.name == levelStr,
      orElse: () => LogLevel.info,
    );
    return LogEntry(
      id: map['id']?.toString() ?? '',
      timestamp: DateTime.tryParse(map['timestamp']?.toString() ?? '') ?? DateTime.now(),
      level: parsedLevel,
      tag: map['tag']?.toString() ?? 'SYSTEM',
      message: map['message']?.toString() ?? '',
      detail: map['detail']?.toString(),
      userId: map['userId']?.toString(),
    );
  }
}

/// Sistem pencatatan log terpusat (Runtime Log System) untuk membantu tracing
/// aktivitas dan masalah ketika program sedang berjalan (on running mode).
class AppLogger {
  AppLogger._();

  /// v2: setiap entri membawa userId. Log v1 (gabungan semua akun, bisa berisi
  /// email & plat nomor) dibuang saat init.
  static const String storageKey = 'servisku_system_logs_v2';
  static const String legacyStorageKey = 'servisku_system_logs_v1';
  static const int maxLogs = 200;
  static SharedPreferences? _prefs;
  static String? _activeUserId;

  /// Akun yang sedang login. Dipanggil otomatis oleh AuthNotifier setiap kali
  /// status login berubah; log baru akan ditandai dengan akun ini.
  static void setActiveUser(String? userId) {
    _activeUserId = userId;
  }

  static String? get activeUserId => _activeUserId;

  /// true jika entri boleh dilihat akun yang sedang login:
  /// log sistem umum, atau log milik akun itu sendiri.
  static bool isVisibleToActiveUser(LogEntry entry) {
    return entry.userId == null || entry.userId == _activeUserId;
  }

  /// Log yang tampil di layar Log Sistem untuk akun yang sedang login.
  static List<LogEntry> get visibleEntries =>
      logsNotifier.value.where(isVisibleToActiveUser).toList(growable: false);

  /// Menyamarkan email agar tidak tersimpan utuh di log: "illya@gmail.com" -> "il***@gmail.com".
  static String maskEmail(String email) {
    final at = email.indexOf('@');
    if (at <= 0) return '***';
    final name = email.substring(0, at);
    final visible = name.length <= 2 ? name.substring(0, 1) : name.substring(0, 2);
    return '$visible***${email.substring(at)}';
  }

  static final ValueNotifier<List<LogEntry>> logsNotifier =
      ValueNotifier<List<LogEntry>>([]);

  static List<LogEntry> get entries => List.unmodifiable(logsNotifier.value);

  /// Memuat riwayat log dari penyimpanan lokal saat aplikasi dinyalakan
  static Future<void> init([SharedPreferences? prefs]) async {
    try {
      _prefs = prefs ?? await SharedPreferences.getInstance();
      await _prefs?.remove(legacyStorageKey);
      final raw = _prefs?.getString(storageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = json.decode(raw) as List<dynamic>;
        final restored = decoded
            .map((e) => LogEntry.fromMap(Map<String, dynamic>.from(e as Map)))
            .toList();
        logsNotifier.value = restored;
      }
    } catch (_) {}
    info('SYSTEM', 'AppLogger diinisialisasi (Runtime Tracing Mode Aktif)');
  }

  /// Mencatat log berlevel INFO (aktivitas normal, navigasi, request dimulai)
  static void info(String tag, String message, {String? detail, String? userId}) {
    _record(LogLevel.info, tag, message, detail: detail, userId: userId);
  }

  /// Mencatat log berlevel SUCCESS (operasi CRUD, API, atau GPS berhasil)
  static void success(String tag, String message, {String? detail, String? userId}) {
    _record(LogLevel.success, tag, message, detail: detail, userId: userId);
  }

  /// Mencatat log berlevel WARNING (fallback ke cache lokal, timeout ringan, validasi gagal)
  static void warning(String tag, String message, {Object? error, String? userId}) {
    _record(LogLevel.warning, tag, message, detail: error?.toString(), userId: userId);
  }

  /// Mencatat log berlevel ERROR (exception jaringan, kegagalan autentikasi, crash/error sistem)
  static void error(String tag, String message,
      {Object? error, StackTrace? stackTrace, String? userId}) {
    String? detailText = error?.toString();
    if (stackTrace != null) {
      final firstLines = stackTrace.toString().split('\n').take(3).join(' | ');
      detailText = detailText != null ? '$detailText\n$firstLines' : firstLines;
    }
    _record(LogLevel.error, tag, message, detail: detailText, userId: userId);
  }

  static void _record(
    LogLevel level,
    String tag,
    String message, {
    String? detail,
    String? userId,
  }) {
    final now = DateTime.now();
    final entry = LogEntry(
      id: 'log-${now.microsecondsSinceEpoch}',
      timestamp: now,
      level: level,
      tag: tag.toUpperCase(),
      message: message,
      detail: detail,
      userId: userId ?? _activeUserId,
    );

    // 1. Cetak ke konsol terminal secara terstruktur
    debugPrint(entry.toConsoleString());

    // 2. Simpan ke memori reaktif (ring buffer maksimal 200 log terbaru)
    final updated = <LogEntry>[entry, ...logsNotifier.value];
    if (updated.length > maxLogs) {
      updated.removeRange(maxLogs, updated.length);
    }
    logsNotifier.value = updated;

    // 3. Persistensi asinkron ke SharedPreferences
    _persistAsync(updated);
  }

  static Future<void> _persistAsync(List<LogEntry> list) async {
    final p = _prefs;
    if (p == null) return;
    try {
      final encoded = json.encode(list.take(maxLogs).map((e) => e.toMap()).toList());
      await p.setString(storageKey, encoded);
    } catch (_) {}
  }

  /// Menghapus log yang terlihat oleh akun aktif (log akun itu + log sistem umum).
  /// Log milik akun lain di perangkat yang sama tidak ikut terhapus.
  static Future<void> clearVisible() async {
    final remaining = logsNotifier.value
        .where((e) => !isVisibleToActiveUser(e))
        .toList();
    logsNotifier.value = remaining;
    await _persistAsync(remaining);
  }

  /// Menghapus seluruh catatan log
  static Future<void> clear() async {
    logsNotifier.value = [];
    try {
      await _prefs?.remove(storageKey);
    } catch (_) {}
  }
}
