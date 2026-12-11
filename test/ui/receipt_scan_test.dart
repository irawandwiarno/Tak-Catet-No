import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/data/receipt_scanner.dart';
import 'package:jatah/data/remote/ai_client.dart';
import 'package:jatah/data/remote/ai_provider.dart';
import 'package:jatah/modules/ai_chat/ai_chat_page.dart';
import 'package:jatah/core/utils/date_util.dart';
import '../engine/test_helpers.dart';

class _FakeScanner extends ReceiptScanner {
  _FakeScanner(this.ocr);
  final String ocr;
  @override
  bool get available => true;
  @override
  Future<String?> pick(ReceiptSource source) async => '/tmp/struk.jpg';
  @override
  Future<String> recognize(String path) async => ocr;
}

/// AI palsu: memeriksa prompt struk lalu mengajukan satu draft pengeluaran.
class _ReceiptAi implements AiClient {
  String? userText;
  String? system;
  Set<String>? tools;
  int splitCalls = 0;
  final List<String>? events;
  final List<Map<String, Object?>> items;
  _ReceiptAi([this.events, List<Map<String, Object?>>? items])
      : items = items ??
            [
              {'name': 'Susu', 'amount': 25000},
              {'name': 'Roti', 'amount': 62500},
            ];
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
    events?.add('ai');
    this.userText = userText;
    system = systemPrompt;
    tools = enabledTools;
    if (systemPrompt.contains('MODE PECAH STRUK')) {
      splitCalls++;
      Map<String, Object?> act(int amount, String cat, String note) => {
            'op': 'expense',
            'amount': amount,
            'category_name': cat,
            'note': note,
            'local_date': ymd(DateTime.now()),
          };
      // Percobaan pertama sengaja salah total → harus ditolak & diulang.
      final bad = await onToolCall('propose_actions', {
        'actions': [
          act(60000, 'Makanan', 'Susu'),
          act(20000, 'Lainnya', 'Sabun')
        ]
      });
      expect(bad['ok'], isFalse);
      expect('${bad['message']}', contains('87500'));
      await onToolCall('propose_actions', {
        'actions': [
          act(60000, 'Makanan', 'Indomaret: susu, roti'),
          act(27500, 'Lainnya', 'Indomaret: sabun')
        ]
      });
      return AiReply(reply: '');
    }
    await onToolCall('propose_actions', {
      'actions': [
        {
          'op': 'expense',
          'amount': 87500,
          'note': 'Indomaret: susu, roti',
          'category_name': 'Makanan',
          'needs_review': true,
          'items': items,
          'local_date': ymd(DateTime.now()),
        }
      ]
    });
    return AiReply(reply: '');
  }

  @override
  Future<List<String>> listModels(String apiKey) async => const [];
}

void main() {
  testWidgets('Scan struk: tombol hanya saat AI aktif; OCR → AI → draft',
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
    final ai = _ReceiptAi();
    chat.scanner = _FakeScanner(
        'INDOMARET\n01/12/2026\nSUSU 25.000\nROTI 62.500\nTOTAL 87.500');
    chat.clientOverride = ai;
    await tester
        .pumpWidget(const GetMaterialApp(home: Scaffold(body: ChatPanel())));
    await frames();

    // Tanpa API key / AI belum siap → tombol scan disembunyikan.
    expect(chat.aiReady.value, isFalse);
    expect(find.byTooltip('Scan struk'), findsNothing);

    // AI siap (penyedia 'Lainnya' + URL) → tombol muncul.
    await tester.runAsync(
        () => chat.setProvider(AiProvider.custom, baseUrl: 'http://x.invalid'));
    await frames();
    expect(chat.aiReady.value, isTrue);
    expect(find.byTooltip('Scan struk'), findsOneWidget);

    // Matikan AI → tombol hilang lagi.
    await tester.runAsync(() async {
      await core.engine.setSetting('ai_enabled', 'false');
      await chat.refreshAiReady();
    });
    await frames();
    expect(find.byTooltip('Scan struk'), findsNothing);
    await tester.runAsync(() async {
      await core.engine.setSetting('ai_enabled', 'true');
      await chat.refreshAiReady();
    });
    await frames();

    await tester.tap(find.byTooltip('Scan struk'));
    await frames();
    expect(find.text('Ambil foto'), findsOneWidget);
    await tester.tap(find.text('Ambil foto'));
    await frames(14);

    // Hanya teks OCR + aturan struk yang dikirim ke AI.
    expect(ai.userText, contains('TOTAL 87.500'));
    expect(ai.system, contains('MODE STRUK'));
    // Peringatan salah baca angka (0 bergaris → 8) ada di instruksi AI.
    expect(ai.system, contains('slashed zero'));
    expect(ai.system, contains('tunai − kembalian = total'));
    expect(ai.tools, {'calculate', 'propose_actions'});
    final d = chat.messages.last.drafts.single;
    expect((d.kind, d.amount, d.note, d.source),
        ('expense', 87500, 'Indomaret: susu, roti', 'ai'));
    expect(d.date.day, DateTime.now().day);
    expect(d.state.value, 'pending');
    // AI ragu → kartu menandai nominal untuk diperiksa; bertahan setelah muat ulang.
    expect(d.needsReview, isTrue);
    expect(find.textContaining('Periksa nominal'), findsOneWidget);

    // Rincian item tampil; ubah satu item → total kartu mengikuti.
    expect(d.items!.map((i) => i.amount).toList(), [25000, 62500]);
    expect(find.text('Susu'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('item-0')));
    await frames();
    expect(find.text('Ubah item'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Susu'), 'Susu UHT');
    await tester.enterText(find.widgetWithText(TextField, '25.000'), '30000');
    await tester.tap(find.text('Simpan'));
    await frames();
    expect(d.items![0].name, 'Susu UHT');
    expect(d.items![0].amount, 30000);
    expect(d.amount, 92500); // 30.000 + 62.500
    expect(d.needsReview, isFalse, reason: 'sudah diperiksa pengguna');
    expect(find.text('Susu UHT'), findsOneWidget);

    // Hapus item → total berkurang; item terakhir tidak bisa dihapus.
    await tester.tap(find.byKey(const ValueKey('item-1')));
    await frames();
    await tester.tap(find.text('Hapus'));
    await frames();
    expect(d.items!.length, 1);
    expect(d.amount, 30000);
    await tester.tap(find.byKey(const ValueKey('item-0')));
    await frames();
    expect(find.text('Hapus'), findsNothing);
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('Batal')));
    await frames();

    // Perubahan bertahan setelah muat ulang dari DB.
    await tester.runAsync(chat.reload);
    final re =
        chat.messages.lastWhere((m) => m.drafts.isNotEmpty).drafts.single;
    expect((re.amount, re.items!.single.name), (30000, 'Susu UHT'));
    // Total tidak boleh jadi nol/negatif lewat edit (di dalam aplikasi: ada toast).
    expect(chat.editReceiptItem(re, 0, amount: -90000), isFalse);
    expect(re.amount, 30000);
    await tester.pump(const Duration(seconds: 6)); // toast penolakan selesai
    await tester.pump(const Duration(seconds: 1));
    // Tanda "periksa" hilang karena pengguna sudah memeriksa/mengubah.
    expect(re.needsReview, isFalse);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });

  testWidgets('Scan struk: teks tak terbaca → pesan, tanpa memanggil AI',
      (tester) async {
    await tester.runAsync(() async {
      final (e, _) = await makeEngine(DateTime.now());
      await e.completeOnboarding(
          capital: 1000000, plan: dailyPlan(amount: 100000));
      final core = Get.put(CoreController(e), permanent: true);
      await core.refresh(roll: false);
    });
    final chat = ensureChat();
    final ai = _ReceiptAi();
    chat.scanner = _FakeScanner('  ');
    chat.clientOverride = ai;
    await tester.runAsync(() async {
      await chat.setProvider(AiProvider.custom, baseUrl: 'http://x.invalid');
      await chat.scanReceipt(ReceiptSource.gallery);
    });
    expect(ai.userText, isNull);
    expect(chat.messages.last.error, isTrue);
    expect(chat.messages.last.text, contains('tidak terbaca'));
    Get.reset();
  });

  testWidgets('Pecah per kategori: kartu diganti, total tetap, tersimpan',
      (tester) async {
    late CoreController core;
    await tester.runAsync(() async {
      final (e, _) = await makeEngine(DateTime.now());
      await e.completeOnboarding(
          capital: 1000000, plan: dailyPlan(amount: 100000));
      core = Get.put(CoreController(e), permanent: true);
      await core.refresh(roll: false);
    });
    tester.view.physicalSize = const Size(390 * 3, 1200 * 3);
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
    final ai = _ReceiptAi();
    chat.scanner =
        _FakeScanner('INDOMARET\nSUSU 25.000\nROTI 62.500\nTOTAL 87.500');
    chat.clientOverride = ai;
    await tester
        .pumpWidget(const GetMaterialApp(home: Scaffold(body: ChatPanel())));
    await frames();
    await tester.runAsync(
        () => chat.setProvider(AiProvider.custom, baseUrl: 'http://x.invalid'));
    await tester.runAsync(() => chat.scanReceipt(ReceiptSource.camera));
    await frames();

    final holder = chat.messages.lastWhere((m) => m.drafts.isNotEmpty);
    final original = holder.drafts.single;
    expect(original.receiptText, contains('TOTAL 87.500'));
    expect(find.text('Pecah per kategori'), findsOneWidget);

    await tester.ensureVisible(find.text('Pecah per kategori'));
    await tester.tap(find.text('Pecah per kategori'));
    await frames(14);

    expect(ai.splitCalls, 1);
    // Kartu asal diganti dua kartu; total tetap persis.
    expect(holder.drafts.length, 2);
    expect(holder.drafts.contains(original), isFalse);
    expect(holder.drafts.fold<int>(0, (a, d) => a + d.amount), 87500);
    expect(holder.drafts.every((d) => d.receiptSplit), isTrue);
    expect(holder.drafts.every((d) => d.receiptText != null), isTrue);
    // Hasil pecah tidak bisa dipecah lagi.
    expect(find.text('Pecah per kategori'), findsNothing);

    // Tersimpan permanen: muat ulang dari DB.
    await tester.runAsync(chat.reload);
    final again = chat.messages.lastWhere((m) => m.drafts.length == 2);
    expect(again.drafts.map((d) => d.amount).toList(), [60000, 27500]);
    expect(again.drafts.every((d) => d.receiptSplit), isTrue);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });

  testWidgets(
      'Scan dari panel ringkas (Beranda): ruang chat dibuka SEBELUM AI jalan',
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

    final events = <String>[];
    final chat = ensureChat();
    chat.scanner = _FakeScanner('INDOMARET\nSUSU 25.000\nTOTAL 87.500');
    chat.clientOverride = _ReceiptAi(events);
    await tester.pumpWidget(GetMaterialApp(
        home: Scaffold(
            body: ChatPanel(
                compact: true,
                collapsedChild: const SizedBox(),
                onActivate: () => events.add('buka-chat')))));
    await frames();
    await tester.runAsync(
        () => chat.setProvider(AiProvider.custom, baseUrl: 'http://x.invalid'));
    await frames();

    await tester.tap(find.byTooltip('Scan struk'));
    await frames();
    await tester.tap(find.text('Pilih dari galeri'));
    await frames(14);

    expect(events.first, 'buka-chat');
    expect(events, contains('ai'));
    expect(events.indexOf('buka-chat') < events.indexOf('ai'), isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });

  testWidgets('Item tidak sama dengan total → baris selisih & ditandai',
      (tester) async {
    await tester.runAsync(() async {
      final (e, _) = await makeEngine(DateTime.now());
      await e.completeOnboarding(
          capital: 1000000, plan: dailyPlan(amount: 100000));
      final core = Get.put(CoreController(e), permanent: true);
      await core.refresh(roll: false);
    });
    final chat = ensureChat();
    chat.scanner = _FakeScanner('INDOMARET\nSUSU 25.000\nTOTAL 87.500');
    // Item hanya 80.000 padahal total 87.500.
    chat.clientOverride = _ReceiptAi(null, [
      {'name': 'Susu', 'amount': 80000},
    ]);
    await tester.runAsync(() async {
      await chat.setProvider(AiProvider.custom, baseUrl: 'http://x.invalid');
      await chat.scanReceipt(ReceiptSource.camera);
    });
    final d = chat.messages.lastWhere((m) => m.drafts.isNotEmpty).drafts.single;
    expect(d.amount, 87500);
    expect(d.items!.map((i) => (i.name, i.amount)).toList(),
        [('Susu', 80000), ('Selisih / pembulatan', 7500)]);
    expect(d.needsReview, isTrue);
    Get.reset();
  });
}
