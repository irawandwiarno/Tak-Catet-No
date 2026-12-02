import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/modules/plan/plan_page.dart';
import 'package:jatah/modules/settings/widget/api_key_dialog.dart';
import '../engine/test_helpers.dart';

void main() {
  // Satu test: makeEngine berbagi satu DB in-memory antar test.
  testWidgets('Pengaturan Jatah (semua tipe) & modal API key tanpa overflow',
      (tester) async {
    await tester.runAsync(() async {
      final (engine, _) = await makeEngine(DateTime(2026, 12, 2, 9));
      await engine.completeOnboarding(capital: 1000000, plan: dailyPlan());
      final core = Get.put(CoreController(engine), permanent: true);
      await core.refresh(roll: false);
    });
    tester.view.physicalSize = const Size(360 * 3, 1800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      Get.put(PlanController());
      await tester.pumpWidget(GetMaterialApp(
          themeMode: mode,
          theme: ThemeData.light(),
          darkTheme: ThemeData.dark(),
          home: const PlanPage()));
      await tester.pump();
      expect(find.text('Pergantian hari'), findsOneWidget);
      expect(find.text('Terapkan'), findsOneWidget);

      for (final t in ['Mingguan', 'Bulanan', 'Custom', 'Harian']) {
        await tester.tap(find.text(t));
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull, reason: '$mode $t');
      }
      expect(find.text('Minggu dimulai'), findsNothing);
      await tester.tap(find.text('Mingguan'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Minggu dimulai'), findsOneWidget);

      // Modal API key
      await tester.pumpWidget(GetMaterialApp(
          themeMode: mode,
          theme: ThemeData.light(),
          darkTheme: ThemeData.dark(),
          home: const Scaffold(body: ApiKeyDialog())));
      await tester.pump();
      expect(find.text('API key Gemini'), findsOneWidget);
      expect(find.text('Tempel'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'AIzaTEST');
      await tester.pump();
      expect(find.text('Tempel'), findsNothing); // berganti ikon tampil/sembunyi
      expect(tester.takeException(), isNull, reason: '$mode key');
      Get.delete<PlanController>(force: true);
    }

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });
}
