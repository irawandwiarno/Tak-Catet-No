import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/domain/models.dart';
import 'package:jatah/modules/ai_chat/ai_chat_page.dart';
import '../engine/test_helpers.dart';

void main() {
  testWidgets('Kartu draft AI: tombol satu baris di layar sempit',
      (tester) async {
    await tester.runAsync(() async {
      final (e, _) = await makeEngine(DateTime(2026, 12, 2, 9));
      await e.completeOnboarding(
          capital: 1000000,
          plan: PlanInput(type: 'daily', amount: 30000, name: 'Makan'));
      await e
          .addPocket(PlanInput(type: 'weekly', amount: 200000, name: 'Bensin'));
      final core = Get.put(CoreController(e), permanent: true);
      await core.refresh(roll: false);
    });
    tester.view.physicalSize = const Size(320 * 3, 900 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final chat = ensureChat();
    await tester
        .runAsync(() => Future.delayed(const Duration(milliseconds: 50)));

    final d = DateTime(2026, 12, 2);
    final drafts = [
      DraftTx(
          kind: 'expense',
          amount: 25000,
          categoryId: 'c_food',
          date: d,
          note: 'Nasi padang rendang + es teh manis'),
      DraftTx(
          kind: 'transfer',
          amount: 50000,
          date: d,
          from: 'main',
          to: 'savings'),
      DraftTx(kind: 'expense', amount: 15000, date: d, action: 'delete'),
      DraftTx(kind: 'expense', amount: 9000, date: d)..state.value = 'saved',
    ];
    await tester.pumpWidget(GetMaterialApp(
        home: Scaffold(
            body: ListView(padding: const EdgeInsets.all(16), children: [
      for (final x in drafts) DraftCard(x, chat),
    ]))));
    await tester.pump();
    expect(tester.takeException(), isNull);

    // Label tombol harus setinggi satu baris (tidak terlipat).
    for (final label in ['Batal', 'Ubah', 'Konfirmasi', 'Hapus & kembalikan']) {
      for (final el in find.text(label).evaluate()) {
        final h = tester.getSize(find.byWidget(el.widget)).height;
        expect(h, lessThan(24), reason: '"$label" terlipat (tinggi $h)');
      }
    }
    expect(find.text('Ubah'), findsOneWidget,
        reason: 'hanya draft pengeluaran');
    expect(find.text('Tersimpan'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });
}
