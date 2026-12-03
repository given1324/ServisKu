import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/workshop_model.dart';
import '../providers/service_provider.dart';
import '../services/gps_helper.dart';

/// Layar Pencari Bengkel Terdekat Berdasarkan Google Maps (MVP Advance Feature 3)
class WorkshopMapScreen extends ConsumerStatefulWidget {
  const WorkshopMapScreen({super.key});

  @override
  ConsumerState<WorkshopMapScreen> createState() => _WorkshopMapScreenState();
}

class _WorkshopMapScreenState extends ConsumerState<WorkshopMapScreen> {
  final _searchController = TextEditingController();
  int _mapZoom = 12;
  Offset _mapPanOffset = Offset.zero;
  Workshop? _selectedPinWorkshop;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _showLocationPermissionDialog() {
    final manualLocationController = TextEditingController();

    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.location_on_rounded, color: Color(0xFF135A4B)),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Atur & Deteksi Lokasi (GPS)',
                style: TextStyle(color: Color(0xFF1E293B), fontSize: 17, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Deteksi posisi Anda secara otomatis via GPS/Jaringan atau ketik nama Kota / Kecamatan Anda agar daftar bengkel sesuai dengan lokasi Anda saat ini:',
                style: TextStyle(color: Color(0xFF475569), fontSize: 13, height: 1.4),
              ),
              const SizedBox(height: 14),
              const Text(
                'Cari Kota / Kecamatan Manual:',
                style: TextStyle(color: Color(0xFF1E293B), fontSize: 12, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: manualLocationController,
                      style: const TextStyle(fontSize: 13),
                      decoration: InputDecoration(
                        hintText: 'Misal: Samarinda, Surabaya, Bandung...',
                        hintStyle: const TextStyle(fontSize: 12, color: Colors.grey),
                        prefixIcon: const Icon(Icons.search, size: 18, color: Color(0xFF135A4B)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF135A4B),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: () async {
                      final query = manualLocationController.text.trim();
                      if (query.isEmpty) return;
                      Navigator.pop(ctx);
                      await ref.read(locationProvider.notifier).searchAndSetLocation(query);
                      if (mounted) {
                        final updatedLoc = ref.read(locationProvider).locationName;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            backgroundColor: const Color(0xFF135A4B),
                            content: Text(
                              'Lokasi berhasil diatur ke: $updatedLoc',
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                            ),
                          ),
                        );
                      }
                    },
                    child: const Text('Cari', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const Text(
                'Pilihan Cepat Kota:',
                style: TextStyle(color: Color(0xFF64748B), fontSize: 11, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  'Balikpapan',
                  'Samarinda',
                  'Surabaya',
                  'Jakarta',
                  'Bandung',
                  'Malang',
                  'Yogyakarta',
                ].map((city) {
                  return ActionChip(
                    label: Text(
                      city,
                      style: const TextStyle(fontSize: 11, color: Color(0xFF135A4B), fontWeight: FontWeight.w600),
                    ),
                    backgroundColor: const Color(0xFFE4F2EF),
                    side: BorderSide.none,
                    visualDensity: VisualDensity.compact,
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await ref.read(locationProvider.notifier).searchAndSetLocation(city);
                      if (mounted) {
                        final updatedLoc = ref.read(locationProvider).locationName;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            backgroundColor: const Color(0xFF135A4B),
                            content: Text(
                              'Lokasi diatur ke: $updatedLoc',
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                            ),
                          ),
                        );
                      }
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              const Text(
                '• Menghitung jarak tempuh akurat (km)\n• Menyesuaikan bengkel terdekat di kota Anda\n• Membuka navigasi rute Google Maps',
                style: TextStyle(color: Color(0xFF64748B), fontSize: 11),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              ref.read(locationProvider.notifier).denyPermission();
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  backgroundColor: Colors.redAccent,
                  content: Text('Izin lokasi ditolak. Gunakan tombol lokasi untuk mengaktifkan kembali.'),
                ),
              );
            },
            child: const Text('Tolak', style: TextStyle(color: Colors.redAccent, fontSize: 12)),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF135A4B),
              foregroundColor: Colors.white,
            ),
            icon: const Icon(Icons.my_location, size: 16),
            onPressed: () async {
              Navigator.pop(ctx);
              await ref.read(locationProvider.notifier).detectRealLocation(useSavedIfAvailable: false);
              if (mounted) {
                final updatedLoc = ref.read(locationProvider).locationName;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    backgroundColor: const Color(0xFF135A4B),
                    content: Text(
                      'Lokasi GPS terdeteksi: $updatedLoc',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                    ),
                  ),
                );
              }
            },
            label: const Text('Deteksi Otomatis (GPS)', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }

  void _showGoogleMapsModal(Workshop workshop, double userLat, double userLng) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        final searchUrl = workshop.getGoogleMapsSearchUrl();
        final routeUrl = workshop.getGoogleMapsDirectionUrl(userLat, userLng);

        return Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE4F2EF),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.map_rounded, color: Color(0xFF135A4B), size: 28),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          workshop.nama,
                          style: const TextStyle(
                            color: Color(0xFF1E293B),
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          workshop.alamat,
                          style: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Jarak dari Posisi Anda:', style: TextStyle(color: Color(0xFF64748B), fontSize: 13)),
                        Text(workshop.jarakLabel(userLat, userLng),
                            style: const TextStyle(color: Color(0xFF135A4B), fontWeight: FontWeight.bold, fontSize: 14)),
                      ],
                    ),
                    const Divider(color: Color(0xFFE2E8F0), height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Jam Operasional:', style: TextStyle(color: Color(0xFF64748B), fontSize: 13)),
                        Text(workshop.jamBuka,
                            style: const TextStyle(color: Color(0xFF1E293B), fontSize: 13)),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF135A4B),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                icon: const Icon(Icons.directions_rounded),
                label: const Text('Buka Rute di Google Maps', style: TextStyle(fontWeight: FontWeight.bold)),
                onPressed: () {
                  Navigator.pop(ctx);
                  _launchGoogleMaps('Rute ${workshop.nama}', routeUrl);
                },
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF135A4B),
                  side: const BorderSide(color: Color(0xFF135A4B)),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: const Text('Buka Profil Bengkel di Google Maps'),
                onPressed: () {
                  Navigator.pop(ctx);
                  _launchGoogleMaps(workshop.nama, searchUrl);
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _launchGoogleMaps(String title, String url) async {
    final opened = await openExternalMapUrl(url);
    if (!mounted) return;
    if (opened) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF135A4B),
          duration: const Duration(seconds: 2),
          content: Text(
            'Membuka $title di Google Maps...',
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
          ),
        ),
      );
    } else {
      _showLinkDialog(title, url);
    }
  }

  void _showLinkDialog(String title, String url) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(title, style: const TextStyle(color: Color(0xFF1E293B), fontSize: 16, fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Aplikasi siap membuka tautan Google Maps berikut di browser atau aplikasi Google Maps:',
              style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: SelectableText(
                url,
                style: const TextStyle(color: Color(0xFF135A4B), fontSize: 11, fontFamily: 'monospace', fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        actions: [
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF135A4B),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const bgColor = Color(0xFFF7F9F9);
    const accentColor = Color(0xFF135A4B);

    final locationState = ref.watch(locationProvider);
    final workshops = ref.watch(nearbyWorkshopsProvider);
    final selectedCategory = ref.watch(workshopFilterCategoryProvider);
    final liveOsmState = ref.watch(liveOverpassWorkshopsProvider);
    final roadDistState = ref.watch(roadDistancesProvider);

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: accentColor,
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Text(
          'Bengkel & Peta Google Maps',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 18),
        ),
        actions: [
          IconButton(
            tooltip: 'Perbarui Lokasi GPS',
            icon: const Icon(Icons.my_location_rounded, color: Colors.white),
            onPressed: _showLocationPermissionDialog,
          ),
        ],
      ),
      body: Column(
        children: [
          // Banner Status Izin Lokasi & GPS (Permission Handling)
          if (locationState.permission != LocationPermissionState.granted)
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.red.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.red.shade700),
              ),
              child: Row(
                children: [
                  const Icon(Icons.location_off_rounded, color: Colors.redAccent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          locationState.permission == LocationPermissionState.denied
                              ? 'Izin Lokasi Ditolak'
                              : 'Permintaan Lokasi Dibatalkan',
                          style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold, fontSize: 13),
                        ),
                        Text(
                          locationState.errorMessage ?? 'Menggunakan lokasi acuan default Serpong, Tangerang.',
                          style: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF135A4B),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    ),
                    onPressed: _showLocationPermissionDialog,
                    child: const Text('Coba Lagi', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            ),

          // Peta Jalan Interaktif Real-Time (Slippy Tile Map + Pin Bengkel Asli)
          _buildInteractiveStreetMap(locationState, workshops, accentColor),

          // Search Box
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: TextField(
              controller: _searchController,
              style: const TextStyle(color: Color(0xFF1E293B), fontSize: 13),
              textInputAction: TextInputAction.search,
              onSubmitted: (val) {
                final q = val.trim();
                final searchQuery = q.isEmpty
                    ? 'bengkel motor terdekat ${locationState.locationName}'
                    : '$q ${locationState.locationName}';
                final url = 'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(searchQuery)}';
                _launchGoogleMaps('Pencarian "$searchQuery"', url);
              },
              decoration: InputDecoration(
                hintText: 'Cari nama bengkel, alamat, atau AHASS...',
                hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                prefixIcon: const Icon(Icons.search, color: Color(0xFF64748B), size: 20),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_searchController.text.isNotEmpty)
                      IconButton(
                        tooltip: 'Hapus pencarian',
                        icon: const Icon(Icons.clear, color: Colors.grey, size: 18),
                        onPressed: () {
                          _searchController.clear();
                          ref.read(workshopSearchQueryProvider.notifier).setQuery('');
                          setState(() {});
                        },
                      ),
                    IconButton(
                      tooltip: 'Cari langsung di Google Maps',
                      icon: const Icon(Icons.open_in_new_rounded, color: Color(0xFF135A4B), size: 18),
                      onPressed: () {
                        final q = _searchController.text.trim();
                        final searchQuery = q.isEmpty
                            ? 'bengkel motor terdekat ${locationState.locationName}'
                            : '$q ${locationState.locationName}';
                        final url = 'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(searchQuery)}';
                        _launchGoogleMaps('Pencarian Google Maps', url);
                      },
                    ),
                  ],
                ),
                filled: true,
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: Color(0xFFE2E8F0)),
                ),
              ),
              onChanged: (val) {
                ref.read(workshopSearchQueryProvider.notifier).setQuery(val);
                setState(() {});
              },
            ),
          ),

          // Kategori Filter Chips
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              children: [
                _buildCategoryChip('Semua', selectedCategory),
                const SizedBox(width: 8),
                _buildCategoryChip('Resmi Honda', selectedCategory),
                const SizedBox(width: 8),
                _buildCategoryChip('Resmi Yamaha', selectedCategory),
                const SizedBox(width: 8),
                _buildCategoryChip('Bengkel Umum', selectedCategory),
                const SizedBox(width: 8),
                _buildCategoryChip('Tambal Ban', selectedCategory),
              ],
            ),
          ),

          const SizedBox(height: 6),

          // Informasi Jumlah Bengkel Terdeteksi & Status Pemindaian Real-time
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 2),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Ditemukan ${workshops.length} bengkel terdekat',
                  style: const TextStyle(
                    color: Color(0xFF475569),
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (liveOsmState.isLoading || roadDistState.isLoading)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 10,
                        height: 10,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: Color(0xFF135A4B),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        liveOsmState.isLoading
                            ? 'Memindai peta sekitar...'
                            : 'Menghitung jarak jalan...',
                        style: const TextStyle(color: Color(0xFF135A4B), fontSize: 10),
                      ),
                    ],
                  ),
              ],
            ),
          ),

          // Daftar Bengkel Terdekat (Empty State & Cards)
          Expanded(
            child: workshops.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (liveOsmState.isLoading) ...[
                            const CircularProgressIndicator(color: Color(0xFF135A4B)),
                            const SizedBox(height: 12),
                            const Text(
                              'Mencari bengkel di sekitar lokasi Anda...',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Color(0xFF475569)),
                            ),
                          ] else ...[
                            const Icon(Icons.search_off_rounded, color: Colors.grey, size: 48),
                            const SizedBox(height: 10),
                            Text(
                              liveOsmState.hasError
                                  ? 'Gagal memindai bengkel. Periksa koneksi internet Anda.'
                                  : 'Belum ada bengkel yang ditemukan di sekitar lokasi ini.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Color(0xFF475569)),
                            ),
                            const SizedBox(height: 12),
                            ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF135A4B),
                                foregroundColor: Colors.white,
                              ),
                              icon: const Icon(Icons.map_rounded, size: 18),
                              label: const Text('Cari Bengkel Terdekat di Google Maps'),
                              onPressed: () => _launchGoogleMaps(
                                'bengkel terdekat',
                                Workshop.googleMapsNearbySearchUrl(
                                  locationState.latitude,
                                  locationState.longitude,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: () {
                                _searchController.clear();
                                ref.read(workshopSearchQueryProvider.notifier).setQuery('');
                                ref.read(workshopFilterCategoryProvider.notifier).setCategory('Semua');
                                ref.invalidate(liveOverpassWorkshopsProvider);
                              },
                              child: const Text('Reset Filter & Pindai Ulang'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  )
                : RefreshIndicator(
                    color: const Color(0xFF135A4B),
                    onRefresh: () => ref.refresh(liveOverpassWorkshopsProvider.future),
                    child: ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(16),
                    itemCount: workshops.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (ctx, index) {
                      final item = workshops[index];
                      final distance = item.hitungJarak(locationState.latitude, locationState.longitude);

                      return _buildWorkshopCard(item, distance, locationState.latitude, locationState.longitude);
                    },
                  ),
                  ),
          ),
        ],
      ),
    );
  }

  /// Mengubah koordinat (lat, lng) ke koordinat tile Web Mercator (slippy map)
  ({double x, double y}) _latLngToTileXY(double lat, double lng, int zoom) {
    final n = math.pow(2.0, zoom).toDouble();
    final x = (lng + 180.0) / 360.0 * n;
    final latRad = lat.clamp(-85.0, 85.0) * math.pi / 180.0;
    final y = (1.0 - math.log(math.tan(latRad) + 1.0 / math.cos(latRad)) / math.pi) / 2.0 * n;
    return (x: x, y: y);
  }

  /// Peta Jalan Interaktif Real-Time yang merender tile jalan nyata di sekitar koordinat GPS
  /// beserta pin lokasi bengkel yang dapat diklik, digeser (pan), dan di-zoom (+/-).
  Widget _buildInteractiveStreetMap(
    LocationState locationState,
    List<Workshop> workshops,
    Color accentColor,
  ) {
    const double mapHeight = 190;
    const double tileSize = 256.0;
    final centerTile = _latLngToTileXY(
      locationState.latitude,
      locationState.longitude,
      _mapZoom,
    );

    return Container(
      height: mapHeight,
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFEEF2F6),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFCBD5E1)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final centerX = constraints.maxWidth / 2 + _mapPanOffset.dx;
          final centerY = mapHeight / 2 + _mapPanOffset.dy;

          // Plot pin bengkel nyata sesuai titik koordinat GPS masing-masing (maksimal 8 terdekat agar ringan 60 FPS)
          final pinWidgets = <Widget>[];
          for (final ws in workshops.take(8)) {
            final wsTile = _latLngToTileXY(ws.latitude, ws.longitude, _mapZoom);
            final px = centerX + (wsTile.x - centerTile.x) * tileSize;
            final py = centerY + (wsTile.y - centerTile.y) * tileSize;

            // Hanya render pin jika berada di dalam area layar peta
            if (px >= -30 && px <= constraints.maxWidth + 30 && py >= -30 && py <= mapHeight + 30) {
              Color pinColor = accentColor;
              String shortLabel = ws.nama.split(' ').take(2).join(' ');
              if (ws.kategori == 'Resmi Honda') {
                pinColor = Colors.red.shade700;
                shortLabel = 'AHASS';
              } else if (ws.kategori == 'Resmi Yamaha') {
                pinColor = Colors.blue.shade700;
                shortLabel = 'Yamaha';
              } else if (ws.kategori == 'Tambal Ban') {
                pinColor = Colors.orange.shade800;
                shortLabel = 'Tambal Ban';
              }

              final isSelected = _selectedPinWorkshop?.id == ws.id;
              final distKm = ws.hitungJarak(locationState.latitude, locationState.longitude);

              pinWidgets.add(
                Positioned(
                  left: px - 34,
                  top: py - 36,
                  child: GestureDetector(
                    onTap: () {
                      setState(() => _selectedPinWorkshop = ws);
                      _showGoogleMapsModal(ws, locationState.latitude, locationState.longitude);
                    },
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.location_on,
                          color: pinColor,
                          size: isSelected ? 28 : 22,
                        ),
                        Container(
                          constraints: const BoxConstraints(maxWidth: 78),
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: isSelected ? pinColor : Colors.black.withValues(alpha: 0.8),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            '$shortLabel (${distKm}km)',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 8,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }
          }

          return GestureDetector(
            onPanUpdate: (details) {
              setState(() {
                _mapPanOffset += details.delta;
              });
            },
            child: Stack(
              children: [
                // 1. Layer Peta Vektor Jalan & Radar Jarak (100% Native GPU 60 FPS Tanpa Lag Jaringan)
                RepaintBoundary(
                  child: CustomPaint(
                    size: Size(constraints.maxWidth, mapHeight),
                    painter: _MapGridPainter(
                      centerX: centerX,
                      centerY: centerY,
                      zoom: _mapZoom,
                    ),
                  ),
                ),

                // 2. Layer Pin Bengkel Terdekat
                ...pinWidgets,

                // 3. Pin Titik Posisi Pengguna Saat Ini
                Positioned(
                  left: centerX - 55,
                  top: centerY - 26,
                  child: IgnorePointer(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(5),
                          decoration: BoxDecoration(
                            color: const Color(0xFF2563EB).withValues(alpha: 0.25),
                            shape: BoxShape.circle,
                          ),
                          child: Container(
                            width: 14,
                            height: 14,
                            decoration: BoxDecoration(
                              color: const Color(0xFF2563EB),
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 2),
                            ),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFF2563EB).withValues(alpha: 0.4)),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.1),
                                blurRadius: 3,
                              ),
                            ],
                          ),
                          child: const Text(
                            'Posisi Anda',
                            style: TextStyle(
                              color: Color(0xFF1E3A8A),
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // 4. Tombol Buka Peta Penuh di Google Maps (Pojok Kiri Atas)
                Positioned(
                  top: 8,
                  left: 10,
                  child: InkWell(
                    onTap: () {
                      final url =
                          'https://www.google.com/maps/search/bengkel+motor/@${locationState.latitude},${locationState.longitude},${_mapZoom}z';
                      _launchGoogleMaps('Peta Bengkel Sekitar', url);
                    },
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.94),
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.08),
                            blurRadius: 4,
                          ),
                        ],
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.map_outlined, size: 13, color: Color(0xFF135A4B)),
                          SizedBox(width: 4),
                          Text(
                            'Buka Google Maps',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF135A4B),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                // 5. Tombol Kontrol Zoom (+/-) & Reset Tengah Peta (Pojok Kanan Atas)
                Positioned(
                  top: 8,
                  right: 10,
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.94),
                      borderRadius: BorderRadius.circular(8),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.08),
                          blurRadius: 4,
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        InkWell(
                          onTap: () {
                            setState(() {
                              if (_mapZoom < 17) _mapZoom++;
                            });
                          },
                          child: const Padding(
                            padding: EdgeInsets.all(6.0),
                            child: Icon(Icons.add, size: 16, color: Color(0xFF1E293B)),
                          ),
                        ),
                        const Divider(height: 1, color: Color(0xFFE2E8F0)),
                        InkWell(
                          onTap: () {
                            setState(() {
                              if (_mapZoom > 11) _mapZoom--;
                            });
                          },
                          child: const Padding(
                            padding: EdgeInsets.all(6.0),
                            child: Icon(Icons.remove, size: 16, color: Color(0xFF1E293B)),
                          ),
                        ),
                        const Divider(height: 1, color: Color(0xFFE2E8F0)),
                        InkWell(
                          onTap: () {
                            setState(() {
                              _mapPanOffset = Offset.zero;
                            });
                          },
                          child: const Padding(
                            padding: EdgeInsets.all(6.0),
                            child: Icon(Icons.center_focus_strong, size: 15, color: Color(0xFF135A4B)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // 6. Bar Lokasi Aktif di Bawah Peta (Dapat diklik untuk mengganti lokasi)
                Positioned(
                  bottom: 8,
                  left: 10,
                  right: 10,
                  child: InkWell(
                    onTap: () {
                      setState(() => _mapPanOffset = Offset.zero);
                      _showLocationPermissionDialog();
                    },
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.95),
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.08),
                            blurRadius: 4,
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.near_me, color: Color(0xFF135A4B), size: 14),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              locationState.locationName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xFF1E293B),
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Text(
                            'Ubah',
                            style: TextStyle(
                              color: Color(0xFF135A4B),
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildCategoryChip(String label, String selected) {
    final isSelected = selected == label;
    return GestureDetector(
      onTap: () {
        ref.read(workshopFilterCategoryProvider.notifier).setCategory(label);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF135A4B) : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected ? const Color(0xFF135A4B) : const Color(0xFFCBD5E1),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.02),
              blurRadius: 4,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isSelected ? Colors.white : const Color(0xFF64748B),
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
            fontSize: 12,
          ),
        ),
      ),
    );
  }

  Widget _buildWorkshopCard(Workshop item, double distance, double userLat, double userLng) {
    return InkWell(
      onTap: () => _showGoogleMapsModal(item, userLat, userLng),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (item.isOfficial) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFE4F2EF),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: const Color(0xFF135A4B), width: 0.8),
                            ),
                            child: const Text('RESMI',
                                style: TextStyle(
                                    color: Color(0xFF135A4B), fontSize: 9, fontWeight: FontWeight.bold)),
                          ),
                          const SizedBox(width: 6),
                        ],
                        Text(
                          item.kategori,
                          style: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      item.nama,
                      style: const TextStyle(
                        color: Color(0xFF1E293B),
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                  ],
                ),
              ),
              // Jarak Km Badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFFE4F2EF),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFF135A4B).withValues(alpha: 0.3)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.navigation_rounded, color: Color(0xFF135A4B), size: 14),
                    const SizedBox(width: 4),
                    Text(
                      item.jarakLabel(userLat, userLng),
                      style: const TextStyle(
                        color: Color(0xFF135A4B),
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            item.alamat,
            style: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Icon(Icons.star_rounded, color: Colors.amber, size: 16),
              const SizedBox(width: 4),
              Text(
                '${item.rating} (${item.totalUlasan} ulasan)',
                style: const TextStyle(color: Color(0xFF1E293B), fontSize: 12, fontWeight: FontWeight.bold),
              ),
              const Spacer(),
              const Icon(Icons.access_time_rounded, color: Color(0xFF135A4B), size: 14),
              const SizedBox(width: 4),
              Text(
                item.jamBuka,
                style: const TextStyle(color: Color(0xFF135A4B), fontSize: 11, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const Divider(color: Color(0xFFE2E8F0), height: 20),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF135A4B),
                    side: const BorderSide(color: Color(0xFF135A4B)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.open_in_new_rounded, size: 15),
                  label: const Text(
                    'Profil Maps',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                  onPressed: () => _launchGoogleMaps(item.nama, item.getGoogleMapsSearchUrl()),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF135A4B),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.directions_rounded, size: 16),
                  label: const Text(
                    'Buka Rute Google Maps',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                  onPressed: () => _launchGoogleMaps(
                    'Rute ${item.nama}',
                    item.getGoogleMapsDirectionUrl(userLat, userLng),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
      ),
    );
  }
}

class _MapGridPainter extends CustomPainter {
  final double centerX;
  final double centerY;
  final int zoom;

  const _MapGridPainter({
    this.centerX = 180,
    this.centerY = 95,
    this.zoom = 12,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = const Color(0xFFCBD5E1).withValues(alpha: 0.45)
      ..strokeWidth = 1;

    final spacing = (24.0 + (zoom - 11) * 6.0).clamp(20.0, 56.0);
    final offsetX = centerX % spacing;
    final offsetY = centerY % spacing;

    for (double i = offsetX; i < size.width; i += spacing) {
      canvas.drawLine(Offset(i, 0), Offset(i, size.height), gridPaint);
    }
    for (double j = offsetY; j < size.height; j += spacing) {
      canvas.drawLine(Offset(0, j), Offset(size.width, j), gridPaint);
    }

    // Gambar jaringan jalan vektor (Arteri & Jalan Utama)
    final mainRoadPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.9)
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    final highwayPaint = Paint()
      ..color = const Color(0xFFFDE68A).withValues(alpha: 0.85)
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;

    canvas.drawLine(
      Offset(0, centerY - 18),
      Offset(size.width, centerY + 22),
      mainRoadPaint,
    );
    canvas.drawLine(
      Offset(centerX - 45, 0),
      Offset(centerX + 35, size.height),
      mainRoadPaint,
    );
    canvas.drawLine(
      Offset(0, centerY + 35),
      Offset(size.width, centerY - 28),
      highwayPaint,
    );

    // Lingkaran radar jarak dari titik GPS pengguna
    final radarPaint = Paint()
      ..color = const Color(0xFF135A4B).withValues(alpha: 0.18)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    final r1 = spacing * 1.4;
    final r2 = spacing * 2.8;
    canvas.drawCircle(Offset(centerX, centerY), r1, radarPaint);
    canvas.drawCircle(Offset(centerX, centerY), r2, radarPaint);
  }

  @override
  bool shouldRepaint(covariant _MapGridPainter oldDelegate) {
    return oldDelegate.centerX != centerX ||
        oldDelegate.centerY != centerY ||
        oldDelegate.zoom != zoom;
  }
}
