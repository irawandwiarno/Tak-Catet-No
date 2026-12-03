import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/modules/expense/expense_page.dart';
import '../engine/test_helpers.dart';

void main() {
  testWidgets('Catat pengeluaran: tampil rapi, sumber dana, kurang, simpan',
      (tester) async {
    late CoreController core;
    await tester.runAsync(() async {
      final (e, _) = await makeEngine(uiNow());
      await e.completeOnboarding(
          capital: 200000, plan: dailyPlan(amount: 50000));
      core = Get.put(CoreController(e), permanent: true);
      await core.refresh(roll: false);
    });
    tester.view.physicalSize = const Size(360 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    Future<void> frames([int n = 6]) async {
      for (var i = 0; i < n; i++) {
        await tester
            .runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      final e = Get.put(ExpenseController());
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(GetMaterialApp(
          key: UniqueKey(),
          themeMode: mode,
          theme: ThemeData.light(),
          darkTheme: ThemeData.dark(),
          home: const ExpensePage()));
      await frames();
      expect(find.text('Catat pengeluaran'), findsOneWidget);
      expect(find.text('Simpan'), findsOneWidget, reason: '$mode');
      expect(tester.takeException(), isNull, reason: '$mode awal');

      // Nominal → tombol menampilkan nominal, sisa jatah dihitung.
      await tester.tap(find.text('15rb'));
      await tester.pump();
      expect(find.text('Simpan Rp15.000'), findsOneWidget);
      final left = core.allowance.value - 15000;
      expect(
          find.textContaining(
              '→ Rp${left.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]}.')}'),
          findsOneWidget);

      // Sumber Tabungan (kosong) → peringatan dana kurang.
      await tester.tap(find.text('Tabungan'));
      await tester.pump();
      expect(find.text('Dana kurang Rp15.000'), findsOneWidget);
      await tester.tap(find.text('Auto'));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: '$mode sumber');

      // Sheet tanggal.
      await tester.ensureVisible(find.text('Tanggal'));
      await tester.pump();
      await tester.tap(find.text('Tanggal'));
      await frames(5);
      expect(find.text('Pilih tanggal…'), findsOneWidget);
      await tester.tap(find.text('Kemarin').last);
      await frames(5);
      final now = DateTime.now();
      expect(e.date.value, DateTime(now.year, now.month, now.day - 1));
      expect(find.text('Kemarin'), findsOneWidget, reason: 'baris tanggal');
      expect(tester.takeException(), isNull, reason: '$mode tanggal');

      // Jatah baru dimulai hari ini → kembali ke "Hari ini" sebelum simpan.
      await frames(5); // sheet sebelumnya selesai menutup
      await tester.ensureVisible(find.text('Tanggal'));
      await tester.pump();
      await tester.tap(find.text('Tanggal'));
      await frames(5);
      await tester.tap(find.text('Hari ini').last);
      await frames(5);

      // Simpan → saldo jatah berkurang.
      final before = core.allowance.value;
      await tester.tap(find.text('Simpan Rp15.000'));
      await frames(10);
      expect(core.allowance.value, before - 15000, reason: '$mode simpan');
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 100)); // toast
      }

      await tester.pumpWidget(const SizedBox());
      Get.delete<ExpenseController>(force: true);
    }

    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });
}
