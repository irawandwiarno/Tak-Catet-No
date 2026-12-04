import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:jatah/data/remote/ai_client.dart';

/// Klien untuk API yang kompatibel dengan OpenAI Chat Completions:
/// OpenAI, DeepSeek, Qwen (DashScope), OpenRouter, Groq, Mistral, Ollama, dll.
class OpenAiClient implements AiClient {
  OpenAiClient({required String baseUrl, required this.providerName, Dio? dio})
      : _base = baseUrl.replaceAll(RegExp(r'/+$'), ''),
        _dio = dio ?? newAiDio();
  final String _base;
  final String providerName;
  final Dio _dio;

  Map<String, String> _headers(String apiKey) => {
        if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
        'Content-Type': 'application/json',
      };

  void _checkBase() {
    if (_base.isEmpty || !_base.startsWith('http')) {
      throw AiException('URL API belum diisi. Atur di Pengaturan → API key.');
    }
  }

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
    _checkBase();
    final messages = <Map<String, dynamic>>[
      {'role': 'system', 'content': systemPrompt},
      for (final h in history)
        {
          'role': h['role'] == 'user' ? 'user' : 'assistant',
          'content': h['text'] ?? ''
        },
      {'role': 'user', 'content': userText},
    ];
    final tools = [
      for (final t in enabledToolDecls(enabledTools))
        {
          'type': 'function',
          'function': {
            'name': t['name'],
            'description': t['description'],
            'parameters': jsonSchema(t['parameters'] as Map),
          }
        }
    ];
    final url = '$_base/chat/completions';
    var toolTurns = 0;
    while (true) {
      try {
        throwIfCancelled(cancelToken, url);
        final res = await _dio.post(
          url,
          data: {
            'model': model,
            'messages': messages,
            if (tools.isNotEmpty) 'tools': tools,
            if (requireTool && toolTurns == 0 && tools.isNotEmpty)
              'tool_choice': 'required',
            'temperature': 0.2,
            'max_tokens': 1024,
          },
          options: Options(headers: _headers(apiKey)),
          cancelToken: cancelToken,
        );
        final data = res.data as Map;
        final usage = data['usage'];
        if (usage is Map) {
          debugPrint('$providerName tokens: in=${usage['prompt_tokens']} '
              'out=${usage['completion_tokens']} turn=$toolTurns');
        }
        final choice = (data['choices'] as List?)?.firstOrNull as Map?;
        final msg = (choice?['message'] as Map?) ?? const {};
        final calls = ((msg['tool_calls'] as List?) ?? const [])
            .whereType<Map>()
            .toList();
        if (tools.isEmpty && calls.isNotEmpty) {
          throw AiException('Asisten meminta aksi yang tidak tersedia.',
              retryable: true, modelIssue: true);
        }
        if (calls.isEmpty) {
          return AiReply(reply: ((msg['content'] as String?) ?? '').trim());
        }
        if (toolTurns >= 4) {
          throw AiException('Asisten terlalu lama memproses aksi. Coba lagi.',
              retryable: true, modelIssue: true);
        }
        // Giliran asisten dikirim balik (tanpa reasoning_content: beberapa
        // penyedia menolaknya di input).
        messages.add({
          'role': 'assistant',
          'content': msg['content'],
          'tool_calls': calls,
        });
        var actionPrepared = false;
        for (final call in calls) {
          final fn = (call['function'] as Map?) ?? const {};
          final name = '${fn['name']}';
          Map<String, dynamic> args = const {};
          final raw = fn['arguments'];
          if (raw is String && raw.trim().isNotEmpty) {
            try {
              args = Map<String, dynamic>.from(jsonDecode(raw) as Map);
            } catch (_) {}
          } else if (raw is Map) {
            args = Map<String, dynamic>.from(raw);
          }
          final result = await onToolCall(name, args);
          if (result['ok'] == true && writeTools.contains(name)) {
            actionPrepared = true;
          }
          messages.add({
            'role': 'tool',
            'tool_call_id': call['id'],
            'content': jsonEncode(result),
          });
        }
        if (actionPrepared && !(continueAfterAction && toolTurns < 2)) {
          return AiReply(reply: draftReadyText);
        }
        toolTurns++;
      } on DioException catch (e) {
        throwAiError(e, provider: providerName, model: model);
      }
    }
  }

  @override
  Future<List<String>> listModels(String apiKey) async {
    _checkBase();
    const excluded = [
      'embed',
      'tts',
      'whisper',
      'dall-e',
      'moderation',
      'image',
      'audio',
      'transcribe',
      'rerank',
      'realtime',
    ];
    try {
      final res = await _dio.get('$_base/models',
          options: Options(headers: _headers(apiKey)));
      final ids = [
        for (final m in ((res.data as Map)['data'] as List? ?? const []))
          if (m is Map && m['id'] is String) m['id'] as String
      ].where((id) => !excluded.any(id.toLowerCase().contains)).toList()
        ..sort();
      return ids;
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      throw AiException(
          code == 401 || code == 403
              ? 'API key tidak valid.'
              : 'Gagal mengambil daftar model (${code ?? e.type.name}).',
          code: code);
    }
  }
}
