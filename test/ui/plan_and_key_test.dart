import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/domain/models.dart';
import 'package:jatah/modules/plan/plan_page.dart';
import 'package:jatah/modules/settings/widget/api_key_dialog.dart';
import '../engine/test_helpers.dart';

void main() {
  testWidgets(
      'Pengaturan Jatah (daftar + editor semua tipe) & modal API key tanpa overflow',
      (tester) async {
    late CoreController core;
    await tester.runAsync(() async {
      final (engine, _) = await makeEngine(DateTime(2026, 12, 2, 9));
      await engine.completeOnboarding(
          capital: 3000000,
          plan: PlanInput(type: 'daily', amount: 30000, name: 'Makan'));
      await engine
          .addPocket(PlanInput(type: 'weekly', amount: 200000, name: 'Bensin'));
      core = Get.put(CoreController(engine), permanent: true);
      await core.refresh(roll: false);
    });
    tester.view.physicalSize = const Size(360 * 3, 1800 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    // GetX memakai satu navigator key global: lepas aplikasi lama sepenuhnya
    // dulu agar rute layar sebelumnya tidak terbawa.
    Future<void> show(ThemeMode mode, Widget home) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(GetMaterialApp(
          key: UniqueKey(),
          themeMode: mode,
          theme: ThemeData.light(),
          darkTheme: ThemeData.dark(),
          home: home));
    }

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      // ── Daftar jatah ──
      Get.put(PlanController());
      await show(mode, const PlanPage());
      await tester.pump();
      expect(find.text('Makan'), findsOneWidget, reason: '$mode');
      expect(find.text('Bensin'), findsOneWidget, reason: '$mode');
      expect(find.text('Tambah jatah'), findsOneWidget);
      expect(find.text('Kategori → jatah'), findsOneWidget,
          reason: 'muncul karena ada 2 jatah');
      expect(find.text('Pergantian hari'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '$mode daftar');
      await tester.pumpWidget(const SizedBox()); // lepas layar dulu
      Get.delete<PlanController>(force: true);

      // ── Editor jatah yang ada & jatah baru ──
      for (final code in ['allowance_2', null]) {
        Get.put(PocketEditController(code));
        await show(mode, const PocketEditPage());
        await tester.pump();
        expect(find.text(code == null ? 'Tambah jatah' : 'Simpan'),
            findsOneWidget);
        for (final t in ['Mingguan', 'Bulanan', 'Custom', 'Harian']) {
          await tester.tap(find.text(t));
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull, reason: '$mode $code $t');
        }
        // Hapus hanya untuk jatah yang ada (dan bukan satu-satunya).
        expect(find.text('Hapus jatah ini'),
            code == null ? findsNothing : findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        Get.delete<PocketEditController>(force: true);
      }

      // ── Modal API key ──
      await show(mode, const Scaffold(body: ApiKeyDialog()));
      await tester.pump();
      expect(find.text('API key Gemini'), findsOneWidget);
      expect(find.text('Tempel'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'AIzaTEST');
      await tester.pump();
      expect(find.text('Tempel'), findsNothing);
      expect(tester.takeException(), isNull, reason: '$mode key');
    }
    expect(core.pockets.length, 2);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });
}
