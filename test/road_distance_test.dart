import 'package:flutter_test/flutter_test.dart';
import 'package:serviceku/models/workshop_model.dart';

void main() {
  const ws = Workshop(
    id: 'osm-1',
    nama: 'Bengkel Puncak Motor',
    kategori: 'Bengkel Umum',
    alamat: 'Balikpapan',
    latitude: -1.2166472,
    longitude: 116.8551501,
    rating: 4.6,
    totalUlasan: 10,
    jamBuka: '-',
    nomorTelepon: '-',
  );

  test('tanpa data OSRM: jarak ditandai sebagai perkiraan (±)', () {
    expect(ws.isRoadDistance, isFalse);
    expect(ws.jarakLabel(-1.2379, 116.8529), startsWith('± '));
  });

  test('dengan data OSRM: jarak jalan asli dipakai tanpa tanda ±', () {
    final road = ws.copyWith(customDistanceKm: 5.6);
    expect(road.isRoadDistance, isTrue);
    expect(road.hitungJarak(-1.2379, 116.8529), 5.6);
    expect(road.jarakLabel(-1.2379, 116.8529), '5.6 km');
  });

  test('URL rute memakai tujuan yang sama dengan profil bengkel', () {
    final url = ws.getGoogleMapsDirectionUrl(-1.2379, 116.8529);
    expect(url, contains('destination=${Uri.encodeComponent(ws.googleMapsQuery)}'));
    expect(url, isNot(contains('destination=-1.2166472,116.8551501')));
    expect(ws.getGoogleMapsSearchUrl(), contains(Uri.encodeComponent(ws.googleMapsQuery)));
  });
}
