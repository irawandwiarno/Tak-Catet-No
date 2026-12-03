import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:jatah/core/db/app_database.dart';
import 'package:jatah/domain/engine/jatah_engine.dart';
import 'package:jatah/domain/models.dart';

class FakeClock {
  FakeClock(this.t);
  DateTime t;
  DateTime call() => t;
}

/// Jam engine untuk test UI: harus hari ini, karena layar memakai
/// DateTime.now() ("Hari ini", tanggal pengeluaran default).
DateTime uiNow() => DateTime.now();

/// Tiap pemanggilan memakai file DB sementara sendiri. (inMemoryDatabasePath
/// dipakai bersama oleh semua test dalam satu file → data bocor antar test.)
Future<(JatahEngine, FakeClock)> makeEngine(DateTime start,
    {int? schemaVersion}) async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final dir = Directory.systemTemp.createTempSync('jatah_test_');
  final db = await AppDatabase.open(
      path: '${dir.path}/jatah.db', version: schemaVersion);
  final clock = FakeClock(start);
  return (JatahEngine(db, clock: clock.call), clock);
}

Future<void> expectBalances(JatahEngine e,
    {int? main, int? allowance, int? savings}) async {
  final b = await e.balances();
  if (main != null) expect(b['main'], main, reason: 'main');
  if (allowance != null) expect(b['allowance'], allowance, reason: 'allowance');
  if (savings != null) expect(b['savings'], savings, reason: 'savings');
}

Future<int> count(JatahEngine e, String table, [String where = '1=1']) async =>
    (await e.db.rawQuery('SELECT COUNT(*) AS n FROM $table WHERE $where'))
        .first['n'] as int;

PlanInput dailyPlan(
        {int amount = 30000,
        String leftover = 'to_savings',
        bool fallback = false,
        String missed = 'process_all'}) =>
    PlanInput(
        type: 'daily',
        amount: amount,
        leftoverPolicy: leftover,
        refillFallbackSavings: fallback,
        missedPolicy: missed);
