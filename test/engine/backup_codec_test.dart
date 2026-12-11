import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jatah/data/backup_service.dart';
import 'package:jatah/domain/engine/jatah_engine.dart';
import 'package:jatah/domain/models.dart';
import 'test_helpers.dart';

Map<String, Object?> tablesOnly(Map<String, Object?> d) =>
    {for (final t in JatahEngine.backupTables) t: d[t]};

void main() {
  backupNameTests();
  test('Backup Excel & JSON: export → ubah data → restore = data semula',
      () async {
    final (e, clock) = await makeEngine(DateTime(2026, 11, 30, 8));
    await e.completeOnboarding(capital: 1000000, plan: dailyPlan());
    await e.postExpense(ExpenseDraft(
        amount: 15000, note: 'Makan "siang", 2 porsi', occurredAt: clock.t));
    await e.addIncome(wallet: 'main', amount: 250000, note: 'Gaji');
    final original = await e.exportData();

    for (final format in BackupFormat.values) {
      final bytes = format == BackupFormat.excel
          ? BackupCodec.encodeExcel(original)
          : BackupCodec.encodeJson(original);
      final decoded = format == BackupFormat.excel
          ? BackupCodec.decodeExcel(bytes)
          : BackupCodec.decodeJson(bytes);
      expect(decoded['schema_version'], 2, reason: '$format');

      // Ubah data supaya restore benar-benar mengganti.
      await e.postExpense(ExpenseDraft(amount: 9000, occurredAt: clock.t));
      await e.restoreData(decoded);

      final after = await e.exportData();
      expect(tablesOnly(after), tablesOnly(original), reason: '$format');
      await expectBalances(e, main: 1220000, allowance: 15000);
    }

    // Excel punya sheet ringkasan yang mudah dibaca & tanpa Sheet1 kosong.
    // (Satu test saja: makeEngine berbagi satu DB in-memory antar test.)
    final x = Excel.decodeBytes(BackupCodec.encodeExcel(original));
    expect(x.tables.keys, contains(BackupCodec.readableSheet));
    expect(x.tables.keys, contains(BackupCodec.infoSheet));
    expect(x.tables.keys, isNot(contains('Sheet1')));
    expect(x.tables[BackupCodec.readableSheet]!.maxRows, greaterThan(1));
  });

  test('Backup dengan riwayat chat (Excel & JSON) pulih utuh', () async {
    final (e, _) = await makeEngine(DateTime(2026, 11, 30, 8));
    await e.completeOnboarding(capital: 1000000, plan: dailyPlan());
    final now = DateTime.now().millisecondsSinceEpoch;
    await e.db.insert('ai_sessions',
        {'id': 'default', 'title': 'Asisten Jatah', 'created_at': now});
    await e.db.insert('ai_messages', {
      'id': 'm1',
      'session_id': 'default',
      'role': 'assistant',
      'content': 'Catat makan 15k. Simpan?',
      'payload_json': '{"drafts":[{"kind":"expense","amount":15000}]}',
      'status': 'ok',
      'created_at': now,
    });
    final original = await e.exportData(includeChat: true);
    for (final format in BackupFormat.values) {
      final bytes = format == BackupFormat.excel
          ? BackupCodec.encodeExcel(original)
          : BackupCodec.encodeJson(original);
      final decoded = format == BackupFormat.excel
          ? BackupCodec.decodeExcel(bytes)
          : BackupCodec.decodeJson(bytes);
      await e.db.delete('ai_messages');
      await e.db.delete('ai_sessions');
      await e.restoreData(decoded);
      final rows = await e.db.query('ai_messages');
      expect(rows.single['content'], 'Catat makan 15k. Simpan?',
          reason: '$format');
      expect(rows.single['payload_json'], contains('15000'), reason: '$format');
    }
    // Backup tanpa chat tidak memuat tabel chat.
    expect((await e.exportData()).containsKey('ai_messages'), isFalse);
  });

  test('File bukan backup ditolak', () {
    final x = Excel.createExcel();
    expect(() => BackupCodec.decodeExcel(x.encode()!),
        throwsA(isA<BackupException>()));
    expect(() => BackupCodec.decodeJson([1, 2, 3]),
        throwsA(isA<BackupException>()));
  });
}

void backupNameTests() {
  test('Nama file backup: tanggal lalu jam di paling akhir', () {
    expect(backupStamp(DateTime(2026, 12, 11, 15, 30)), '2026-12-11-15-30');
    expect(backupStamp(DateTime(2026, 1, 5, 7, 4)), '2026-01-05-07-04');
  });
}
