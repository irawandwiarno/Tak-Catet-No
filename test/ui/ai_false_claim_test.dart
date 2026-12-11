import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/data/remote/ai_client.dart';
import 'package:jatah/data/remote/ai_provider.dart';
import 'package:jatah/modules/ai_chat/ai_chat_page.dart';
import '../engine/test_helpers.dart';

/// Klien palsu: balasan teks pertama mengaku "berhasil dicatat" tanpa tool;
/// bila [obeyForced], panggilan dengan tool wajib membuat draft pemasukan.
class _FakeClient implements AiClient {
  _FakeClient({required this.obeyForced});
  final bool obeyForced;
  final calls = <bool>[]; // requireTool per panggilan

  @override
  Future<AiReply> ask({
    required String apiKey,
    required String model,
    required String systemPrompt,
    required List<Map<String, String>> history,
    required String userText,
    required CancelToken cancelToken,
    required Set<String> enabledTools,
    required ToolHandler onToolCall,
    bool continueAfterAction = false,
    bool requireTool = false,
  }) async {
    calls.add(requireTool);
    if (requireTool && obeyForced) {
      await onToolCall('propose_actions', {
        'actions': [
          {
            'op': 'income',
            'amount': 50000,
            'wallet_code': 'main',
            'note': 'nemu di saku'
          }
        ]
      });
      return AiReply(reply: '');
    }
    return AiReply(
        reply: 'Pemasukan Rp50.000 ke Utama berhasil dicatat. Saldo Utama '
            'kamu sekarang menjadi Rp2.020.000.');
  }

  @override
  Future<List<String>> listModels(String apiKey) async => const [];
}

void main() {
  _screenshotScenario();
  test('Deteksi klaim palsu', () {
    expect(
        ChatController.claimsRecorded(
            'Pemasukan Rp50.000 ke Utama berhasil dicatat.'),
        isTrue);
    expect(ChatController.claimsRecorded('Saldo Utama kamu sekarang Rp2jt'),
        isTrue);
    expect(
        ChatController.claimsRecorded('Mau dipindah ke dompet mana?'), isFalse);
    // Kasus nyata: mengaku draft sudah ada tanpa memanggil tool.
    for (final r in [
      'Siap, ini draf transfer Rp20.000 dari Tabungan ke Jatah Harian. '
          'Silakan tekan Simpan pada kartu transaksi di bawah.',
      'Mohon maaf atas kendalanya, ini draf transfer Rp20.000 dari Tabungan.',
      'Siap, saya buatkan draf simpanan Rp40.000 dari saldo Utama ke '
          'Tabungan. Saldo Utama Anda akan menjadi Rp1.960.000. Silakan '
          'tekan Simpan pada kartu transaksi yang muncul untuk memprosesnya.',
    ]) {
      expect(ChatController.claimsDraft(r), isTrue, reason: r);
    }
    // Tawaran (belum klaim) tidak boleh terdeteksi.
    expect(
        ChatController.claimsDraft('Anda ingin memindahkan saldo Rp20.000 ke '
            'Jatah Harian? Beritahu saya jika setuju agar bisa saya buatkan '
            'drafnya.'),
        isFalse);
  });

  for (final obey in [true, false]) {
    testWidgets('AI mengaku mencatat tanpa tool (patuh paksa=$obey)',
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
      // AI siap tanpa secure storage: penyedia 'Lainnya' + URL.
      await tester.runAsync(() =>
          chat.setProvider(AiProvider.custom, baseUrl: 'http://x.invalid'));
      final fake = _FakeClient(obeyForced: obey);
      chat.clientOverride = fake;
      final mainBefore = core.main.value;

      await tester.runAsync(() => chat.send(
          'aku menemukan uang di saku celana 50k tambahkan ke wallet utama'));
      await frames();

      expect(fake.calls, [false, true],
          reason: 'minta ulang dengan tool wajib');
      final last = chat.messages.last;
      expect(last.text, isNot(contains('berhasil dicatat')));
      final d = last.drafts.single;
      expect((d.kind, d.amount, d.source),
          ('income', 50000, obey ? 'ai' : 'local'));
      // Belum tersimpan sampai pengguna menekan Simpan.
      expect(core.main.value, mainBefore);
      await tester.runAsync(() => chat.confirm(d));
      await frames(3);
      expect(core.main.value, mainBefore + 50000);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
      Get.reset();
    });
  }
}

void _screenshotScenario() {
  for (final first in ['Ya', 'Aku mau kamu kasih tabungan uang 40rbu']) {
    _claimScenario(first, withOffer: first == 'Ya');
  }
}

void _claimScenario(String userText, {required bool withOffer}) {
  testWidgets('"$userText" → AI mengaku ada draft → kartu tetap muncul',
      (tester) async {
    await tester.runAsync(() async {
      final (e, _) = await makeEngine(DateTime.now());
      await e.completeOnboarding(
          capital: 1000000, plan: dailyPlan(amount: 100000));
      final core = Get.put(CoreController(e), permanent: true);
      await core.refresh(roll: false);
    });
    tester.view.physicalSize = const Size(390 * 3, 900 * 3);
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
    await tester.runAsync(
        () => chat.setProvider(AiProvider.custom, baseUrl: 'http://x.invalid'));
    if (withOffer) {
      chat.messages.add(ChatMessage(
          'assistant',
          'Anda ingin memindahkan saldo Rp20.000 ke Jatah Harian? Beritahu '
              'saya jika setuju agar bisa saya buatkan drafnya.'));
    }
    final fake = _TransferClaimClient();
    chat.clientOverride = fake;

    await tester.runAsync(() => chat.send(userText));
    await frames();

    expect(fake.calls, [false, true]);
    final d = chat.messages.last.drafts.single;
    expect((d.kind, d.amount, d.from, d.to, d.source),
        ('transfer', 20000, 'savings', 'allowance', 'ai'));
    expect(chat.messages.last.text, isNot(contains('tekan Simpan')));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });
}

/// Mengaku "ini draf transfer…" tanpa tool; patuh saat tool diwajibkan.
class _TransferClaimClient implements AiClient {
  final calls = <bool>[];

  @override
  Future<AiReply> ask({
    required String apiKey,
    required String model,
    required String systemPrompt,
    required List<Map<String, String>> history,
    required String userText,
    required CancelToken cancelToken,
    required Set<String> enabledTools,
    required ToolHandler onToolCall,
    bool continueAfterAction = false,
    bool requireTool = false,
  }) async {
    calls.add(requireTool);
    if (requireTool) {
      await onToolCall('propose_actions', {
        'actions': [
          {
            'op': 'transfer',
            'amount': 20000,
            'from': 'savings',
            'to': 'allowance'
          }
        ]
      });
      return AiReply(reply: '');
    }
    return AiReply(
        reply: 'Siap, ini draf transfer Rp20.000 dari Tabungan ke Jatah '
            'Harian. Silakan tekan Simpan pada kartu transaksi di bawah.');
  }

  @override
  Future<List<String>> listModels(String apiKey) async => const [];
}
