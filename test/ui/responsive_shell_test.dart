import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/app.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/core/widgets/responsive.dart';
import '../engine/test_helpers.dart';

void main() {
  Future<void> pumpShell(WidgetTester tester, Size logical) async {
    await tester.runAsync(() async {
      final (engine, _) = await makeEngine(uiNow());
      final core = Get.put(CoreController(engine), permanent: true);
      await core.refresh(roll: false);
    });
    tester.view.physicalSize = logical;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const JatahApp(initialRoute: AppRoutes.home));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> cleanup(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  }

  testWidgets('Desktop lebar: navigasi samping, konten dipusatkan',
      (tester) async {
    await pumpShell(tester, const Size(1280, 800));
    expect(find.byType(BottomAppBar), findsNothing);
    expect(find.text('Catat pengeluaran'), findsOneWidget);
    // Kolom konten tidak melebihi lebar maksimum.
    final stack = tester.getSize(find.byType(IndexedStack));
    expect(stack.width, lessThanOrEqualTo(Breakpoints.content));

    // Pindah tab lewat rail; tiap tab tampil tanpa overflow.
    for (final label in ['Riwayat', 'Dompet', 'Pengaturan', 'Beranda']) {
      await tester.tap(find.text(label).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull, reason: label);
    }
    await cleanup(tester);
  });

  testWidgets('Jendela sempit: tetap bottom bar', (tester) async {
    await pumpShell(tester, const Size(390, 760));
    expect(find.byType(BottomAppBar), findsOneWidget);
    expect(tester.takeException(), isNull);
    await cleanup(tester);
  });
}
