import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/data/remote/ai_client.dart';
import 'package:jatah/data/remote/ai_provider.dart';
import 'package:jatah/modules/ai_chat/ai_chat_page.dart';
import '../engine/test_helpers.dart';

/// Menjalankan tool `calculate`, lalu menunggu [gate] sebelum menjawab.
class _SlowClient implements AiClient {
  final gate = Completer<void>();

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
    await onToolCall('calculate', {'expression': '1000000/30'});
    await gate.future;
    return AiReply(reply: 'Sekitar Rp33.333 per hari.');
  }

  @override
  Future<List<String>> listModels(String apiKey) async => const [];
}

void main() {
  testWidgets('Indikator berpikir menampilkan langkah nyata & waktu',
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
    Future<void> frames([int n = 6]) async {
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
    final slow = _SlowClient();
    chat.clientOverride = slow;
    // Riwayat panjang: gelembung berpikir harus tetap tergulir ke layar.
    for (var i = 0; i < 30; i++) {
      chat.messages.add(ChatMessage(i.isEven ? 'user' : 'assistant',
          'Pesan lama nomor $i dengan teks yang agak panjang supaya tinggi.'));
    }
    await frames();

    late Future<void> sent;
    await tester.runAsync(() async {
      sent = chat.send('modal 1jt cukup berapa per hari selama 30 hari');
    });
    await frames();

    expect(find.byType(ThinkingBubble), findsOneWidget);
    final bubble = tester.getRect(find.byType(ThinkingBubble));
    expect(bubble.bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(ListView)).bottom + 0.5),
        reason: 'gelembung berpikir harus terlihat (tidak tertutup)');
    expect(bubble.top, greaterThanOrEqualTo(0));
    expect(find.text('Menghitung…'), findsOneWidget); // langkah aktif
    expect(find.textContaining('Bertanya ke'), findsOneWidget); // selesai
    expect(find.byIcon(Icons.check_circle_rounded), findsWidgets);

    slow.gate.complete();
    await tester.runAsync(() => sent);
    await frames();
    expect(find.byType(ThinkingBubble), findsNothing);
    expect(chat.steps, isEmpty);
    expect(find.text('Sekitar Rp33.333 per hari.'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });

  testWidgets('Gelembung berpikir yang muncul belakangan tetap digulir',
      (tester) async {
    await tester.runAsync(() async {
      final (e, _) = await makeEngine(DateTime.now());
      final core = Get.put(CoreController(e), permanent: true);
      await core.refresh(roll: false);
    });
    tester.view.physicalSize = const Size(390 * 3, 900 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    Future<void> frames([int n = 6]) async {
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
    for (var i = 0; i < 30; i++) {
      chat.messages.add(ChatMessage(i.isEven ? 'user' : 'assistant',
          'Pesan lama nomor $i dengan teks yang agak panjang supaya tinggi.'));
    }
    await frames();

    // Urutan di perangkat: pesan pengguna tampil & tergulir dulu, baru
    // kemudian (setelah simpan ke DB) gelembung berpikir muncul.
    chat.messages.add(ChatMessage('user', 'hitung jatah harianku'));
    await frames();
    chat.sending.value = true;
    chat.steps.assignAll(['Membaca pesan']);
    await frames();
    var r = tester.getRect(find.byType(ThinkingBubble));
    expect(r.bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(ListView)).bottom + 0.5),
        reason: 'muncul → digulir');

    // Langkah bertambah → gelembung memanjang, tetap terlihat.
    chat.steps.addAll(['Bertanya ke AI', 'Menghitung']);
    await frames();
    r = tester.getRect(find.byType(ThinkingBubble));
    expect(r.bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(ListView)).bottom + 0.5),
        reason: 'tumbuh → diikuti');

    chat.sending.value = false;
    chat.steps.clear();
    await frames();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    Get.reset();
  });
}
