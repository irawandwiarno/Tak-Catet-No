import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/modules/ai_chat/ai_chat_page.dart';
import '../engine/test_helpers.dart';

void main() {
  const creates = {'create_expense', 'create_income', 'transfer_money'};

  testWidgets('Tool AI: angka tidak otomatis pengeluaran; draft lokal berlabel',
      (tester) async {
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
    final chat = ensureChat();

    // Kalimat bernominal → model dapat ketiga tool catat & memilih sendiri.
    for (final s in [
      'aku menemukan uang di saku celana 50k tambahkan ke wallet utama',
      'trasfer wallet utama 50k',
      'makan 15k',
      'Aku mau kamu kasih tabungan uang 40rbu', // "mau" = perintah, typo rbu
    ]) {
      expect(chat.transactionToolsFor(s).containsAll(creates), isTrue,
          reason: s);
    }
    // Pengandaian & hapus → tanpa tool catat.
    for (final s in [
      'jika beli aquarium 600k cukup sampai kapan',
      'hapus transaksi kopi 18k',
    ]) {
      expect(chat.transactionToolsFor(s).intersection(creates), isEmpty,
          reason: s);
    }

    Future<void> frames([int n = 8]) async {
      for (var i = 0; i < n; i++) {
        await tester
            .runAsync(() => Future.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester
        .pumpWidget(const GetMaterialApp(home: Scaffold(body: ChatPanel())));
    await frames();

    // Tanpa API key → parser lokal; draft diberi label "Lokal".
    await tester.runAsync(() => chat.send('makan 15k'));
    await frames();
    expect(chat.messages.last.drafts.single.source, 'local');
    expect(find.text('Lokal'), findsOneWidget);

    // Pesan galat AI → Coba lagi, Ganti model, Catat lokal.
    chat.messages.add(ChatMessage('assistant', 'Server error (500).',
        error: true, retryText: 'kopi 18k', suggestModel: true));
    await frames(3);
    expect(find.text('Coba lagi'), findsOneWidget);
    expect(find.text('Ganti model'), findsOneWidget);
    expect(find.text('Catat lokal'), findsOneWidget);
    await tester.ensureVisible(find.text('Catat lokal'));
    await tester.pump();
    await tester.tap(find.text('Catat lokal'));
    await frames();
    expect(chat.messages.last.drafts.single.amount, 18000);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });
}
