import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:jatah/data/remote/ai_provider.dart';
import 'package:jatah/data/remote/anthropic_client.dart';
import 'package:jatah/data/remote/gemini_client.dart';
import 'package:jatah/data/remote/openai_client.dart';

class AiReply {
  AiReply({required this.reply});
  final String reply;
}

class AiException implements Exception {
  AiException(this.message,
      {this.code, this.retryable = false, bool? modelIssue})
      : modelIssue = modelIssue ??
            (code != null &&
                (code == 400 || code == 404 || code == 422 || code >= 500));
  final String message;
  final int? code;
  final bool retryable;

  /// Galat yang kemungkinan besar karena model (tidak ada, menolak
  /// permintaan, server model error/sibuk) → sarankan ganti model.
  final bool modelIssue;
  @override
  String toString() => message;
}

class AiCancelledException implements Exception {}

typedef ToolHandler = Future<Map<String, Object?>> Function(
    String name, Map<String, dynamic> args);

/// Klien chat + tool untuk satu penyedia. Semua penyedia memakai loop yang
/// sama: kirim → jalankan tool → kirim hasil → … sampai ada jawaban teks,
/// atau berhenti setelah draft aksi dibuat (lihat [continueAfterAction]).
abstract class AiClient {
  Future<AiReply> ask({
    required String apiKey,
    required String model,
    required String systemPrompt,
    required List<Map<String, String>> history, // {role: user|model, text}
    required String userText,
    required CancelToken cancelToken,
    required Set<String> enabledTools,
    required ToolHandler onToolCall,
    bool continueAfterAction = false,

    /// Wajibkan model memanggil tool pada giliran pertama (tidak boleh
    /// menjawab teks saja). Dipakai saat model mengaku sudah mencatat
    /// tanpa memanggil tool.
    bool requireTool = false,
  });

  /// Daftar model yang bisa dipakai key ini (sekaligus tes koneksi).
  Future<List<String>> listModels(String apiKey);

  factory AiClient.of(AiProvider p, {String? baseUrl}) => switch (p.kind) {
        AiApiKind.gemini => GeminiClient(),
        AiApiKind.anthropic => AnthropicClient(),
        AiApiKind.openai => OpenAiClient(
            baseUrl: (baseUrl?.trim().isNotEmpty ?? false)
                ? baseUrl!.trim()
                : p.baseUrl,
            providerName: p.name),
      };
}

Dio newAiDio() => Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 90)));

void throwIfCancelled(CancelToken token, String url) {
  if (!token.isCancelled) return;
  throw token.cancelError ??
      DioException(
          requestOptions: RequestOptions(path: url),
          type: DioExceptionType.cancel);
}

/// Tool yang membuat draft aksi (setelahnya loop boleh berhenti).
const writeTools = {'propose_actions'};

const draftReadyText =
    'Draft aksi siap. Periksa rinciannya dan konfirmasi di bawah.';

/// Jenis aksi yang boleh ada di `propose_actions` (satu tool umum, bukan
/// satu tool per jenis).
const actionOps = ['expense', 'income', 'transfer', 'edit', 'delete'];

/// Satu sumber definisi tool (format skema Gemini: tipe huruf besar).
/// Penyedia lain memakai [jsonSchema] untuk mengubahnya ke JSON Schema.
/// Hanya 3 tool umum; deklarasi ikut terkirim di setiap request, jadi ringkas.
const aiTools = <Map<String, Object>>[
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
    'name': 'query_data',
    'description':
        'Baca data. kind=spending: ringkasan rentang tanggal (isi from, to). '
            'kind=transactions: cari transaksi (isi query); wajib sebelum edit/hapus.',
    'parameters': {
      'type': 'OBJECT',
      'properties': {
        'kind': {
          'type': 'STRING',
          'enum': ['spending', 'transactions']
        },
        'from': {'type': 'STRING', 'description': 'YYYY-MM-DD'},
        'to': {'type': 'STRING', 'description': 'YYYY-MM-DD'},
        'query': {'type': 'STRING', 'description': 'catatan/kategori/nominal'}
      },
      'required': ['kind']
    }
  },
  {
    'name': 'propose_actions',
    'description':
        'Ajukan SATU ATAU LEBIH aksi sekaligus (satu panggilan untuk semua) sebagai draft '
            'yang menunggu konfirmasi pengguna. Tiap aksi punya op: expense | income | transfer '
            '| edit | delete. Isi hanya field yang relevan untuk op itu.',
    'parameters': {
      'type': 'OBJECT',
      'properties': {
        'actions': {
          'type': 'ARRAY',
          'items': {
            'type': 'OBJECT',
            'properties': {
              'op': {'type': 'STRING', 'enum': actionOps},
              'amount': {'type': 'INTEGER'},
              'note': {'type': 'STRING'},
              'category_name': {
                'type': 'STRING',
                'description': 'expense/edit'
              },
              'wallet_code': {
                'type': 'STRING',
                'description':
                    'expense: auto (default) | main | savings | kode jatah; income: main | savings | kode jatah'
              },
              'jatah': {
                'type': 'STRING',
                'description':
                    'expense: nama jatah yang dibebani; kosong = ikut kategori'
              },
              'from': {
                'type': 'STRING',
                'description': 'transfer: main | savings | kode jatah'
              },
              'to': {
                'type': 'STRING',
                'description': 'transfer: main | savings | kode jatah'
              },
              'local_date': {'type': 'STRING', 'description': 'YYYY-MM-DD'},
              'transaction_id': {
                'type': 'STRING',
                'description': 'edit/delete: dari query_data'
              },
              'reason': {'type': 'STRING', 'description': 'delete'},
              'items': {
                'type': 'ARRAY',
                'description':
                    'expense dari struk: rincian barang; jumlah semua = amount',
                'items': {
                  'type': 'OBJECT',
                  'properties': {
                    'name': {'type': 'STRING'},
                    'amount': {'type': 'INTEGER'}
                  },
                  'required': ['name', 'amount']
                }
              },
              'needs_review': {
                'type': 'BOOLEAN',
                'description':
                    'expense dari struk: true bila angka meragukan/hitungan tidak cocok'
              }
            },
            'required': ['op']
          }
        }
      },
      'required': ['actions']
    }
  },
];

List<Map<String, Object>> enabledToolDecls(Set<String> enabled) => [
      for (final t in aiTools)
        if (enabled.contains(t['name'])) t
    ];

/// Skema Gemini (OBJECT/STRING/INTEGER) → JSON Schema (object/string/integer).
Map<String, Object?> jsonSchema(Map schema) {
  final out = <String, Object?>{};
  schema.forEach((k, v) {
    if (k == 'type' && v is String) {
      out[k] = v.toLowerCase();
    } else if (k == 'properties' && v is Map) {
      out[k] = {for (final e in v.entries) e.key: jsonSchema(e.value as Map)};
    } else if (v is Map) {
      out[k as String] = jsonSchema(v);
    } else {
      out[k as String] = v;
    }
  });
  return out;
}

/// Pesan galat ramah untuk DioException (semua penyedia).
Never throwAiError(DioException e,
    {required String provider, required String model}) {
  if (CancelToken.isCancel(e)) throw AiCancelledException();
  final code = e.response?.statusCode;
  debugPrint('$provider gagal: model=$model, type=${e.type}, code=$code');
  debugPrint('Detail: ${e.response?.data ?? e.message}');
  if (code == 400 || code == 422) {
    throw AiException('Permintaan ditolak ($code). Cek nama model.',
        code: code);
  }
  if (code == 401 || code == 403) {
    throw AiException('API key tidak valid atau tidak punya akses.',
        code: code);
  }
  if (code == 402) {
    throw AiException('Saldo/kuota akun $provider habis.', code: code);
  }
  if (code == 404) {
    throw AiException('Model "$model" tidak tersedia (404).', code: code);
  }
  final retryable = code == null || code == 429 || code >= 500;
  throw AiException(
    code == 429
        ? 'Batas pemakaian $provider tercapai. Coba lagi nanti.'
        : (code == 503 || code == 529
            ? '$provider sedang sibuk ($code). Coba lagi beberapa saat.'
            : (e.type == DioExceptionType.receiveTimeout ||
                    e.type == DioExceptionType.connectionTimeout
                ? '$provider terlalu lama merespons. Coba lagi.'
                : (code != null && code >= 500
                    ? 'Server $provider error ($code) untuk model "$model".'
                    : 'Tidak bisa terhubung ke asisten (${code ?? e.type.name}).'))),
    code: code,
    retryable: retryable,
  );
}
