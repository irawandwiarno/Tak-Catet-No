import 'dart:convert';
import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:file_picker/file_picker.dart';
import 'package:jatah/core/utils/date_util.dart';
import 'package:jatah/domain/engine/jatah_engine.dart';

enum BackupFormat { json, excel }

class BackupException implements Exception {
  BackupException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Format backup Excel (.xlsx):
/// - Sheet `Info`: pasangan kunci/nilai (schema_version, exported_at, ...).
/// - Satu sheet per tabel (nama sheet = nama tabel), baris 1 = nama kolom.
/// - Sheet `Transaksi (baca saja)`: ringkasan mudah dibaca, diabaikan saat restore.
class BackupCodec {
  static const infoSheet = 'Info';
  static const readableSheet = 'Transaksi (baca saja)';
  static const _infoKeys = ['schema_version', 'exported_at', 'app_version'];

  static Uint8List encodeJson(Map<String, Object?> data) => Uint8List.fromList(
      utf8.encode(const JsonEncoder.withIndent('  ').convert(data)));

  static Map<String, dynamic> decodeJson(List<int> bytes) {
    try {
      return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    } catch (_) {
      throw BackupException('File JSON tidak valid.');
    }
  }

  static CellValue? _cell(Object? v) => switch (v) {
        null => null,
        int i => IntCellValue(i),
        double d => DoubleCellValue(d),
        bool b => BoolCellValue(b),
        _ => TextCellValue('$v'),
      };

  static Object? _value(CellValue? v) => switch (v) {
        null => null,
        IntCellValue c => c.value,
        DoubleCellValue c =>
          c.value == c.value.roundToDouble() ? c.value.toInt() : c.value,
        BoolCellValue c => c.value ? 1 : 0,
        TextCellValue c => c.value.text ?? '',
        _ => v.toString(),
      };

  static Uint8List encodeExcel(Map<String, Object?> data) {
    final x = Excel.createExcel();
    final defaultSheet = x.getDefaultSheet();

    final info = x[infoSheet];
    info.appendRow([TextCellValue('key'), TextCellValue('value')]);
    for (final k in _infoKeys) {
      info.appendRow([TextCellValue(k), _cell(data[k])]);
    }

    for (final t in [
      ...JatahEngine.backupTables,
      ...JatahEngine.chatTables.where(data.containsKey)
    ]) {
      final rows = ((data[t] as List?) ?? const []).cast<Map>();
      final sheet = x[t];
      final cols =
          <String>{for (final r in rows) ...r.keys.cast<String>()}.toList();
      if (cols.isEmpty) continue;
      sheet.appendRow([for (final c in cols) TextCellValue(c)]);
      for (final r in rows) {
        sheet.appendRow([for (final c in cols) _cell(r[c])]);
      }
    }

    _appendReadable(x, data);
    x.setDefaultSheet(readableSheet);
    if (defaultSheet != null && defaultSheet != infoSheet)
      x.delete(defaultSheet);

    final bytes = x.encode();
    if (bytes == null) throw BackupException('Gagal membuat file Excel.');
    return Uint8List.fromList(bytes);
  }

  /// Sheet ringkasan untuk dibaca manusia (tidak dipakai saat restore).
  static void _appendReadable(Excel x, Map<String, Object?> data) {
    final cats = {
      for (final c in ((data['categories'] as List?) ?? const []).cast<Map>())
        c['id']: c['name'],
    };
    final s = x[readableSheet];
    s.appendRow([
      for (final h in [
        'Tanggal',
        'Jenis',
        'Kategori',
        'Nominal',
        'Catatan',
        'Status'
      ])
        TextCellValue(h),
    ]);
    final txs = ((data['transactions'] as List?) ?? const [])
        .cast<Map>()
        .toList()
      ..sort((a, b) => '${b['local_date']}'.compareTo('${a['local_date']}'));
    for (final t in txs) {
      s.appendRow([
        _cell(t['local_date']),
        _cell(t['type']),
        _cell(cats[t['category_id']] ?? ''),
        _cell(t['amount']),
        _cell(t['note'] ?? ''),
        _cell(t['status']),
      ]);
    }
  }

  static Map<String, dynamic> decodeExcel(List<int> bytes) {
    final Excel x;
    try {
      x = Excel.decodeBytes(bytes);
    } catch (_) {
      throw BackupException('File Excel tidak valid.');
    }
    final info = x.tables[infoSheet];
    if (info == null) {
      throw BackupException('Bukan file backup Jatah (sheet Info tidak ada).');
    }
    final out = <String, dynamic>{};
    for (final row in info.rows.skip(1)) {
      if (row.isEmpty) continue;
      final k = _value(row[0]?.value);
      if (k is String && k.isNotEmpty) {
        out[k] = row.length > 1 ? _value(row[1]?.value) : null;
      }
    }
    for (final t in [...JatahEngine.backupTables, ...JatahEngine.chatTables]) {
      final sheet = x.tables[t];
      if (sheet == null && JatahEngine.chatTables.contains(t)) continue;
      if (sheet == null || sheet.rows.isEmpty) {
        out[t] = <Map<String, Object?>>[];
        continue;
      }
      final header = [
        for (final c in sheet.rows.first) _value(c?.value)?.toString()
      ];
      out[t] = [
        for (final row in sheet.rows.skip(1))
          if (row.any((c) => c?.value != null))
            {
              for (var i = 0; i < header.length; i++)
                if (header[i] != null && header[i]!.isNotEmpty)
                  header[i]!: i < row.length ? _value(row[i]?.value) : null,
            },
      ];
    }
    return out;
  }
}

/// Penanda waktu nama file backup: tanggal lalu jam, mis. 2026-12-11-15-30
/// (tanpa ':' karena tidak valid di nama file Android/Windows).
String backupStamp(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${ymd(t)}-${two(t.hour)}-${two(t.minute)}';
}

/// I/O backup: simpan ke file pilihan pengguna & pilih file untuk dipulihkan.
class BackupService {
  BackupService(this.engine);
  final JatahEngine engine;

  /// Mengembalikan nama file bila tersimpan, null bila dibatalkan.
  Future<String?> export(BackupFormat format,
      {bool includeChat = false}) async {
    final data = await engine.exportData(includeChat: includeChat);
    final stamp = backupStamp(DateTime.now());
    final (name, bytes, mime) = switch (format) {
      BackupFormat.json => (
          'jatah-backup-$stamp.json',
          BackupCodec.encodeJson(data),
          'application/json'
        ),
      BackupFormat.excel => (
          'jatah-backup-$stamp.xlsx',
          BackupCodec.encodeExcel(data),
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
        ),
    };
    final uri = await FilePicker.saveFile(
      dialogTitle: 'Simpan backup',
      fileName: name,
      bytes: bytes,
      mimeType: mime,
    );
    return uri == null ? null : name;
  }

  /// Pilih file .json / .xlsx dan kembalikan datanya (belum dipulihkan).
  /// Null bila pengguna membatalkan.
  Future<Map<String, dynamic>?> pick() async {
    final files = await FilePicker.pickFiles(
      dialogTitle: 'Pilih file backup',
      type: FileType.custom,
      allowedExtensions: const ['json', 'xlsx'],
    );
    if (files.isEmpty) return null;
    final f = files.first;
    final bytes = await f.xFile.readAsBytes();
    final ext = (f.extension ?? '').toLowerCase();
    final data = switch (ext) {
      'json' => BackupCodec.decodeJson(bytes),
      'xlsx' => BackupCodec.decodeExcel(bytes),
      _ =>
        throw BackupException('Format tidak didukung. Pilih .json atau .xlsx.'),
    };
    if (data['schema_version'] is! int) {
      throw BackupException('Bukan file backup Jatah.');
    }
    return data;
  }
}
