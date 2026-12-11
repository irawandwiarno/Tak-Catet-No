import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/modules/ai_chat/ai_chat_page.dart';
import '../engine/test_helpers.dart';

void main() {
  testWidgets(
      'Kirim chat setelah sesi dihapus (pulihkan backup) tidak gagal FK',
      (tester) async {
    late CoreController core;
    await tester.runAsync(() async {
      final (e, _) = await makeEngine(DateTime.now());
      await e.completeOnboarding(
          capital: 1000000, plan: dailyPlan(amount: 100000));
      core = Get.put(CoreController(e), permanent: true);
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
    await tester.runAsync(() async {
      // Seperti restoreData/resetAll: sesi & pesan dihapus.
      await core.repo.db.delete('ai_messages');
      await core.repo.db.delete('ai_sessions');
      await chat.send('makan 15k');
    });
    await frames();
    expect(chat.messages.where((m) => m.role == 'user').length, 1);
    expect(chat.messages.last.error, isFalse);

    // reload() memuat ulang sesi & riwayat dari DB.
    await tester.runAsync(chat.reload);
    expect(chat.messages.length, greaterThan(0));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });
}
