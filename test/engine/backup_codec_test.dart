import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jatah/data/backup_service.dart';
import 'package:jatah/domain/engine/jatah_engine.dart';
import 'package:jatah/domain/models.dart';
import 'test_helpers.dart';

Map<String, Object?> tablesOnly(Map<String, Object?> d) =>
    {for (final t in JatahEngine.backupTables) t: d[t]};

void main() {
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
      expect(decoded['schema_version'], 1, reason: '$format');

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

  test('File bukan backup ditolak', () {
    final x = Excel.createExcel();
    expect(() => BackupCodec.decodeExcel(x.encode()!),
        throwsA(isA<BackupException>()));
    expect(() => BackupCodec.decodeJson([1, 2, 3]),
        throwsA(isA<BackupException>()));
  });
}
