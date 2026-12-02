import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/modules/home/home_page.dart';
import '../engine/test_helpers.dart';

void main() {
  testWidgets(
      'Beranda: fokus input membuka mode chat, strip saldo tampil, teks tetap',
      (tester) async {
    late CoreController core;
    await tester.runAsync(() async {
      final (engine, _) = await makeEngine(DateTime(2026, 12, 2, 9));
      core = Get.put(CoreController(engine), permanent: true);
      await core.refresh(roll: false);
    });
    Get.put(HomeController());
    tester.view.physicalSize = const Size(390 * 3, 700 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester
        .pumpWidget(const GetMaterialApp(home: Scaffold(body: HomePage())));
    await tester.pump();
    final h = Get.find<HomeController>();
    expect(h.chatOpen.value, isFalse);
    expect(find.text('Pengeluaran'), findsOneWidget); // dashboard tampil
    expect(find.byType(ActionChip), findsNothing); // shortcut dihapus

    await tester.enterText(find.byType(TextField), 'halo');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400)); // transisi selesai
    expect(h.chatOpen.value, isTrue);
    expect(find.text('Pengeluaran'), findsNothing); // dashboard diringkas
    expect(find.text('Utama'), findsOneWidget); // strip saldo
    expect(find.text('halo'), findsOneWidget); // teks tidak hilang
    final tf = tester.widget<TextField>(find.byType(TextField));
    expect(tf.focusNode!.hasFocus, isTrue);

    await tester.tap(find.text('Utama'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(h.chatOpen.value, isFalse);
    expect(find.text('Pengeluaran'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });
}
