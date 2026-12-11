import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/modules/ai_chat/ai_chat_page.dart';
import '../engine/test_helpers.dart';

void main() {
  testWidgets('Pengaturan chat: parser lokal & tombol API key', (tester) async {
    late CoreController core;
    await tester.runAsync(() async {
      final (e, _) = await makeEngine(DateTime.now());
      await e.completeOnboarding(
          capital: 1000000, plan: dailyPlan(amount: 100000));
      core = Get.put(CoreController(e), permanent: true);
      await core.refresh(roll: false);
    });
    tester.view.physicalSize = const Size(390 * 3, 900 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    Future<void> frames([int n = 6]) async {
      for (var i = 0; i < n; i++) {
        await tester
            .runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    final chat = ensureChat();
    await tester
        .pumpWidget(const GetMaterialApp(home: Scaffold(body: ChatPanel())));
    await frames();
    expect(chat.localFirst.value, isFalse);

    await tester.tap(find.byTooltip('Pengaturan chat'));
    await frames();
    expect(find.text('Pengaturan chat'), findsWidgets);
    expect(find.text('Parser lokal dulu'), findsOneWidget);
    expect(find.text('API key & tes koneksi'), findsOneWidget);

    await tester.tap(find.text('Parser lokal dulu'));
    await frames();
    expect(chat.localFirst.value, isTrue);
    expect(
        await tester.runAsync(
            () => core.engine.getSetting(ChatController.localFirstKey)),
        'true');

    // Buka dialog API key (berisi input key + Tes koneksi).
    await tester.tap(find.text('API key & tes koneksi'));
    await frames();
    expect(find.text('Tes koneksi'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });
}
