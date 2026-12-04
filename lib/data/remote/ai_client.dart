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
const writeTools = {
  'create_expense',
  'create_income',
  'transfer_money',
  'delete_transaction',
  'edit_transaction',
};

const draftReadyText =
    'Draft aksi siap. Periksa rinciannya dan konfirmasi di bawah.';

/// Satu sumber definisi tool (format skema Gemini: tipe huruf besar).
/// Penyedia lain memakai [jsonSchema] untuk mengubahnya ke JSON Schema.
/// Deskripsi sengaja ringkas: deklarasi ikut terkirim di setiap request.
const aiTools = <Map<String, Object>>[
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
          'description': 'Nama jatah yang dibebani; kosong = ikut kategori'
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
        'to': {'type': 'STRING', 'description': 'main | savings | kode jatah'},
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
        'to': {'type': 'STRING', 'description': 'main | savings | kode jatah'}
      },
      'required': ['transaction_id']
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
