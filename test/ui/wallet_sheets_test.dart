import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/modules/wallets/wallets_page.dart';
import '../engine/test_helpers.dart';

void main() {
  // Satu test: makeEngine berbagi satu DB in-memory antar test.
  testWidgets('Sheet Tambah/Kurang & Transfer: tampil rapi dan bisa simpan',
      (tester) async {
    late CoreController core;
    await tester.runAsync(() async {
      final (e, _) = await makeEngine(DateTime(2026, 12, 2, 9));
      await e.completeOnboarding(capital: 1000000, plan: dailyPlan());
      core = Get.put(CoreController(e), permanent: true);
      await core.refresh(roll: false);
    });
    tester.view.physicalSize = const Size(360 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    void expectNoErrors(String why) =>
        expect(tester.takeException(), isNull, reason: why);

    Future<void> frames([int n = 8]) async {
      for (var i = 0; i < n; i++) {
        await tester
            .runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      await tester.pumpWidget(GetMaterialApp(
          key: UniqueKey(),
          themeMode: mode,
          theme: ThemeData.light(),
          darkTheme: ThemeData.dark(),
          home: const Scaffold(body: SizedBox())));

      // ── Tambah / Kurang ──
      showAdjustSheet(wallet: 'main', direction: 'in');
      await frames();
      expect(find.text('Tambah saldo'), findsWidgets, reason: '$mode');
      await tester.tap(find.text('Kurangi saldo').first);
      await tester.pump();
      await tester.tap(find.text('Tambah saldo').first);
      await tester.pump();
      await tester.tap(find.text('Tabungan'));
      await tester.tap(find.text('Gaji'));
      await tester.enterText(find.byType(TextField).first, '250000');
      await tester.pump();
      expect(find.text('Tambah Rp250.000'), findsOneWidget, reason: '$mode');
      expectNoErrors('$mode adjust');
      await tester.tap(find.text('Tambah Rp250.000'));
      await frames(12);
      expect(find.text('Tambah Rp250.000'), findsNothing,
          reason: '$mode: sheet tertutup setelah simpan');

      // ── Transfer ──
      // Biarkan toast "Tersimpan" (5 dtk) selesai agar tidak menutupi tombol.
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      showTransferSheet(from: 'main');
      await frames();
      expect(find.text('Transfer'), findsWidgets, reason: '$mode');
      await tester.tap(find.byTooltip('Tukar'));
      await tester.pump();
      await tester.tap(find.byTooltip('Tukar'));
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, '50000');
      await tester.pump();
      expect(find.text('Transfer Rp50.000'), findsOneWidget, reason: '$mode');
      // Nominal melebihi saldo → peringatan & tombol nonaktif.
      await tester.enterText(find.byType(TextField).first, '999999999');
      await tester.pump();
      expect(find.textContaining('kurang'), findsWidgets, reason: '$mode');
      await tester.enterText(find.byType(TextField).first, '50000');
      await tester.pump();
      expectNoErrors('$mode transfer');
      await tester.tap(find.text('Transfer Rp50.000'));
      await frames(12);
      expect(find.text('Transfer Rp50.000'), findsNothing,
          reason: '$mode: sheet tertutup setelah simpan');
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 100)); // toast selesai
      }
    }

    // 2× (tambah 250rb ke Tabungan, transfer 50rb Utama → Tabungan)
    expect(core.savings.value, 600000);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });
}
