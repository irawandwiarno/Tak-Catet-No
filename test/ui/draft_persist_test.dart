import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/modules/ai_chat/ai_chat_page.dart';
import '../engine/test_helpers.dart';

void main() {
  testWidgets('Rincian dana kartu tetap & draft + chat tersimpan permanen',
      (tester) async {
    late CoreController core;
    await tester.runAsync(() async {
      final (e, _) = await makeEngine(DateTime.now());
      await e.completeOnboarding(
          capital: 1000000, plan: dailyPlan(amount: 100000));
      core = Get.put(CoreController(e), permanent: true);
      await e.addIncome(wallet: 'savings', amount: 50000);
      await core.refresh(roll: false);
    });
    final chat = ensureChat();
    Future<void> frames([int n = 6]) async {
      for (var i = 0; i < n; i++) {
        await tester
            .runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester
        .pumpWidget(const GetMaterialApp(home: Scaffold(body: ChatPanel())));
    await frames();

    final jatah = core.pockets.first.balance;
    final over = (jatah ~/ 1000) + 3; // jatah habis + 3k dari Tabungan
    await tester.runAsync(() => chat.send('makan ${over}k'));
    await frames();
    final d = chat.messages.last.drafts.single;
    await tester.runAsync(() => chat.confirm(d));
    await frames();
    expect(d.state.value, 'saved');
    expect(d.legs, {core.pockets.first.code: jatah, 'savings': 3000});

    // Muat ulang dari DB: draft, status, dan rincian tetap sama.
    await tester.runAsync(chat.reload);
    final r = chat.messages.lastWhere((m) => m.drafts.isNotEmpty).drafts.single;
    expect(r.state.value, 'saved');
    expect(r.legs, d.legs);
    expect(r.amount, d.amount);

    // Backup dengan chat → pulihkan → chat kembali; tanpa chat → kosong.
    await tester.runAsync(() async {
      final withChat = await core.engine.exportData(includeChat: true);
      expect((withChat['ai_messages'] as List).isNotEmpty, isTrue);
      expect(
          (await core.engine.exportData()).containsKey('ai_messages'), isFalse);
      await core.engine.restoreData(Map<String, dynamic>.from(withChat));
      await chat.reload();
    });
    final again =
        chat.messages.lastWhere((m) => m.drafts.isNotEmpty).drafts.single;
    expect(again.state.value, 'saved');
    expect(again.legs, d.legs);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });
}
