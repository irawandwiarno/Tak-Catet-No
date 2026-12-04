import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:jatah/data/remote/ai_client.dart';

/// Klien Anthropic Claude lewat Messages API (HTTP langsung; tidak ada SDK
/// resmi untuk Dart). Non-streaming: jawaban asisten di sini pendek.
class AnthropicClient implements AiClient {
  AnthropicClient({Dio? dio}) : _dio = dio ?? newAiDio();
  final Dio _dio;

  static const _base = 'https://api.anthropic.com/v1';
  static const _version = '2026-10-21';

  /// Model yang menerima `fallbacks` sisi server (dipakai bila model
  /// menolak permintaan karena klasifikasi keamanan).
  static const _fallbackModels = {
    'claude-fable-5-2',
    'claude-fable-5-1',
    'claude-opus-5-5',
    'claude-opus-5',
    'claude-sonnet-5-5',
  };

  /// `output_config.effort` didukung Claude 4.6+ dan Opus 4.5; ditolak
  /// model lama (mis. Haiku 4.5, Sonnet 4.5).
  static bool _supportsEffort(String model) {
    final m =
        RegExp(r'claude-(opus|sonnet|haiku|fable|mythos)-(\d+)(?:-(\d+))?')
            .firstMatch(model);
    if (m == null) return false;
    final major = int.parse(m.group(2)!);
    final minor = int.tryParse(m.group(3) ?? '') ?? 0;
    if (major >= 5) return true;
    if (major == 4 && minor >= 6) return true;
    return m.group(1) == 'opus' && major == 4 && minor == 5;
  }

  Map<String, String> _headers(String apiKey, {bool fallback = false}) => {
        'x-api-key': apiKey,
        'anthropic-version': _version,
        'Content-Type': 'application/json',
        if (fallback) 'anthropic-beta': 'server-side-fallback-2026-07-01',
      };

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
    // Riwayat sudah bergantian user/model; pesan berperan sama digabung.
    final messages = <Map<String, dynamic>>[];
    void add(String role, String text) {
      if (messages.isNotEmpty &&
          messages.last['role'] == role &&
          messages.last['content'] is String) {
        messages.last['content'] = '${messages.last['content']}\n$text';
      } else {
        messages.add({'role': role, 'content': text});
      }
    }

    for (final h in history) {
      add(h['role'] == 'user' ? 'user' : 'assistant', h['text'] ?? '');
    }
    add('user', userText);

    final tools = [
      for (final t in enabledToolDecls(enabledTools))
        {
          'name': t['name'],
          'description': t['description'],
          'input_schema': jsonSchema(t['parameters'] as Map),
        }
    ];
    final fallback = _fallbackModels.contains(model);
    const url = '$_base/messages';
    var toolTurns = 0;
    while (true) {
      try {
        throwIfCancelled(cancelToken, url);
        final res = await _dio.post(
          url,
          data: {
            'model': model,
            'max_tokens': 16000,
            'system': systemPrompt,
            'messages': messages,
            if (tools.isNotEmpty) 'tools': tools,
            if (requireTool && toolTurns == 0 && tools.isNotEmpty)
              'tool_choice': {'type': 'any'},
            // Chat singkat: effort rendah cukup & hemat token.
            if (_supportsEffort(model)) 'output_config': {'effort': 'low'},
            if (fallback) 'fallbacks': 'default',
          },
          options: Options(headers: _headers(apiKey, fallback: fallback)),
          cancelToken: cancelToken,
        );
        final data = res.data as Map;
        final usage = data['usage'];
        if (usage is Map) {
          debugPrint('Claude tokens: in=${usage['input_tokens']} '
              'out=${usage['output_tokens']} turn=$toolTurns');
        }
        final stop = data['stop_reason'];
        if (stop == 'refusal') {
          throw AiException(
              'Model menolak permintaan ini. Coba ubah kalimatnya.');
        }
        final content = (data['content'] as List?) ?? const [];
        final calls = [
          for (final b in content)
            if (b is Map && b['type'] == 'tool_use') b
        ];
        if (tools.isEmpty && calls.isNotEmpty) {
          throw AiException('Asisten meminta aksi yang tidak tersedia.',
              retryable: true, modelIssue: true);
        }
        if (calls.isEmpty) {
          final text = content
              .whereType<Map>()
              .where((b) => b['type'] == 'text')
              .map((b) => b['text'])
              .whereType<String>()
              .join('\n')
              .trim();
          if (text.isEmpty && stop == 'max_tokens') {
            throw AiException('Jawaban terpotong. Coba lagi.',
                retryable: true, modelIssue: true);
          }
          return AiReply(reply: text);
        }
        if (toolTurns >= 4) {
          throw AiException('Asisten terlalu lama memproses aksi. Coba lagi.',
              retryable: true, modelIssue: true);
        }
        // Kirim balik giliran asisten apa adanya (termasuk blok thinking).
        messages.add({'role': 'assistant', 'content': content});
        final results = <Map<String, Object?>>[];
        var actionPrepared = false;
        for (final call in calls) {
          final name = call['name'] as String;
          final args = Map<String, dynamic>.from(
              (call['input'] as Map?)?.cast<String, dynamic>() ?? const {});
          final result = await onToolCall(name, args);
          if (result['ok'] == true && writeTools.contains(name)) {
            actionPrepared = true;
          }
          results.add({
            'type': 'tool_result',
            'tool_use_id': call['id'],
            'content': jsonEncode(result),
            if (result['ok'] == false) 'is_error': true,
          });
        }
        if (actionPrepared && !(continueAfterAction && toolTurns < 2)) {
          return AiReply(reply: draftReadyText);
        }
        // Semua tool_result dalam SATU pesan user.
        messages.add({'role': 'user', 'content': results});
        toolTurns++;
      } on DioException catch (e) {
        throwAiError(e, provider: 'Claude', model: model);
      }
    }
  }

  @override
  Future<List<String>> listModels(String apiKey) async {
    final ids = <String>[];
    String? after;
    try {
      do {
        final res = await _dio.get('$_base/models',
            queryParameters: {
              'limit': 100,
              if (after != null) 'after_id': after
            },
            options: Options(headers: _headers(apiKey)));
        final data = res.data as Map;
        for (final m in (data['data'] as List? ?? const [])) {
          ids.add((m as Map)['id'] as String);
        }
        after = data['has_more'] == true ? data['last_id'] as String? : null;
      } while (after != null);
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      throw AiException(
          code == 401 || code == 403
              ? 'API key tidak valid.'
              : 'Gagal mengambil daftar model (${code ?? e.type.name}).',
          code: code);
    }
    return ids; // urutan API: terbaru dulu
  }
}
