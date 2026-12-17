import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serviceku/models/service_component.dart';
import 'package:serviceku/models/service_history.dart';
import 'package:serviceku/providers/service_provider.dart';
import 'package:serviceku/repositories/service_repository.dart';
import 'package:serviceku/utils/component_calculator.dart';
import 'package:serviceku/utils/password_hasher.dart';
import 'package:shared_preferences/shared_preferences.dart';

ServiceHistory _servis(String id, int km, DateTime createdAt) => ServiceHistory(
      id: id,
      jenisServis: 'Oli Mesin',
      odometer: km,
      totalBiaya: 50000,
      status: 'Selesai',
      createdAt: createdAt,
    );

Future<ProviderContainer> _container() async {
  final prefs = await SharedPreferences.getInstance();
  final c = ProviderContainer(overrides: [sharedPreferencesProvider.overrideWithValue(prefs)]);
  await c.read(authProvider.future);
  return c;
}

void main() {
  group('Jadwal servis', () {
    test('servis lama yang diinput belakangan tidak menggeser jadwal', () {
      final oli = ServiceComponent.defaultPresets.first; // interval 2500 km
      // Urutan repository: data yang terakhir diinput (createdAt terbaru) di depan
      final history = [
        _servis('lama', 5000, DateTime(2026, 12, 10)),
        _servis('baru', 10000, DateTime(2026, 12, 1)),
      ];
      final s = ComponentCalculator.evaluate(
        component: oli,
        historyList: history,
        currentOdo: 10000,
      );
      expect(s.lastServicedKm, 10000);
      expect(s.nextServiceKm, 12500);
      expect(s.isOverdue, isFalse);
    });
  });

  group('Kata sandi', () {
    test('disimpan sebagai hash + salt dan bisa diverifikasi', () {
      final record = PasswordHasher.createRecord('rahasia123');
      expect(record.values.any((v) => v.contains('rahasia123')), isFalse);
      expect(PasswordHasher.verify(record, 'rahasia123'), isTrue);
      expect(PasswordHasher.verify(record, 'salah'), isFalse);
    });

    test('registrasi tidak menyimpan kata sandi teks biasa', () async {
      SharedPreferences.setMockInitialValues({});
      final c = await _container();
      await c.read(authProvider.notifier).register('Andi', 'andi@gmail.com', 'rahasia123');
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('servisku_registered_users_v2')!;
      expect(raw.contains('rahasia123'), isFalse);
      expect(raw.contains('passwordHash'), isTrue);
      c.dispose();
    });

    test('akun lama berkata sandi teks biasa dimigrasi ke hash dan tetap bisa login', () async {
      SharedPreferences.setMockInitialValues({
        'servisku_registered_users_v2': json.encode([
          {
            'id': 'usr-1',
            'nama': 'Lama',
            'email': 'lama@gmail.com',
            'password': 'pass-lama',
            'createdAt': DateTime(2026).toIso8601String(),
            'isGuest': false,
          }
        ]),
      });
      final c = await _container();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('servisku_registered_users_v2')!.contains('pass-lama'), isFalse);

      await expectLater(
        c.read(authProvider.notifier).login('lama@gmail.com', 'tebakan'),
        throwsA(isA<Exception>()),
      );
      await c.read(authProvider.notifier).login('lama@gmail.com', 'pass-lama');
      expect(c.read(authProvider).value?.email, 'lama@gmail.com');
      c.dispose();
    });
  });

  group('Data per akun', () {
    test('riwayat servis akun A tidak terlihat oleh akun B, dan kembali saat A login lagi', () async {
      SharedPreferences.setMockInitialValues({});
      final c = await _container();
      final auth = c.read(authProvider.notifier);

      await auth.register('A', 'a@gmail.com', 'passA123');
      await c.read(serviceHistoryProvider.future);
      await c.read(serviceHistoryProvider.notifier)
          .addService(_servis('s-a', 3000, DateTime(2026, 12, 1)));
      expect((await c.read(serviceHistoryProvider.future)).length, 1);

      await auth.logout();
      await auth.register('B', 'b@gmail.com', 'passB123');
      expect(await c.read(serviceHistoryProvider.future), isEmpty);

      await auth.logout();
      await auth.login('a@gmail.com', 'passA123');
      final aHistory = await c.read(serviceHistoryProvider.future);
      expect(aHistory.map((e) => e.id), ['s-a']);
      c.dispose();
    });

    test('data versi lama (kunci bersama) dipindahkan ke akun yang pertama login', () async {
      SharedPreferences.setMockInitialValues({
        ServiceRepository.storageKey:
            json.encode([_servis('legacy', 1000, DateTime(2026)).toMap()]),
      });
      final prefs = await SharedPreferences.getInstance();
      final repo = ServiceRepository(prefs: prefs, userKey: 'usr-1');
      final list = await repo.fetchServiceHistory();
      expect(list.map((e) => e.id), ['legacy']);
      expect(prefs.containsKey(ServiceRepository.storageKey), isFalse);

      final other = ServiceRepository(prefs: prefs, userKey: 'usr-2');
      expect(await other.fetchServiceHistory(), isEmpty);
    });
  });
}
