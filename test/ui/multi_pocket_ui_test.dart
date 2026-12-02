import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/domain/models.dart';
import 'package:jatah/modules/expense/expense_page.dart';
import 'package:jatah/modules/history/history_page.dart';
import 'package:jatah/modules/home/home_page.dart';
import 'package:jatah/modules/wallets/wallets_page.dart';
import '../engine/test_helpers.dart';

void main() {
  testWidgets('Multi-jatah di UI: Beranda, form pengeluaran, sheet, Riwayat',
      (tester) async {
    late CoreController core;
    late String bensin, kos;
    await tester.runAsync(() async {
      final (e, _) = await makeEngine(DateTime(2026, 12, 2, 9));
      await e.completeOnboarding(
          capital: 3000000,
          plan: PlanInput(type: 'daily', amount: 30000, name: 'Makan'));
      bensin = await e
          .addPocket(PlanInput(type: 'weekly', amount: 200000, name: 'Bensin'));
      kos = await e.addPocket(PlanInput(
          type: 'monthly', amount: 1000000, anchorDay: 1, name: 'Kos'));
      await e.setCategoryPocket('c_transport', bensin);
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

    Future<void> show(Widget home) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(GetMaterialApp(key: UniqueKey(), home: home));
      await frames();
    }

    // ── Beranda: kartu jatah bisa digeser ──
    Get.put(HomeController());
    await show(const Scaffold(body: HomePage()));
    expect(find.text('MAKAN · HARIAN'), findsOneWidget);
    await tester.drag(find.byType(PageView), const Offset(-300, 0));
    await frames();
    expect(find.text('BENSIN · MINGGUAN'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'beranda');

    // ── Form pengeluaran: jatah ikut kategori, pilihan manual tidak tertimpa ──
    final e = Get.put(ExpenseController());
    await show(const ExpensePage());
    expect(find.text('Dibebankan ke'), findsOneWidget);
    await tester.tap(find.text('Transportasi'));
    await tester.pump();
    expect(e.pocket.value, bensin, reason: 'Transportasi → Bensin');
    await tester.tap(find.text('Makan & Minum'));
    await tester.pump();
    expect(e.pocket.value, 'allowance',
        reason: 'tanpa pengaturan → jatah pertama');
    await tester.ensureVisible(find.text('Kos').first); // kartu ke-3, geser dulu
    await tester.pump();
    await tester.tap(find.text('Kos').first);
    await tester.pump();
    await tester.tap(find.text('Transportasi'));
    await tester.pump();
    expect(e.pocket.value, kos, reason: 'pilihan manual dipertahankan');
    expect(tester.takeException(), isNull, reason: 'form');

    // Simpan: hanya Kos yang berkurang.
    // (Kolom nominal sudah tergulir keluar layar oleh ensureVisible.)
    e.setAmount(50000);
    await tester.pump();
    await tester.tap(find.text('Simpan'));
    await frames(10);
    expect(core.pocketOf(kos)!.balance, 1000000 - 50000);
    expect(core.pocketOf(bensin)!.balance, 200000);
    expect(core.pocketOf('allowance')!.balance, 30000);
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 100)); // toast selesai
    }

    // ── Sheet Tambah/Kurang: 5 dompet → baris geser, tanpa overflow ──
    await show(const Scaffold(body: SizedBox()));
    showAdjustSheet(wallet: bensin, direction: 'in');
    await frames(8);
    expect(find.text('Bensin'), findsWidgets);
    expect(tester.takeException(), isNull, reason: 'sheet');
    Get.back();
    await frames();

    // ── Riwayat: segmen Jatah → pilih jatah ──
    final h = Get.put(HistoryController());
    await show(const Scaffold(body: HistoryPage()));
    await tester.tap(find.text('Jatah'));
    await frames(8);
    await tester.tap(find.text('Kos').last);
    await frames();
    expect(h.tab.value, kos);
    expect(find.text('Kos'), findsWidgets, reason: 'segmen memakai nama jatah');
    expect(tester.takeException(), isNull, reason: 'riwayat');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });
}
