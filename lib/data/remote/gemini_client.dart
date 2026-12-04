import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:jatah/data/remote/ai_client.dart';

export 'package:jatah/data/remote/ai_client.dart'
    show AiReply, AiException, AiCancelledException, AiClient;

/// Klien Google Gemini (BYOK). Non-streaming, tanpa retry otomatis.
class GeminiClient implements AiClient {
  GeminiClient({Dio? dio}) : _dio = dio ?? newAiDio();
  final Dio _dio;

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
    final contents = <Map<String, dynamic>>[
      for (final h in history)
        {
          'role': h['role'],
          'parts': [
            {'text': h['text']}
          ]
        },
      {
        'role': 'user',
        'parts': [
          {'text': userText}
        ]
      },
    ];
    final url =
        'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent';
    final declarations = enabledToolDecls(enabledTools);
    var toolTurns = 0;
    while (true) {
      try {
        throwIfCancelled(cancelToken, url);
        final res = await _dio.post(
          url,
          data: {
            'systemInstruction': {
              'parts': [
                {'text': systemPrompt}
              ]
            },
            'contents': contents,
            if (declarations.isNotEmpty)
              'tools': [
                {'functionDeclarations': declarations}
              ],
            if (requireTool && toolTurns == 0 && declarations.isNotEmpty)
              'toolConfig': {
                'functionCallingConfig': {'mode': 'ANY'}
              },
            'generationConfig': {
              'temperature': 0.2,
              'topP': 0.9,
              'maxOutputTokens': 1024,
            },
          },
          options: Options(headers: {
            'x-goog-api-key': apiKey,
            'Content-Type': 'application/json'
          }),
          cancelToken: cancelToken,
        );
        final usage = res.data['usageMetadata'];
        if (usage is Map) {
          debugPrint('Gemini tokens: in=${usage['promptTokenCount']} '
              'out=${usage['candidatesTokenCount']} '
              'think=${usage['thoughtsTokenCount'] ?? 0} turn=$toolTurns');
        }
        final candidate =
            (res.data['candidates'] as List?)?.firstOrNull as Map?;
        final content = candidate?['content'] as Map?;
        final parts = (content?['parts'] as List?) ?? const [];
        final calls = [
          for (final part in parts)
            if (part is Map && part['functionCall'] is Map)
              Map<String, dynamic>.from(part['functionCall'] as Map)
        ];
        if (declarations.isEmpty && calls.isNotEmpty) {
          throw AiException('Asisten meminta aksi yang tidak tersedia.',
              retryable: true, modelIssue: true);
        }
        if (calls.isEmpty) {
          return AiReply(
            reply: parts
                .whereType<Map>()
                .map((part) => part['text'])
                .whereType<String>()
                .join('\n')
                .trim(),
          );
        }
        if (toolTurns >= 4) {
          throw AiException('Asisten terlalu lama memproses aksi. Coba lagi.',
              retryable: true, modelIssue: true);
        }
        contents.add(Map<String, dynamic>.from(content!));
        final responses = <Map<String, Object?>>[];
        var actionPrepared = false;
        for (final call in calls) {
          final name = call['name'] as String?;
          if (name == null) continue;
          final args = Map<String, dynamic>.from(
              (call['args'] as Map?)?.cast<String, dynamic>() ?? const {});
          final result = await onToolCall(name, args);
          if (result['ok'] == true && writeTools.contains(name)) {
            actionPrepared = true;
          }
          responses.add({
            'functionResponse': {'name': name, 'response': result}
          });
        }
        if (responses.isEmpty) {
          throw AiException('Asisten meminta aksi yang tidak dikenal.',
              retryable: true, modelIssue: true);
        }
        if (actionPrepared && !(continueAfterAction && toolTurns < 2)) {
          return AiReply(reply: draftReadyText);
        }
        contents.add({'role': 'user', 'parts': responses});
        toolTurns++;
      } on DioException catch (e) {
        throwAiError(e, provider: 'Gemini', model: model);
      }
    }
  }

  /// Tes koneksi: daftar model yang tersedia untuk key ini.
  @override
  Future<List<String>> listModels(String apiKey) async {
    const excluded = [
      'tts',
      'image',
      'live',
      'audio',
      'embedding',
      'computer-use',
      'robotics',
      'omni',
      'transcribe',
    ];
    final models = <String>{};
    String? pageToken;

    try {
      do {
        final res = await _dio.get(
          'https://generativelanguage.googleapis.com/v1beta/models',
          queryParameters: {
            'pageSize': 1000,
            if (pageToken != null) 'pageToken': pageToken,
          },
          options: Options(headers: {'x-goog-api-key': apiKey}),
        );

        for (final m in (res.data['models'] as List? ?? [])) {
          final id = (m['name'] as String).replaceFirst('models/', '');
          final methods = m['supportedGenerationMethods'] as List? ?? [];

          if (methods.contains('generateContent') &&
              id.startsWith('gemini-') &&
              id.contains('flash') && // fokus ke model free tier
              !id.startsWith('gemini-1.') &&
              !id.startsWith('gemini-2.') &&
              !excluded.any((x) => id.contains(x))) {
            models.add(id);
          }
        }
        pageToken = res.data['nextPageToken'] as String?;
      } while (pageToken != null);
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      throw AiException(
        code == 400 || code == 401 || code == 403
            ? 'API key tidak valid.'
            : 'Gagal mengambil daftar model (${code ?? e.type.name}).',
        code: code,
      );
    }

    return models.toList()..sort();
  }
}
