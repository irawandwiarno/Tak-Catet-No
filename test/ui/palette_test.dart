import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/core/theme/app_theme.dart';
import 'package:jatah/modules/settings/settings_page.dart';
import '../engine/test_helpers.dart';

void main() {
  test('Setiap palet punya versi terang & gelap yang berbeda', () {
    for (final p in AppPalette.values) {
      final l = AppColors.resolve(p, Brightness.light);
      final d = AppColors.resolve(p, Brightness.dark);
      expect(l.bg, isNot(d.bg), reason: p.name);
      expect(buildTheme(Brightness.light, p).extension<AppColors>(), l);
    }
    expect(AppPalette.parse('sakura'), AppPalette.sakura);
    expect(AppPalette.parse('???'), AppPalette.classic);
    expect(AppPalette.parse(null), AppPalette.classic);
  });

  test('Pink lembut: warna kategori/dompet dipetakan ke keluarga girly', () {
    const green = Color(0xFF10B981), amber = Color(0xFFF59E0B);
    const blue = Color(0xFF3B82F6), red = Color(0xFFEF4444);
    for (final c in [AppColors.sakuraLight, AppColors.sakuraDark]) {
      final out = [green, amber, blue, red].map(c.tint).toList();
      for (final o in out) {
        final hue = HSLColor.fromColor(o).hue;
        // Tidak ada lagi hijau/teal (rona 70–200).
        expect(hue < 70 || hue > 200, isTrue, reason: '$o hue $hue');
        expect(c.tint(o), o, reason: 'idempoten');
      }
      expect(out.toSet().length, 4, reason: 'tetap bisa dibedakan');
      expect(c.tint(c.success), c.success);
    }
    // Klasik & Alam tidak diubah.
    expect(AppColors.light.tint(green), green);
    expect(AppColors.alamLight.tint(green), green);
  });

  testWidgets('Pilih warna di Pengaturan → tema berganti & tersimpan',
      (tester) async {
    late CoreController core;
    await tester.runAsync(() async {
      final (engine, _) = await makeEngine(uiNow());
      core = Get.put(CoreController(engine), permanent: true);
      await core.refresh(roll: false);
      await core.loadSettings();
    });
    Get.put(SettingsController());
    tester.view.physicalSize = const Size(360 * 3, 1400 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    late BuildContext ctx;
    await tester.pumpWidget(Obx(() => GetMaterialApp(
        theme: buildTheme(Brightness.light, core.palette.value),
        home: Scaffold(body: Builder(builder: (c) {
          ctx = c;
          return const SettingsPage();
        })))));
    await tester.pump();
    expect(core.palette.value, AppPalette.classic);
    expect(AppColors.of(ctx).accent, AppColors.light.accent);

    await tester.ensureVisible(find.bySemanticsLabel('Warna Pink lembut'));
    await tester.tap(find.bySemanticsLabel('Warna Pink lembut'));
    await tester.pumpAndSettle();
    expect(core.palette.value, AppPalette.sakura);
    expect(AppColors.of(ctx).accent, AppColors.sakuraLight.accent);
    expect(find.text('Pink lembut'), findsOneWidget);

    final saved = await tester
        .runAsync(() => core.engine.getSetting(AppPalette.settingKey));
    expect(saved, 'sakura');
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });
}
