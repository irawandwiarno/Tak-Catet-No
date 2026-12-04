import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/core/utils/money.dart';
import 'package:jatah/modules/ai_chat/ai_chat_page.dart';
import 'package:jatah/modules/home/home_page.dart';
import '../engine/test_helpers.dart';

void main() {
  testWidgets(
      'Mode chat: strip saldo ikut berubah saat pengeluaran melebihi jatah',
      (tester) async {
    late CoreController core;
    await tester.runAsync(() async {
      final (e, _) = await makeEngine(DateTime.now());
      await e.completeOnboarding(
          capital: 5000000, plan: dailyPlan(amount: 100000));
      core = Get.put(CoreController(e), permanent: true);
      await core.refresh(roll: false);
    });
    Get.put(HomeController());
    tester.view.physicalSize = const Size(390 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    Future<void> frames([int n = 8]) async {
      for (var i = 0; i < n; i++) {
        await tester
            .runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester
        .pumpWidget(const GetMaterialApp(home: Scaffold(body: HomePage())));
    await frames(2);
    Get.find<HomeController>().openChat();
    await frames(4);

    final mainBefore = core.main.value;
    final allowance = core.allowance.value;
    expect(find.text(Money.fmt(mainBefore)), findsOneWidget);

    // Pengeluaran > jatah: sisanya diambil dari Utama.
    final chat = ensureChat();
    await tester.runAsync(() => chat.send('makan ${allowance + 20000}'));
    await frames();
    await tester.runAsync(() => chat.confirm(chat.messages.last.drafts.single));
    await frames();

    expect(core.allowance.value, 0);
    expect(core.main.value, mainBefore - 20000);
    expect(find.text(Money.fmt(core.main.value)), findsOneWidget,
        reason: 'strip Utama harus menampilkan saldo terbaru');
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });
}
