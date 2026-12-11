import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/modules/ai_chat/ai_chat_page.dart';
import '../engine/test_helpers.dart';

void main() {
  testWidgets('Chat dimuat per halaman; pesan lama dimuat saat diminta',
      (tester) async {
    late CoreController core;
    await tester.runAsync(() async {
      final (e, _) = await makeEngine(DateTime.now());
      await e.completeOnboarding(
          capital: 1000000, plan: dailyPlan(amount: 100000));
      core = Get.put(CoreController(e), permanent: true);
      await core.refresh(roll: false);
      await core.repo.ensureSession();
      for (var i = 0; i < 70; i++) {
        await core.repo.db.insert('ai_messages', {
          'id': 'm$i',
          'session_id': 'default',
          'role': i.isEven ? 'user' : 'assistant',
          'content': 'pesan $i',
          'status': 'ok',
          'created_at': 1000 + i,
        });
      }
    });
    final chat = ensureChat();
    await tester
        .pumpWidget(const GetMaterialApp(home: Scaffold(body: ChatPanel())));
    await tester
        .runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
    await tester.pump();

    expect(chat.messages.length, ChatController.pageSize);
    expect(chat.messages.first.text, 'pesan 40');
    expect(chat.messages.last.text, 'pesan 69');
    expect(chat.hasOlder.value, isTrue);

    await tester.runAsync(chat.loadOlder);
    expect(chat.messages.length, 60);
    expect(chat.messages.first.text, 'pesan 10');
    expect(chat.hasOlder.value, isTrue);

    await tester.runAsync(chat.loadOlder);
    expect(chat.messages.length, 70);
    expect(chat.messages.first.text, 'pesan 0');
    expect(chat.hasOlder.value, isFalse);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });
}
