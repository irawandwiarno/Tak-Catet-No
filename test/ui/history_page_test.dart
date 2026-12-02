import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/domain/models.dart';
import 'package:jatah/modules/history/history_page.dart';
import '../engine/test_helpers.dart';

void main() {
  // Satu test: makeEngine berbagi satu DB in-memory antar test.
  testWidgets('Riwayat: daftar per tanggal, filter, sheet rentang & detail',
      (tester) async {
    late CoreController core;
    await tester.runAsync(() async {
      final (e, clock) = await makeEngine(DateTime(2026, 12, 2, 9));
      await e.completeOnboarding(capital: 1000000, plan: dailyPlan());
      await e.postExpense(ExpenseDraft(
          amount: 15000,
          note: 'Nasi goreng spesial pakai telur',
          occurredAt: clock.t));
      // Melebihi jatah → dana dari beberapa dompet (badge rincian).
      await e.postExpense(ExpenseDraft(amount: 45000, occurredAt: clock.t));
      await e.addIncome(wallet: 'main', amount: 250000, note: 'Gaji');
      await e.transfer(from: 'main', to: 'savings', amount: 50000);
      core = Get.put(CoreController(e), permanent: true);
      await core.refresh(roll: false);
    });
    Get.put(HistoryController());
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

    await tester
        .pumpWidget(const GetMaterialApp(home: Scaffold(body: HistoryPage())));
    await settle();

    expect(find.text('Hari ini'), findsWidgets); // header grup tanggal
    expect(find.text('Nasi goreng spesial pakai telur'), findsOneWidget);
    expect(find.text('Semua waktu'), findsOneWidget);
    expect(tester.takeException(), isNull);

    for (final t in ['Jatah', 'Tabungan', 'Utama', 'Semua']) {
      await tester.tap(find.text(t).first);
      await settle();
      expect(tester.takeException(), isNull, reason: t);
    }

    // Sheet rentang → preset 7 hari.
    await tester.tap(find.text('Semua waktu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('7 hari terakhir'));
    await tester.pump(const Duration(milliseconds: 400));
    await settle();
    expect(find.text('7 hari terakhir'), findsOneWidget); // label pill
    expect(tester.takeException(), isNull);

    // Detail transaksi.
    await tester.tap(find.text('Nasi goreng spesial pakai telur'));
    await settle();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Batalkan'), findsOneWidget);
    expect(find.text('Waktu'), findsOneWidget);
    expect(tester.takeException(), isNull);
    Get.back();
    await tester.pump(const Duration(milliseconds: 400));

    // Pencarian tanpa hasil → empty state.
    await tester.enterText(find.byType(TextField), 'zzzz');
    await tester.pump(const Duration(milliseconds: 400));
    await settle();
    expect(find.textContaining('Tidak ada hasil'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });
}
