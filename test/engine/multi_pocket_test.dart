import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:jatah/core/db/app_database.dart';
import 'package:jatah/domain/engine/jatah_engine.dart';
import 'package:jatah/domain/models.dart';
import 'test_helpers.dart';

void main() {
  test('Migrasi DB v1 → v2: data lama utuh, plan lama jadi jatah pertama',
      () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final path =
        '${Directory.systemTemp.createTempSync('jatah_mig_').path}/jatah.db';

    // 1) DB v1 berisi satu plan aktif + plan terjadwal (format lama).
    final v1 = await AppDatabase.open(path: path, version: 1);
    final cols = (await v1.rawQuery('PRAGMA table_info(budget_plans)'))
        .map((r) => r['name'])
        .toSet();
    expect(cols.contains('wallet_code'), isFalse, reason: 'skema v1 asli');
    Map<String, Object?> plan(String id, int active, int amount) => {
          'id': id,
          'version': active == 1 ? 1 : 2,
          'type': 'daily',
          'amount': amount,
          'anchor_date': '2026-12-01',
          'anchor_day': 1,
          'week_start_day': 1,
          'day_boundary_hour': 0,
          'rollover_minute': 0,
          'leftover_policy': 'to_savings',
          'overflow_order': 'allowance,savings,main',
          'refill_fallback_savings': 0,
          'allow_main_overdraft': 0,
          'missed_period_policy': 'process_all',
          'count_direct_expense': 1,
          'timezone': 'WIB',
          'start_at': DateTime(2026, 12, 1).millisecondsSinceEpoch,
          'is_active': active,
          'created_at': 0,
        };
    await v1.insert('budget_plans', plan('p_old', 1, 30000));
    await v1.insert('budget_plans', plan('p_next', 0, 40000));
    await v1.insert('app_settings',
        {'key': 'pending_plan_id', 'value': 'p_next', 'updated_at': 0});
    await v1.update('app_settings', {'value': 'true'},
        where: 'key=?', whereArgs: ['onboarding_done']);
    await v1.close();

    // 2) Buka dengan versi terbaru → onUpgrade.
    final db = await AppDatabase.open(path: path);
    expect(await db.getVersion(), AppDatabase.schemaVersion);
    var nowT = DateTime(2026, 12, 2, 9);
    final e = JatahEngine(db, clock: () => nowT);
    final plans = await e.activePlans();
    expect(plans.map((p) => p.id), ['p_old']);
    expect(plans.single.walletCode, 'allowance');
    expect(await e.getSetting('pending_plan_id'), isNull);
    expect(await e.getSetting('pending_plan_id:allowance'), 'p_next');
    expect(await e.hasPendingPlan(), isTrue);

    // 3) Engine berjalan normal di DB hasil migrasi; plan terjadwal dipakai
    //    saat periode berganti (besoknya).
    // (Periode pertama dibuka sebelum modal masuk → refill 0, perilaku lama.)
    await e.addIncome(wallet: 'main', amount: 500000);
    nowT = DateTime(2026, 12, 3, 9);
    await e.ensureUpToNow();
    expect((await e.activePlans()).single.id, 'p_next');
    expect((await e.balances())['allowance'], 40000);
    expect(await e.reconcile(), isEmpty);
    await db.close();
  });

  test('Multi-jatah: Harian + Mingguan + Bulanan berjalan bersamaan', () async {
    // Rabu, 2 Des 2026.
    final (e, clock) = await makeEngine(DateTime(2026, 12, 2, 9));
    await e.completeOnboarding(
        capital: 3000000,
        plan: PlanInput(type: 'daily', amount: 30000, name: 'Makan'));
    final weekly = await e
        .addPocket(PlanInput(type: 'weekly', amount: 200000, name: 'Bensin'));
    final monthly = await e.addPocket(
        PlanInput(type: 'monthly', amount: 1000000, anchorDay: 1, name: 'Kos'));
    expect(weekly, 'allowance_2');
    expect(monthly, 'allowance_3');

    Future<Map<String, int>> bal() => e.balances();
    var b = await bal();
    expect(b['allowance'], 30000);
    expect(b[weekly], 200000);
    expect(b[monthly], 1000000);
    expect(b['main'], 3000000 - 30000 - 200000 - 1000000);
    expect((await e.activePlans()).map((p) => p.displayName),
        ['Makan', 'Bensin', 'Kos']);

    // Default kategori → jatah.
    await e.setCategoryPocket('c_transport', weekly);
    await e.postExpense(ExpenseDraft(
        amount: 50000, categoryId: 'c_transport', occurredAt: clock.t));
    b = await bal();
    expect(b[weekly], 150000, reason: 'bensin dibebankan ke Mingguan');
    expect(b['allowance'], 30000, reason: 'Harian tidak tersentuh');

    // Tanpa default → jatah pertama.
    await e.postExpense(
        ExpenseDraft(amount: 20000, categoryId: 'c_food', occurredAt: clock.t));
    expect((await bal())['allowance'], 10000);

    // Pilihan eksplisit menang atas default kategori.
    await e.postExpense(ExpenseDraft(
        amount: 100000,
        categoryId: 'c_transport',
        pocket: monthly,
        occurredAt: clock.t));
    b = await bal();
    expect(b[monthly], 900000);
    expect(b[weekly], 150000);

    // Kurang: jatah terpilih → Tabungan → Utama; jatah lain TIDAK disentuh.
    final mainBefore = b['main']!;
    final r = await e.postExpense(ExpenseDraft(
        amount: 180000, categoryId: 'c_transport', occurredAt: clock.t));
    expect(r.ok, isTrue);
    b = await bal();
    expect(b[weekly], 0);
    expect(b['main'], mainBefore - 30000);
    expect(b['allowance'], 10000);
    expect(b[monthly], 900000);

    // Periode tiap jatah tercatat di periodenya sendiri.
    final weeklyPlan = (await e.planForWallet(weekly))!;
    final wp = (await e.openPeriod(weeklyPlan.id))!;
    expect(wp.spentTotal, 50000 + 180000);
    expect(wp.coveredFromMain, 30000);

    // Batalkan pengeluaran Mingguan di periode berjalan → kembali ke Mingguan.
    final tx = await e.db
        .query('transactions', where: "type='expense' AND amount=50000");
    await e.voidTx(tx.first['id'] as String);
    expect((await bal())[weekly], 50000);

    // Besok (Kamis): hanya Harian yang bergulir.
    clock.t = DateTime(2026, 12, 3, 9);
    await e.ensureUpToNow();
    b = await bal();
    expect(b['allowance'], 30000, reason: 'Harian diisi ulang');
    expect(b['savings'], 10000, reason: 'sisa Harian kemarin → Tabungan');
    expect(b[weekly], 50000, reason: 'Mingguan belum berganti');
    expect(b[monthly], 900000);

    // Senin 7 Des: Mingguan bergulir (sisa 50rb → Tabungan, isi 200rb).
    clock.t = DateTime(2026, 12, 7, 9);
    await e.ensureUpToNow();
    b = await bal();
    expect(b[weekly], 200000);
    expect(b[monthly], 900000, reason: 'Bulanan baru berganti tgl 1');

    // Aturan bersama berlaku untuk semua jatah.
    await e.updateSharedRules(
        boundaryHour: 0,
        leftoverPolicy: 'carryover',
        refillFallbackSavings: false,
        allowMainOverdraft: false,
        missedPolicy: 'process_all',
        countDirectExpense: true);
    expect((await e.activePlans()).map((p) => p.leftoverPolicy).toSet(),
        {'carryover'});

    // Ubah satu jatah saja (Bensin jadi 250rb, mulai periode berikutnya).
    await e.changePlan(
        PlanInput(type: 'weekly', amount: 250000, name: 'Bensin'),
        startNow: false,
        walletCode: weekly);
    expect((await e.pendingPlanFor(weekly))?.amount, 250000);
    expect(await e.pendingPlanFor('allowance'), isNull);

    // Hapus Bulanan: sisa ke Tabungan, kategori kembali default.
    await e.setCategoryPocket('c_home', monthly);
    final savingsBefore = (await bal())['savings']!;
    await e.removePocket(monthly);
    b = await bal();
    expect(b[monthly], 0);
    expect(b['savings'], savingsBefore + 900000);
    expect((await e.activePlans()).map((p) => p.walletCode),
        ['allowance', weekly]);
    expect(await e.pocketForCategory('c_home'), isNull);
    // Jatah yang sudah dihapus tidak bisa menerima/mengeluarkan dana lagi.
    await expectLater(e.transfer(from: 'main', to: monthly, amount: 1000),
        throwsA(isA<EngineException>()));
    await expectLater(
        e.removePocket(weekly).then((_) => e.removePocket('allowance')),
        throwsA(isA<EngineException>()),
        reason: 'minimal satu jatah');

    expect(await e.reconcile(), isEmpty);

    // Backup v2 memuat semua jatah dan bisa dipulihkan utuh.
    final before = await bal();
    final snap = await e.exportData();
    await e.postExpense(ExpenseDraft(amount: 1000, occurredAt: clock.t));
    await e.restoreData(snap);
    expect(await bal(), before);
    expect(await e.reconcile(), isEmpty);
  });

  test('Backup v1 (satu jatah) tetap bisa dipulihkan', () async {
    final (e, _) = await makeEngine(DateTime(2026, 12, 2, 9));
    await e.completeOnboarding(capital: 100000, plan: dailyPlan());
    final snap = await e.exportData();
    // Tiru backup v1: tanpa kolom baru & kunci pending lama.
    snap['schema_version'] = 1;
    snap['budget_plans'] = [
      for (final r in (snap['budget_plans'] as List).cast<Map>())
        Map.of(r)
          ..remove('wallet_code')
          ..remove('name')
    ];
    snap['categories'] = [
      for (final r in (snap['categories'] as List).cast<Map>())
        Map.of(r)..remove('default_wallet')
    ];
    snap['app_settings'] = [
      ...(snap['app_settings'] as List),
      {'key': 'pending_plan_id', 'value': '', 'updated_at': 0},
    ];
    await e.restoreData(Map<String, dynamic>.from(snap));
    expect((await e.activePlans()).single.walletCode, 'allowance');
    expect(await e.reconcile(), isEmpty);
  });
}
