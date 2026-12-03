import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

class AiReply {
  AiReply({required this.reply});
  final String reply;
}

class AiException implements Exception {
  AiException(this.message, {this.code, this.retryable = false});
  final String message;
  final int? code;
  final bool retryable;
  @override
  String toString() => message;
}

class AiCancelledException implements Exception {}

/// Klien Gemini (BYOK). Non-streaming v1 tanpa retry otomatis.
class GeminiClient {
  GeminiClient()
      : _dio = Dio(BaseOptions(
            connectTimeout: const Duration(seconds: 10),
            receiveTimeout: const Duration(seconds: 90)));
  final Dio _dio;

  /// Deskripsi sengaja ringkas: deklarasi tool ikut terkirim di setiap request.
  static const _tools = [
    {
      'functionDeclarations': [
        {
          'name': 'get_spending',
          'description':
              'Ringkasan transaksi rentang tanggal: total keluar/masuk, per kategori, rata-rata harian.',
          'parameters': {
            'type': 'OBJECT',
            'properties': {
              'from': {'type': 'STRING', 'description': 'YYYY-MM-DD'},
              'to': {'type': 'STRING', 'description': 'YYYY-MM-DD'}
            },
            'required': ['from', 'to']
          }
        },
        {
          'name': 'calculate',
          'description':
              'Hitung ekspresi aritmetika (+ - * / % kurung). Pakai untuk semua hitungan.',
          'parameters': {
            'type': 'OBJECT',
            'properties': {
              'expression': {'type': 'STRING'}
            },
            'required': ['expression']
          }
        },
        {
          'name': 'create_expense',
          'description':
              'Draft pengeluaran. wallet_code auto (default) kecuali pengguna menyebut dompet.',
          'parameters': {
            'type': 'OBJECT',
            'properties': {
              'amount': {'type': 'INTEGER'},
              'note': {'type': 'STRING'},
              'category_name': {'type': 'STRING'},
              'wallet_code': {
                'type': 'STRING',
                'enum': ['auto', 'allowance', 'savings', 'main']
              },
              'jatah': {
                'type': 'STRING',
                'description':
                    'Nama jatah yang dibebani; kosong = ikut kategori'
              },
              'local_date': {'type': 'STRING'}
            },
            'required': ['amount', 'wallet_code']
          }
        },
        // Kode dompet tanpa enum: kode jatah dinamis (allowance, allowance_2, ...).
        {
          'name': 'create_income',
          'description': 'Draft pemasukan.',
          'parameters': {
            'type': 'OBJECT',
            'properties': {
              'amount': {'type': 'INTEGER'},
              'note': {'type': 'STRING'},
              'wallet_code': {
                'type': 'STRING',
                'description': 'main | savings | kode jatah'
              }
            },
            'required': ['amount']
          }
        },
        {
          'name': 'transfer_money',
          'description': 'Draft transfer antar dompet.',
          'parameters': {
            'type': 'OBJECT',
            'properties': {
              'amount': {'type': 'INTEGER'},
              'from': {
                'type': 'STRING',
                'description': 'main | savings | kode jatah'
              },
              'to': {
                'type': 'STRING',
                'description': 'main | savings | kode jatah'
              },
              'note': {'type': 'STRING'}
            },
            'required': ['amount', 'from', 'to']
          }
        },
        {
          'name': 'search_transactions',
          'description':
              'Cari transaksi (catatan/kategori/nominal). Wajib sebelum edit/hapus.',
          'parameters': {
            'type': 'OBJECT',
            'properties': {
              'query': {'type': 'STRING'}
            },
            'required': ['query']
          }
        },
        {
          'name': 'delete_transaction',
          'description': 'Draft pembatalan transaksi hasil pencarian.',
          'parameters': {
            'type': 'OBJECT',
            'properties': {
              'transaction_id': {'type': 'STRING'},
              'reason': {'type': 'STRING'}
            },
            'required': ['transaction_id']
          }
        },
        {
          'name': 'edit_transaction',
          'description':
              'Draft perubahan transaksi hasil pencarian; isi field yang berubah saja.',
          'parameters': {
            'type': 'OBJECT',
            'properties': {
              'transaction_id': {'type': 'STRING'},
              'amount': {'type': 'INTEGER'},
              'note': {'type': 'STRING'},
              'category_name': {'type': 'STRING'},
              'local_date': {'type': 'STRING'},
              'wallet_code': {
                'type': 'STRING',
                'description': 'auto | main | savings | kode jatah'
              },
              'from': {
                'type': 'STRING',
                'description': 'main | savings | kode jatah'
              },
              'to': {
                'type': 'STRING',
                'description': 'main | savings | kode jatah'
              }
            },
            'required': ['transaction_id']
          }
        }
      ]
    }
  ];

  void _throwIfCancelled(CancelToken token, String url) {
    if (!token.isCancelled) return;
    throw token.cancelError ??
        DioException(
            requestOptions: RequestOptions(path: url),
            type: DioExceptionType.cancel);
  }

  Future<AiReply> ask({
    required String apiKey,
    required String model,
    required String systemPrompt,
    required List<Map<String, String>> history, // {role: user|model, text}
    required String userText,
    required CancelToken cancelToken,
    required Set<String> enabledTools,
    required Future<Map<String, Object?>> Function(
            String name, Map<String, dynamic> args)
        onToolCall,
    // true: setelah draft dibuat, beri model satu giliran lagi untuk item
    // lain (pesan berisi beberapa nominal). false: langsung selesai (hemat).
    bool continueAfterAction = false,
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
    final declarations = (_tools.first['functionDeclarations'] as List)
        .where((declaration) =>
            declaration is Map && enabledTools.contains(declaration['name']))
        .toList();
    var toolTurns = 0;
    while (true) {
      try {
        _throwIfCancelled(cancelToken, url);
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
          throw AiException('Asisten meminta aksi yang tidak tersedia.');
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
          throw AiException('Asisten terlalu lama memproses aksi. Coba lagi.');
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
          if (result['ok'] == true &&
              (name == 'create_expense' ||
                  name == 'create_income' ||
                  name == 'transfer_money' ||
                  name == 'delete_transaction' ||
                  name == 'edit_transaction')) {
            actionPrepared = true;
          }
          responses.add({
            'functionResponse': {
              'name': name,
              'response': result,
            }
          });
        }
        if (responses.isEmpty) {
          throw AiException('Asisten meminta aksi yang tidak dikenal.');
        }
        if (actionPrepared && !(continueAfterAction && toolTurns < 2)) {
          return AiReply(
              reply:
                  'Draft aksi siap. Periksa rinciannya dan konfirmasi di bawah.');
        }
        contents.add({'role': 'user', 'parts': responses});
        toolTurns++;
      } on DioException catch (e) {
        if (CancelToken.isCancel(e)) throw AiCancelledException();
        final code = e.response?.statusCode;

        if (code == 400) {
          throw AiException('Permintaan ditolak (400). Cek nama model.',
              code: code);
        }
        if (code == 401 || code == 403) {
          throw AiException('API key tidak valid atau tidak punya akses.',
              code: code);
        }
        if (code == 404) {
          throw AiException('Model "$model" tidak tersedia (404).', code: code);
        }

        debugPrint('Gemini gagal: model=$model, type=${e.type}, code=$code');
        debugPrint('Detail: ${e.response?.data ?? e.message}');
        final retryable = code == null || code == 429 || code >= 500;
        throw AiException(
          code == 429
              ? 'Batas pemakaian Gemini tercapai. Coba lagi nanti.'
              : (code == 503
                  ? 'Gemini sedang sibuk (503). Coba lagi beberapa saat.'
                  : (e.type == DioExceptionType.receiveTimeout ||
                          e.type == DioExceptionType.connectionTimeout
                      ? 'Gemini terlalu lama merespons. Coba lagi.'
                      : 'Tidak bisa terhubung ke asisten (${code ?? e.type.name}).')),
          code: code,
          retryable: retryable,
        );
      }
    }
  }

  /// Tes koneksi: daftar model yang tersedia untuk key ini.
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
