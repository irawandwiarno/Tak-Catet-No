import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/modules/settings/settings_page.dart';
import '../engine/test_helpers.dart';

void main() {
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('Pengaturan tampil tanpa overflow & tanpa pilih model ($mode)',
        (tester) async {
      await tester.runAsync(() async {
        final (engine, _) = await makeEngine(DateTime(2026, 12, 2, 9));
        final core = Get.put(CoreController(engine), permanent: true);
        await core.refresh(roll: false);
      });
      Get.put(SettingsController());
      tester.view.physicalSize = const Size(360 * 3, 1400 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(GetMaterialApp(
          themeMode: mode,
          theme: ThemeData.light(),
          darkTheme: ThemeData.dark(),
          home: const Scaffold(body: SettingsPage())));
      await tester.pump();
      expect(find.text('Pengaturan'), findsOneWidget);
      expect(find.textContaining('Model'), findsNothing);
      expect(find.textContaining('skema DB'), findsNothing);
      expect(find.text('Reset aplikasi'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
      Get.reset();
    });
  }
}
