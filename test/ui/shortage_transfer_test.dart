import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/modules/ai_chat/ai_chat_page.dart';
import '../engine/test_helpers.dart';

void main() {
  testWidgets('Dana jatah kurang → modal transfer penutup → draft tersimpan',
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

    final code = core.pockets.first.code;
    final bal = core.pockets.first.balance;
    // Dua draft dompet jatah (single): yang kedua melebihi sisa.
    final a = DraftTx(
        kind: 'expense',
        amount: bal - 9000,
        date: DateTime.now(),
        note: 'a',
        wallet: code);
    final b = DraftTx(
        kind: 'expense',
        amount: 10000,
        date: DateTime.now(),
        note: 'makan siang',
        wallet: code);
    final mainBefore = core.main.value;

    late Future<bool> second;
    await tester.runAsync(() async {
      expect(await chat.confirm(a, announce: false), isTrue);
      await core.refresh(roll: false);
    });
    second = chat.confirm(b, announce: false);
    await frames();
    expect(find.text('Transfer & lanjut'), findsOneWidget);
    await tester.tap(find.text('Transfer & lanjut'));
    await frames(10);
    expect(await tester.runAsync(() => second), isTrue);
    expect(b.state.value, 'saved');
    expect(core.main.value, mainBefore - 1000);
    expect(chat.messages.any((m) => m.text.contains('kurang')), isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });
}
