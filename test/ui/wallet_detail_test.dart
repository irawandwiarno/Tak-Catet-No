import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/domain/models.dart';
import 'package:jatah/modules/wallets/wallets_page.dart';
import '../engine/test_helpers.dart';

void main() {
  // Satu test: makeEngine berbagi satu DB in-memory antar test.
  testWidgets('Detail dompet (Utama/Jatah/Tabungan) rapi & filter berfungsi',
      (tester) async {
    await tester.runAsync(() async {
      final (e, clock) = await makeEngine(DateTime(2026, 12, 2, 9));
      await e.completeOnboarding(capital: 1000000, plan: dailyPlan());
      await e.postExpense(ExpenseDraft(
          amount: 15000, note: 'Kopi susu gula aren', occurredAt: clock.t));
      await e.postExpense(ExpenseDraft(amount: 45000, occurredAt: clock.t));
      await e.addIncome(wallet: 'main', amount: 250000, note: 'Gaji');
      await e.transfer(from: 'main', to: 'savings', amount: 50000);
      final core = Get.put(CoreController(e), permanent: true);
      await core.refresh(roll: false);
    });
    tester.view.physicalSize = const Size(360 * 3, 1600 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await tester
            .runAsync(() => Future.delayed(const Duration(milliseconds: 30)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      for (final code in ['main', 'allowance', 'savings']) {
        Get.put(WalletDetailController(code));
        await tester.pumpWidget(GetMaterialApp(
            key: UniqueKey(), // navigator baru tiap iterasi
            themeMode: mode,
            theme: ThemeData.light(),
            darkTheme: ThemeData.dark(),
            home: const WalletDetailPage()));
        await settle();
        final why = '$mode $code';
        expect(find.text('Tambah'), findsOneWidget, reason: why);
        expect(find.text('Semua waktu'), findsOneWidget, reason: why);
        expect(tester.takeException(), isNull, reason: why);

        for (final f in ['Masuk', 'Keluar', 'Auto', 'Manual', 'Semua']) {
          await tester.tap(find.text(f).first);
          await settle();
          expect(tester.takeException(), isNull, reason: '$why $f');
        }

        // Toggle saldo berjalan di app bar.
        final before = find.textContaining('saldo ').evaluate().length;
        await tester.tap(find.byType(IconButton).last);
        await tester.pump();
        expect(find.textContaining('saldo ').evaluate().length,
            lessThan(before == 0 ? 1 : before),
            reason: why);

        // Sheet rentang → Bulan ini.
        await tester.tap(find.text('Semua waktu'));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100)); // animasi sheet
        }
        await tester.tap(find.text('Bulan ini'));
        await tester.pump(const Duration(milliseconds: 400));
        await settle();
        expect(find.text('Bulan ini'), findsOneWidget, reason: why);
        expect(find.text('Rentang waktu'), findsNothing,
            reason: '$why: sheet harus tertutup');
        expect(tester.takeException(), isNull, reason: why);

        Get.delete<WalletDetailController>(force: true);
      }
    }

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });
}
