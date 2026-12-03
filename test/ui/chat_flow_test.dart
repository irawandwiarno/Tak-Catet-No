import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/modules/ai_chat/ai_chat_page.dart';
import '../engine/test_helpers.dart';

void main() {
  testWidgets('Chat: multi pengeluaran, pengandaian, tekan lama & balas',
      (tester) async {
    late CoreController core;
    await tester.runAsync(() async {
      final (e, _) = await makeEngine(DateTime.now());
      await e.completeOnboarding(
          capital: 1000000, plan: dailyPlan(amount: 100000));
      core = Get.put(CoreController(e), permanent: true);
      await core.refresh(roll: false);
    });
    tester.view.physicalSize = const Size(360 * 3, 900 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    Future<void> frames([int n = 8]) async {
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

    // 1) Tiga pengeluaran dalam satu kalimat → 3 draft + Konfirmasi semua.
    await tester.runAsync(() => chat
        .send('saya beli makan 15k dan beli galon 22k sama beli batagor 10k'));
    await frames();
    final drafts = chat.messages.last.drafts;
    expect(drafts.map((d) => d.amount), [15000, 22000, 10000]);
    expect(find.text('Konfirmasi semua (3)'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Konfirmasi semua (3)'));
    await frames(12);
    expect(drafts.every((d) => d.state.value == 'saved'), isTrue);
    expect(core.allowance.value, 100000 - 47000);
    expect(chat.messages.last.text, startsWith('✅ 3 transaksi tercatat'));

    // 2) Pengandaian → bukan draft.
    final before = chat.messages.length;
    await tester.runAsync(() => chat
        .send('jika saya beli aquarium 600k uangku masih cukup sampe kapan'));
    await frames();
    expect(chat.messages.length, before + 2);
    expect(chat.messages.last.drafts, isEmpty,
        reason: 'pertanyaan tidak boleh jadi draft');

    // 3) Tekan lama → menu → Balas → kutipan tampil di atas input.
    await tester.longPress(find.text(chat.messages.last.text));
    await frames(5);
    expect(find.text('Salin'), findsOneWidget);
    expect(find.text('Hapus'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsOneWidget, reason: 'latar blur');
    // Gelembung tampil dua kali: asli (di bawah blur) + salinan terangkat.
    expect(find.text(chat.messages.last.text), findsNWidgets(2));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Balas'));
    await frames(5);
    expect(chat.replyTo.value, isNotNull);
    expect(tester.takeException(), isNull);

    // Kirim balasan: pesan user membawa kutipan.
    await tester.runAsync(() => chat.send('kalau 300k?'));
    await frames();
    final reply = chat.messages[chat.messages.length - 2];
    expect(reply.role, 'user');
    expect(reply.replyTo, isNotNull);
    expect(chat.replyTo.value, isNull);
    expect(chat.messages.last.drafts, isEmpty);

    // 4) Hapus pesan lewat menu.
    final n = chat.messages.length;
    await tester.longPress(find.text('kalau 300k?'));
    await frames(5);
    await tester.tap(find.text('Hapus'));
    await frames(5);
    expect(chat.messages.length, n - 1);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });
}
