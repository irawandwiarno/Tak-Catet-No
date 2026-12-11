import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/modules/settings/settings_page.dart';
import '../engine/test_helpers.dart';

void main() {
  testWidgets('Sheet export: saklar riwayat chat tanpa galat ListTile',
      (tester) async {
    await tester.runAsync(() async {
      final (e, _) = await makeEngine(DateTime.now());
      await e.completeOnboarding(
          capital: 1000000, plan: dailyPlan(amount: 100000));
      Get.put(CoreController(e), permanent: true);
    });
    await tester.pumpWidget(GetMaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (ctx) => TextButton(
                    onPressed: () => SettingsController().exportBackup(),
                    child: const Text('buka'))))));
    await tester.tap(find.text('buka'));
    await tester.pumpAndSettle();
    expect(find.text('Sertakan riwayat chat'), findsOneWidget);
    await tester.tap(find.text('Sertakan riwayat chat'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    Get.reset();
  });
}
