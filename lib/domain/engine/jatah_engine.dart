import 'dart:convert';
import 'dart:math' as math;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import 'package:jatah/core/utils/date_util.dart';
import 'package:jatah/core/utils/money.dart';
import 'package:jatah/domain/models.dart';
import 'package:jatah/domain/engine/allocation_policy.dart';
import 'package:jatah/domain/engine/period_calc.dart';

class _EditShortage implements Exception {
  const _EditShortage(this.amount);
  final int amount;
}

/// Engine uang. Aturan keras:
///  - saldo tidak pernah di-UPDATE tanpa wallet_entries (BR-06)
///  - semua operasi multi-tabel dalam 1 db.transaction (BR-38)
///  - rollover lazy saat dipanggil (BR-34)
class JatahEngine {
  JatahEngine(this.db, {DateTime Function()? clock})
      : now = clock ?? DateTime.now;

  final Database db;
  final DateTime Function() now;
  static const _uuid = Uuid();

  /// Kunci setting: dana yang dipakai bila jatah & Tabungan habis.
  /// 'main' (default) = ambil dari Utama; 'savings_minus' = Tabungan minus.
  static const shortfallKey = 'shortfall_mode';
  static const shortfallSavingsMinus = 'savings_minus';
  static const _tables = [
    'wallets',
    'categories',
    'budget_plans',
    'periods',
    'transactions',
    'wallet_entries',
    'app_settings',
    'reminders'
  ];

  String _id() => _uuid.v4();
  int get _nowMs => now().millisecondsSinceEpoch;
  DateTime _at(DateTime d, int hour) => DateTime(d.year, d.month, d.day, hour);

  // ───────────────────────── settings & query dasar ─────────────────────────
  Future<String?> getSetting(String k, {DatabaseExecutor? ex}) async {
    final r =
        await (ex ?? db).query('app_settings', where: 'key=?', whereArgs: [k]);
    return r.isEmpty ? null : r.first['value'] as String;
  }

  Future<void> setSetting(String k, String v, {DatabaseExecutor? ex}) async {
    await (ex ?? db).insert(
        'app_settings', {'key': k, 'value': v, 'updated_at': _nowMs},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<Map<String, int>> balances([DatabaseExecutor? ex]) async {
    final r = await (ex ?? db).query('wallets', columns: ['code', 'balance']);
    return {for (final m in r) m['code'] as String: m['balance'] as int};
  }

  Future<int> _bal(DatabaseExecutor ex, String code) async =>
      (await balances(ex))[code] ?? 0;

  /// Semua plan aktif (satu per dompet jatah), urut jatah tertua dulu.
  Future<List<BudgetPlan>> activePlans([DatabaseExecutor? ex]) async {
    final r = await (ex ?? db).rawQuery(
        'SELECT p.* FROM budget_plans p JOIN wallets w ON w.code = p.wallet_code '
        // allowance < allowance_2 < allowance_10 (urut dibuat).
        'WHERE p.is_active = 1 ORDER BY w.sort, LENGTH(w.code), w.code');
    return [for (final m in r) BudgetPlan.fromMap(m)];
  }

  /// Plan jatah pertama. Aturan bersama (batas hari, overdraft, dst.)
  /// sama di semua plan, jadi plan ini dipakai sebagai acuannya.
  Future<BudgetPlan?> activePlan([DatabaseExecutor? ex]) async {
    final all = await activePlans(ex);
    return all.isEmpty ? null : all.first;
  }

  Future<BudgetPlan?> planForWallet(String code, [DatabaseExecutor? ex]) async {
    final r = await (ex ?? db).query('budget_plans',
        where: 'is_active=1 AND wallet_code=?', whereArgs: [code], limit: 1);
    return r.isEmpty ? null : BudgetPlan.fromMap(r.first);
  }

  Future<BudgetPlan?> _planById(DatabaseExecutor ex, String id) async {
    final r = await ex.query('budget_plans', where: 'id=?', whereArgs: [id]);
    return r.isEmpty ? null : BudgetPlan.fromMap(r.first);
  }

  /// Jatah default untuk sebuah kategori (null bila tidak diatur / tidak aktif).
  Future<String?> pocketForCategory(String? categoryId,
      [DatabaseExecutor? ex]) async {
    if (categoryId == null) return null;
    final r = await (ex ?? db).query('categories',
        columns: ['default_wallet'], where: 'id=?', whereArgs: [categoryId]);
    final code = r.isEmpty ? null : r.first['default_wallet'] as String?;
    if (code == null) return null;
    return await planForWallet(code, ex) == null ? null : code;
  }

  /// Tolak dompet jatah yang sudah dihapus (riwayatnya tetap ada).
  Future<void> _assertActive(DatabaseExecutor txn, String? code) async {
    if (isPocket(code) && await planForWallet(code!, txn) == null) {
      throw EngineException('Jatah ini sudah tidak aktif.');
    }
  }

  Future<void> setCategoryPocket(String categoryId, String? pocket) =>
      db.update('categories', {'default_wallet': pocket, 'updated_at': _nowMs},
          where: 'id=?', whereArgs: [categoryId]);

  Future<Period?> openPeriod(String planId, [DatabaseExecutor? ex]) async {
    final r = await (ex ?? db).query('periods',
        where: "plan_id=? AND status='open'", whereArgs: [planId], limit: 1);
    return r.isEmpty ? null : Period.fromMap(r.first);
  }

  Future<Period?> _periodById(DatabaseExecutor ex, String id) async {
    final r = await ex.query('periods', where: 'id=?', whereArgs: [id]);
    return r.isEmpty ? null : Period.fromMap(r.first);
  }

  // ───────────────────────── onboarding ─────────────────────────
  Future<void> completeOnboarding(
          {required int capital, required PlanInput plan}) =>
      db.transaction((txn) async {
        final n = now();
        final eff = effectiveDate(n, plan.boundaryHour);
        final anchor = plan.anchorDate ?? eff;
        await _insertPlan(txn, plan,
            version: 1, active: true, anchor: anchor, walletCode: 'allowance');
        if (capital > 0) {
          final id = await _insertTx(txn,
              type: 'income',
              amount: capital,
              categoryId: 'ci_other',
              note: 'Modal awal',
              at: n,
              localDate: ymd(eff),
              fundingMode: 'single',
              targetWallet: 'main');
          await _entry(txn,
              txId: id,
              wallet: 'main',
              dir: 'in',
              amount: capital,
              role: 'income_in',
              seq: 0,
              at: n,
              localDate: ymd(eff),
              periodId: null,
              note: 'Modal awal');
        }
        await _ensureUpToNow(txn);
        await setSetting('onboarding_done', 'true', ex: txn);
      });

  Future<String> _insertPlan(DatabaseExecutor txn, PlanInput p,
      {required int version,
      required bool active,
      required DateTime anchor,
      required String walletCode}) async {
    final id = _id();
    final n = now();
    await txn.insert('budget_plans', {
      'id': id,
      'version': version,
      'wallet_code': walletCode,
      'name': (p.name?.trim().isEmpty ?? true) ? null : p.name!.trim(),
      'type': p.type,
      'amount': p.amount,
      'custom_days': p.customDays,
      'anchor_date': ymd(anchor),
      'anchor_day': p.anchorDay ?? anchor.day,
      'week_start_day': p.weekStartDay,
      'day_boundary_hour': p.boundaryHour,
      'rollover_minute': 0,
      'leftover_policy': p.leftoverPolicy,
      'overflow_order': 'allowance,savings,main',
      'refill_fallback_savings': p.refillFallbackSavings ? 1 : 0,
      'allow_main_overdraft': p.allowMainOverdraft ? 1 : 0,
      'missed_period_policy': p.missedPolicy,
      'count_direct_expense': p.countDirectExpense ? 1 : 0,
      'timezone': n.timeZoneName,
      'start_at': _at(anchor, p.boundaryHour).millisecondsSinceEpoch,
      'end_at': null,
      'is_active': active ? 1 : 0,
      'created_at': n.millisecondsSinceEpoch,
    });
    return id;
  }

  // ───────────────────────── rollover & catch-up ─────────────────────────
  Future<RolloverReport> ensureUpToNow() =>
      db.transaction((txn) => _ensureUpToNow(txn));

  /// BR-37: user mengonfirmasi perubahan jam perangkat.
  Future<void> confirmClockChange() =>
      setSetting('last_rollover_at', _nowMs.toString());

  Future<RolloverReport> _ensureUpToNow(DatabaseExecutor txn) async {
    final report = RolloverReport();
    final plans = await activePlans(txn);
    if (plans.isEmpty) return report;
    final nowDt = now();
    final last =
        int.tryParse(await getSetting('last_rollover_at', ex: txn) ?? '0') ?? 0;
    if (last > 0 && nowDt.millisecondsSinceEpoch < last - 6 * 3600 * 1000) {
      report.blocked = true;
      return report;
    }
    // Tiap jatah bergulir sesuai jadwalnya sendiri.
    for (final p in plans) {
      await _rollPlan(txn, p, effectiveDate(nowDt, p.boundaryHour), report);
    }
    await setSetting('last_rollover_at', _nowMs.toString(), ex: txn);
    if (!report.isEmpty) {
      await txn.insert('job_log', {
        'id': _id(),
        'job_type': report.steps.length > 1 ? 'catchup' : 'rollover',
        'ref_key': null,
        'status': 'success',
        'ran_at': _nowMs,
        'detail_json': jsonEncode({
          'periods': report.steps.length,
          'skipped': report.skipped,
          'swept': report.totalSwept,
          'refilled': report.totalRefilled,
        }),
      });
    }
    return report;
  }

  /// Tutup/buka periode satu jatah sampai periode yang memuat [eff].
  Future<void> _rollPlan(DatabaseExecutor txn, BudgetPlan startPlan,
      DateTime eff, RolloverReport report) async {
    var plan = startPlan;
    var open = await openPeriod(plan.id, txn);
    open ??=
        (await _openPeriod(txn, plan, PeriodCalc.containing(plan, eff))).$1;
    var guard = 0;
    while (!eff.isBefore(open!.endDate)) {
      if (++guard > 3650) {
        throw EngineException('Catch-up terlalu panjang. Atur ulang jatah.');
      }
      var next = PeriodCalc.containing(plan, open.endDate);
      if (next.start.isBefore(open.endDate))
        next = next.withStart(open.endDate);
      final closed = open;
      if (plan.missedPolicy == 'skip_to_current' && !eff.isBefore(next.end)) {
        final swept = await _closePeriod(txn, plan, closed);
        var s = next;
        var n = 0;
        while (!eff.isBefore(s.end)) {
          await _insertPeriod(txn, plan, s, 'skipped');
          report.skipped++;
          s = PeriodCalc.containing(plan, s.end);
          if (++n > 3650)
            throw EngineException(
                'Catch-up terlalu panjang. Atur ulang jatah.');
        }
        final o = await _openPeriod(txn, plan, s);
        report.steps.add(_step(plan, closed, swept, o));
        break;
      }
      final swept = await _closePeriod(txn, plan, closed);
      final sw = await _switchPendingPlan(txn, plan);
      if (sw != null) {
        plan = sw;
        next = PeriodCalc.containing(plan, closed.endDate);
        if (next.start.isBefore(closed.endDate))
          next = next.withStart(closed.endDate);
      }
      final o = await _openPeriod(txn, plan, next);
      report.steps.add(_step(plan, closed, swept, o));
      open = o.$1;
    }
  }

  RolloverStep _step(
          BudgetPlan plan, Period closed, int swept, (Period, int) o) =>
      RolloverStep(
          closed: closed,
          swept: swept,
          opened: o.$1,
          refilled: o.$2,
          shortfall: math.max(0, plan.amount - o.$2));

  static String _pendingKey(String walletCode) => 'pending_plan_id:$walletCode';

  /// Ganti ke plan terjadwal milik dompet jatah yang sama (bila ada).
  Future<BudgetPlan?> _switchPendingPlan(
      DatabaseExecutor txn, BudgetPlan old) async {
    final key = _pendingKey(old.walletCode);
    final pid = await getSetting(key, ex: txn);
    if (pid == null || pid.isEmpty) return null;
    final next = await _planById(txn, pid);
    if (next == null) return null;
    await txn.update('budget_plans', {'is_active': 0, 'end_at': _nowMs},
        where: 'id=?', whereArgs: [old.id]);
    await txn.update('budget_plans', {'is_active': 1},
        where: 'id=?', whereArgs: [pid]);
    await setSetting(key, '', ex: txn);
    return (await _planById(txn, pid))!;
  }

  Future<Period> _insertPeriod(DatabaseExecutor txn, BudgetPlan plan,
      PeriodSpec s, String status) async {
    final idx = Sqflite.firstIntValue(await txn.rawQuery(
            'SELECT COUNT(*) FROM periods WHERE plan_id=?', [plan.id])) ??
        0;
    final id = _id();
    await txn.insert('periods', {
      'id': id,
      'plan_id': plan.id,
      'idx': idx,
      'key': s.key,
      'start_at': _at(s.start, plan.boundaryHour).millisecondsSinceEpoch,
      'end_at': _at(s.end, plan.boundaryHour).millisecondsSinceEpoch,
      'local_start_date': ymd(s.start),
      'local_end_date': ymd(s.end),
      'budget_amount': plan.amount,
      'status': status,
      'opened_at': _nowMs,
    });
    return (await _periodById(txn, id))!;
  }

  /// Buka periode + refill (BR-11..BR-13). Idempoten via UNIQUE(plan_id,key).
  Future<(Period, int)> _openPeriod(
      DatabaseExecutor txn, BudgetPlan plan, PeriodSpec spec) async {
    final ex = await txn.query('periods',
        where: 'plan_id=? AND key=?', whereArgs: [plan.id, spec.key]);
    if (ex.isNotEmpty) {
      final p = Period.fromMap(ex.first);
      return (p, p.refilledAmount);
    }
    final p = await _insertPeriod(txn, plan, spec, 'open');
    final at = _at(spec.start, plan.boundaryHour);
    final ld = ymd(spec.start);
    final mainBal = await _bal(txn, 'main');
    var refill = math.min(plan.amount, math.max(0, mainBal));
    if (refill > 0) {
      await _moveFunds(txn,
          from: 'main',
          to: plan.walletCode,
          amount: refill,
          type: 'rollover_refill',
          outRole: 'refill_out',
          inRole: 'refill_in',
          at: at,
          localDate: ld,
          periodId: p.id,
          note: 'Isi ${plan.displayName} ${fmtShort(spec.start)} dari Modal');
    }
    if (plan.refillFallbackSavings && refill < plan.amount) {
      final extra = math.min(plan.amount - refill, await _bal(txn, 'savings'));
      if (extra > 0) {
        await _moveFunds(txn,
            from: 'savings',
            to: plan.walletCode,
            amount: extra,
            type: 'rollover_refill',
            outRole: 'refill_fallback',
            inRole: 'refill_in',
            at: at,
            localDate: ld,
            periodId: p.id,
            note:
                'Isi ${plan.displayName} ${fmtShort(spec.start)} dari Tabungan');
        refill += extra;
      }
    }
    await txn.update('periods', {'refilled_amount': refill},
        where: 'id=?', whereArgs: [p.id]);
    return ((await _periodById(txn, p.id))!, refill);
  }

  /// Sweep sesuai leftover_policy (BR-15..BR-17). Return nominal sisa.
  Future<int> _closePeriod(
      DatabaseExecutor txn, BudgetPlan plan, Period p) async {
    final w = plan.walletCode;
    final leftover = await _bal(txn, w);
    var swept = 0;
    final at = _at(p.endDate, plan.boundaryHour);
    final ld = ymd(p.endDate);
    if (leftover > 0) {
      if (plan.leftoverPolicy == 'to_savings') {
        await _moveFunds(txn,
            from: w,
            to: 'savings',
            amount: leftover,
            type: 'rollover_sweep',
            outRole: 'sweep_out',
            inRole: 'sweep_in',
            at: at,
            localDate: ld,
            periodId: p.id,
            note: 'Sisa ${plan.displayName} ${fmtShort(p.startDate)}');
        swept = leftover;
      } else if (plan.leftoverPolicy == 'burn') {
        final id = await _insertTx(txn,
            type: 'adjustment',
            amount: leftover,
            note: 'Sisa ${plan.displayName} hangus',
            source: 'auto',
            at: at,
            localDate: ld,
            periodId: p.id,
            isCorrection: true,
            fundingMode: 'single',
            targetWallet: w);
        await _entry(txn,
            txId: id,
            wallet: w,
            dir: 'out',
            amount: leftover,
            role: 'adjust_out',
            seq: 0,
            at: at,
            localDate: ld,
            periodId: p.id,
            note: 'Sisa ${plan.displayName} hangus');
      }
    }
    await txn.update('periods',
        {'status': 'closed', 'swept_amount': swept, 'closed_at': _nowMs},
        where: 'id=?', whereArgs: [p.id]);
    return swept;
  }

  // ───────────────────────── ledger primitives ─────────────────────────
  Future<String> _insertTx(DatabaseExecutor txn,
      {required String type,
      required int amount,
      String? categoryId,
      String? note,
      String source = 'manual',
      String fundingMode = 'auto',
      String? targetWallet,
      required DateTime at,
      required String localDate,
      String? periodId,
      String? reversesTxId,
      bool isCorrection = false,
      String? idem}) async {
    final id = _id();
    final n = _nowMs;
    await txn.insert('transactions', {
      'id': id,
      'type': type,
      'amount': amount,
      'category_id': categoryId,
      'note': note,
      'source': source,
      'funding_mode': fundingMode,
      'target_wallet': targetWallet,
      'occurred_at': at.millisecondsSinceEpoch,
      'local_date': localDate,
      'period_id': periodId,
      'status': 'posted',
      'reverses_tx_id': reversesTxId,
      'is_correction': isCorrection ? 1 : 0,
      'idempotency_key': idem,
      'created_at': n,
      'updated_at': n,
    });
    return id;
  }

  Future<void> _entry(DatabaseExecutor txn,
      {required String txId,
      required String wallet,
      required String dir,
      required int amount,
      required String role,
      required int seq,
      required DateTime at,
      required String localDate,
      String? periodId,
      String? note,
      bool allowNegative = false,
      bool allowSavingsNegative = false}) async {
    final bal = await _bal(txn, wallet);
    final nb = dir == 'in' ? bal + amount : bal - amount;
    // Hanya uang keluar yang bisa ditolak. Uang masuk ke dompet yang sedang
    // minus (Tabungan minus / Utama overdraft) selalu diterima: menolaknya
    // membuat rollover gagal & seluruh transaksi malam itu batal.
    if (dir == 'out' &&
        nb < 0 &&
        !(wallet == 'main' && allowNegative) &&
        !(wallet == 'savings' && allowSavingsNegative)) {
      throw EngineException(
          'Saldo $wallet tidak cukup (kurang ${Money.fmt(-nb)})');
    }
    await txn.insert('wallet_entries', {
      'id': _id(),
      'tx_id': txId,
      'wallet_id': wallet,
      'seq': seq,
      'role': role,
      'direction': dir,
      'amount': amount,
      'signed_amount': dir == 'in' ? amount : -amount,
      'balance_after': nb,
      'occurred_at': at.millisecondsSinceEpoch,
      'local_date': localDate,
      'period_id': periodId,
      'note': note,
      'created_at': _nowMs,
    });
    await txn.update('wallets', {'balance': nb, 'updated_at': _nowMs},
        where: 'id=?', whereArgs: [wallet]);
  }

  Future<String> _moveFunds(DatabaseExecutor txn,
      {required String from,
      required String to,
      required int amount,
      required String type,
      required String outRole,
      required String inRole,
      required DateTime at,
      required String localDate,
      String? periodId,
      String? note,
      String source = 'auto',
      bool allowNegative = false}) async {
    final id = await _insertTx(txn,
        type: type,
        amount: amount,
        note: note,
        source: source,
        fundingMode: 'single',
        targetWallet: to,
        at: at,
        localDate: localDate,
        periodId: periodId);
    await _entry(txn,
        txId: id,
        wallet: from,
        dir: 'out',
        amount: amount,
        role: outRole,
        seq: 0,
        at: at,
        localDate: localDate,
        periodId: periodId,
        note: note,
        allowNegative: allowNegative);
    await _entry(txn,
        txId: id,
        wallet: to,
        dir: 'in',
        amount: amount,
        role: inRole,
        seq: 1,
        at: at,
        localDate: localDate,
        periodId: periodId,
        note: note);
    return id;
  }

  /// [_recompute] untuk periode mana pun: plan dicari dari periodenya.
  Future<void> _recomputePeriod(DatabaseExecutor txn, String? periodId) async {
    if (periodId == null) return;
    final p = await _periodById(txn, periodId);
    final plan = p == null ? null : await _planById(txn, p.planId);
    if (plan != null) await _recompute(txn, periodId, plan);
  }

  /// Hitung ulang agregat periode dari ledger (BR-33).
  /// [plan] = plan pemilik periode; dompetnya = dompet jatah periode itu.
  Future<void> _recompute(
      DatabaseExecutor txn, String? periodId, BudgetPlan plan) async {
    if (periodId == null) return;
    final pocket = plan.walletCode;
    final direct = plan.countDirectExpense
        ? ''
        : " AND NOT (funding_mode='single' AND target_wallet IN ('main','savings'))";
    final total = Sqflite.firstIntValue(await txn.rawQuery(
            "SELECT COALESCE(SUM(amount),0) FROM transactions WHERE period_id=? AND type='expense' AND status='posted'$direct",
            [periodId])) ??
        0;
    final rows = await txn.rawQuery(
        "SELECT e.wallet_id w, e.role r, COALESCE(SUM(e.amount),0) a FROM wallet_entries e "
        "JOIN transactions t ON t.id=e.tx_id WHERE t.period_id=? AND t.type='expense' AND t.status='posted' "
        "GROUP BY e.wallet_id, e.role",
        [periodId]);
    var fromAllow = 0, covS = 0, covM = 0;
    for (final r in rows) {
      final a = r['a'] as int;
      if (r['w'] == pocket) fromAllow += a;
      if (r['r'] == 'overflow_savings') covS += a;
      if (r['r'] == 'overflow_main') covM += a;
    }
    final topup = Sqflite.firstIntValue(await txn.rawQuery(
            "SELECT COALESCE(SUM(e.amount),0) FROM wallet_entries e JOIN transactions t ON t.id=e.tx_id "
            "WHERE e.wallet_id=? AND e.direction='in' AND e.period_id=? AND t.status='posted' "
            "AND t.type IN ('income','transfer','adjustment')",
            [pocket, periodId])) ??
        0;
    await txn.update(
        'periods',
        {
          'spent_total': total,
          'spent_from_allowance': fromAllow,
          'covered_from_savings': covS,
          'covered_from_main': covM,
          'topup_amount': topup
        },
        where: 'id=?',
        whereArgs: [periodId]);
  }

  // ───────────────────────── pengeluaran ─────────────────────────
  Future<PostResult> postExpense(ExpenseDraft d) =>
      db.transaction((txn) => _postExpense(txn, d));

  Future<PostResult> _postExpense(DatabaseExecutor txn, ExpenseDraft d) async {
    final report = await _ensureUpToNow(txn);
    if (report.blocked)
      throw EngineException(
          'Waktu perangkat berubah. Konfirmasi dulu di Beranda.');
    final plans = await activePlans(txn);
    if (plans.isEmpty) throw EngineException('Belum ada pengaturan jatah.');
    if (d.idempotencyKey != null) {
      final ex = await txn.query('transactions',
          columns: ['id'],
          where: 'idempotency_key=?',
          whereArgs: [d.idempotencyKey]);
      if (ex.isNotEmpty) return PostResult.ok(ex.first['id'] as String);
    }
    if (d.amount < 1 || d.amount > Money.max)
      throw EngineException('Nominal tidak valid.');
    final single = d.mode == 'single';
    if (single) await _assertActive(txn, d.walletCode);

    // Jatah yang dibebani: eksplisit → dompet single (bila jatah) →
    // default kategori → jatah pertama.
    var pocket = d.pocket;
    if (single && isPocket(d.walletCode)) pocket = d.walletCode;
    pocket ??= await pocketForCategory(d.categoryId, txn);
    final plan = plans.firstWhere((p) => p.walletCode == pocket,
        orElse: () => plans.first);

    final today = effectiveDate(now(), plan.boundaryHour);
    final eff = effectiveDate(d.occurredAt, plan.boundaryHour);
    if (eff.isAfter(today))
      throw EngineException('Tanggal tidak boleh di masa depan.');
    if (d.occurredAt.millisecondsSinceEpoch < plan.startAt)
      throw EngineException('Tanggal sebelum jatah dimulai.');

    final open = await openPeriod(plan.id, txn);
    var periodId = open?.id;
    if (eff != today) {
      final pr = await txn.query('periods',
          where: 'plan_id IN (SELECT id FROM budget_plans WHERE wallet_code=?) '
              "AND local_start_date<=? AND local_end_date>? AND status!='skipped'",
          whereArgs: [plan.walletCode, ymd(eff), ymd(eff)],
          orderBy: 'local_start_date DESC',
          limit: 1);
      if (pr.isNotEmpty) periodId = pr.first['id'] as String;
    }
    // Auto: jatah ini → Tabungan → Utama (atau Tabungan minus, sesuai
    // pengaturan). Jatah lain tidak disentuh.
    final savingsMinus =
        (await getSetting(shortfallKey, ex: txn)) == shortfallSavingsMinus;
    final alloc = allocate(
        savingsAbsorbs: savingsMinus && !single,
        amount: d.amount,
        single: single,
        targetWallet: d.walletCode,
        balances: await balances(txn),
        order: plan.fundingOrderOn(eff, open?.startDate),
        allowMainOverdraft: plan.allowMainOverdraft);
    if (alloc.isShortage) return PostResult.shortage(alloc.shortage);

    final ld = ymd(eff);
    final txId = await _insertTx(txn,
        type: 'expense',
        amount: d.amount,
        categoryId: d.categoryId ?? 'c_other',
        note: d.note,
        source: d.source,
        fundingMode: d.mode,
        targetWallet: single ? d.walletCode : null,
        at: d.occurredAt,
        localDate: ld,
        periodId: periodId,
        reversesTxId: d.reversesTxId,
        idem: d.idempotencyKey);
    for (final leg in alloc.legs) {
      await _entry(txn,
          txId: txId,
          wallet: leg.walletCode,
          dir: 'out',
          amount: leg.amount,
          role: leg.role,
          seq: leg.seq,
          at: d.occurredAt,
          localDate: ld,
          periodId: periodId,
          note: d.note,
          allowNegative: plan.allowMainOverdraft,
          allowSavingsNegative: savingsMinus && !single);
    }
    await _recomputePeriod(txn, periodId);
    return PostResult.ok(txId, legs: alloc.legs, rollover: report);
  }

  /// Periode berjalan untuk transaksi yang menyentuh [wallets] (urut
  /// prioritas, mis. [tujuan, asal]): milik jatah pertama di daftar itu;
  /// bila tak ada jatah tersentuh, milik jatah pertama.
  Future<Period?> _openPeriodFor(
      DatabaseExecutor txn, List<String> wallets) async {
    final plans = await activePlans(txn);
    if (plans.isEmpty) return null;
    for (final w in wallets) {
      for (final p in plans) {
        if (p.walletCode == w) return openPeriod(p.id, txn);
      }
    }
    return openPeriod(plans.first.id, txn);
  }

  // ───────────────────────── tambah / kurang / transfer ─────────────────────────
  Future<PostResult> addIncome(
          {required String wallet,
          required int amount,
          String? categoryId,
          String? note,
          DateTime? at,
          String source = 'manual',
          String? idem}) =>
      db.transaction((txn) => _simpleIn(
          txn, wallet, amount, categoryId, note, at, source, idem,
          correction: false));

  Future<PostResult> _simpleIn(
      DatabaseExecutor txn,
      String wallet,
      int amount,
      String? categoryId,
      String? note,
      DateTime? atIn,
      String source,
      String? idem,
      {required bool correction}) async {
    final report = await _ensureUpToNow(txn);
    final plan = await activePlan(txn);
    if (plan == null) throw EngineException('Belum ada pengaturan jatah.');
    if (amount < 1 || amount > Money.max)
      throw EngineException('Nominal tidak valid.');
    if (idem != null) {
      final ex = await txn.query('transactions',
          columns: ['id'], where: 'idempotency_key=?', whereArgs: [idem]);
      if (ex.isNotEmpty) return PostResult.ok(ex.first['id'] as String);
    }
    await _assertActive(txn, wallet);
    final at = atIn ?? now();
    final ld = ymd(effectiveDate(at, plan.boundaryHour));
    final open = await _openPeriodFor(txn, [wallet]);
    final id = await _insertTx(txn,
        type: correction ? 'adjustment' : 'income',
        amount: amount,
        categoryId: correction ? null : (categoryId ?? 'ci_other'),
        note: note,
        source: source,
        fundingMode: 'single',
        targetWallet: wallet,
        at: at,
        localDate: ld,
        periodId: open?.id,
        isCorrection: correction,
        idem: idem);
    await _entry(txn,
        txId: id,
        wallet: wallet,
        dir: 'in',
        amount: amount,
        role: correction ? 'adjust_in' : 'income_in',
        seq: 0,
        at: at,
        localDate: ld,
        periodId: open?.id,
        note: note);
    await _recomputePeriod(txn, open?.id);
    return PostResult.ok(id, rollover: report);
  }

  /// Tambah/Kurang saldo (BR-26..BR-29).
  Future<PostResult> adjust(
      {required String wallet,
      required String direction,
      required int amount,
      required String note,
      String? categoryId,
      bool isCorrection = false,
      DateTime? at,
      String? idem}) async {
    if (isCorrection && note.trim().length < 3)
      throw EngineException('Alasan koreksi minimal 3 karakter.');
    if (!isCorrection && direction == 'out') {
      return postExpense(ExpenseDraft(
          amount: amount,
          categoryId: categoryId ?? 'c_other',
          note: note,
          mode: 'single',
          walletCode: wallet,
          occurredAt: at ?? now(),
          idempotencyKey: idem));
    }
    if (direction == 'in') {
      return db.transaction((txn) => _simpleIn(
          txn, wallet, amount, categoryId, note, at, 'manual', idem,
          correction: isCorrection));
    }
    // koreksi keluar
    return db.transaction((txn) async {
      final report = await _ensureUpToNow(txn);
      final plan = (await activePlan(txn))!;
      await _assertActive(txn, wallet);
      final bal = await _bal(txn, wallet);
      if (amount > bal && !(wallet == 'main' && plan.allowMainOverdraft))
        return PostResult.shortage(amount - bal);
      final a = at ?? now();
      final ld = ymd(effectiveDate(a, plan.boundaryHour));
      final open = await _openPeriodFor(txn, [wallet]);
      final id = await _insertTx(txn,
          type: 'adjustment',
          amount: amount,
          note: note,
          fundingMode: 'single',
          targetWallet: wallet,
          at: a,
          localDate: ld,
          periodId: open?.id,
          isCorrection: true,
          idem: idem);
      await _entry(txn,
          txId: id,
          wallet: wallet,
          dir: 'out',
          amount: amount,
          role: 'adjust_out',
          seq: 0,
          at: a,
          localDate: ld,
          periodId: open?.id,
          note: note,
          allowNegative: plan.allowMainOverdraft);
      return PostResult.ok(id, rollover: report);
    });
  }

  Future<PostResult> transfer(
          {required String from,
          required String to,
          required int amount,
          String? note,
          DateTime? at,
          String? idem,
          String source = 'manual'}) =>
      db.transaction((txn) => _transfer(txn,
          from: from,
          to: to,
          amount: amount,
          note: note,
          at: at,
          idem: idem,
          source: source));

  Future<PostResult> _transfer(DatabaseExecutor txn,
      {required String from,
      required String to,
      required int amount,
      String? note,
      DateTime? at,
      String? idem,
      String source = 'manual'}) async {
    final report = await _ensureUpToNow(txn);
    final plan = await activePlan(txn);
    if (plan == null) throw EngineException('Belum ada pengaturan jatah.');
    if (from == to)
      throw EngineException('Dompet asal dan tujuan harus berbeda.');
    if (amount < 1 || amount > Money.max) {
      throw EngineException('Nominal tidak valid.');
    }
    if (idem != null) {
      final ex = await txn.query('transactions',
          columns: ['id'], where: 'idempotency_key=?', whereArgs: [idem]);
      if (ex.isNotEmpty) return PostResult.ok(ex.first['id'] as String);
    }
    await _assertActive(txn, from);
    await _assertActive(txn, to);
    final bal = await _bal(txn, from);
    if (amount > bal && !(from == 'main' && plan.allowMainOverdraft)) {
      return PostResult.shortage(amount - bal);
    }
    final a = at ?? now();
    final ld = ymd(effectiveDate(a, plan.boundaryHour));
    // Top-up dihitung pada periode jatah tujuan.
    final open = await _openPeriodFor(txn, [to, from]);
    final id = await _moveFunds(txn,
        from: from,
        to: to,
        amount: amount,
        type: 'transfer',
        outRole: 'transfer_out',
        inRole: 'transfer_in',
        at: a,
        localDate: ld,
        periodId: open?.id,
        note: note,
        source: source,
        allowNegative: plan.allowMainOverdraft);
    if (idem != null) {
      await txn.update('transactions', {'idempotency_key': idem},
          where: 'id=?', whereArgs: [id]);
    }
    await _recomputePeriod(txn, open?.id);
    return PostResult.ok(id, rollover: report);
  }

  // ───────────────────────── void / edit (BR-30..BR-33) ─────────────────────────
  Future<PostResult> voidTx(String txId, {String? reason}) =>
      db.transaction((txn) => _voidTx(txn, txId, reason));

  Future<PostResult> editExpense(String txId, ExpenseDraft newDraft) async {
    try {
      return await db.transaction((txn) async {
        await _voidTx(txn, txId, 'Diubah');
        final result = await _postExpense(
            txn,
            ExpenseDraft(
                amount: newDraft.amount,
                categoryId: newDraft.categoryId,
                note: newDraft.note,
                mode: newDraft.mode,
                walletCode: newDraft.walletCode,
                occurredAt: newDraft.occurredAt,
                source: newDraft.source,
                idempotencyKey: newDraft.idempotencyKey,
                reversesTxId: txId));
        if (!result.ok) throw _EditShortage(result.shortage);
        return result;
      });
    } on _EditShortage catch (e) {
      return PostResult.shortage(e.amount);
    }
  }

  Future<PostResult> editIncome(String txId,
      {required String wallet,
      required int amount,
      String? categoryId,
      String? note,
      required DateTime at,
      String? idem,
      String source = 'ai'}) async {
    try {
      return await db.transaction((txn) async {
        await _voidTx(txn, txId, 'Diubah');
        return _simpleIn(
            txn, wallet, amount, categoryId, note, at, source, idem,
            correction: false);
      });
    } on _EditShortage catch (e) {
      return PostResult.shortage(e.amount);
    }
  }

  Future<PostResult> editTransfer(String txId,
      {required String from,
      required String to,
      required int amount,
      String? note,
      required DateTime at,
      String? idem,
      String source = 'ai'}) async {
    try {
      return await db.transaction((txn) async {
        await _voidTx(txn, txId, 'Diubah');
        final result = await _transfer(txn,
            from: from,
            to: to,
            amount: amount,
            note: note,
            at: at,
            idem: idem,
            source: source);
        if (!result.ok) throw _EditShortage(result.shortage);
        return result;
      });
    } on _EditShortage catch (e) {
      return PostResult.shortage(e.amount);
    }
  }

  Future<PostResult> _voidTx(
      DatabaseExecutor txn, String txId, String? reason) async {
    final report = await _ensureUpToNow(txn);
    final plan = (await activePlan(txn))!;
    final r = await txn.query('transactions', where: 'id=?', whereArgs: [txId]);
    if (r.isEmpty) throw EngineException('Transaksi tidak ditemukan.');
    final t = r.first;
    if (t['status'] == 'voided')
      throw EngineException('Transaksi sudah dibatalkan.');
    if ((t['type'] as String).startsWith('rollover')) {
      throw EngineException(
          'Transaksi otomatis sistem tidak bisa diubah. Koreksi lewat Transfer/Adjustment.');
    }
    if (t['type'] == 'refund')
      throw EngineException('Pembatalan tidak bisa dibatalkan lagi.');
    final entries = await txn.query('wallet_entries',
        where: 'tx_id=?', whereArgs: [txId], orderBy: 'seq');
    final open = await _openPeriodFor(
        txn, [for (final e in entries) e['wallet_id'] as String]);
    // Periode berjalan tiap jatah aktif (untuk aturan refund di bawah).
    final openByPocket = <String, String?>{
      for (final p in await activePlans(txn))
        p.walletCode: (await openPeriod(p.id, txn))?.id,
    };
    final n = now();
    final ld = ymd(effectiveDate(n, plan.boundaryHour));
    final newId = await _insertTx(txn,
        type: 'refund',
        amount: t['amount'] as int,
        note: reason ?? 'Pembatalan',
        source: 'auto',
        at: n,
        localDate: ld,
        periodId: open?.id,
        reversesTxId: txId,
        fundingMode: 'single');
    var seq = 0;
    for (final e in entries) {
      final dir = e['direction'] == 'out' ? 'in' : 'out';
      var wallet = e['wallet_id'] as String;
      var role = 'refund';
      final ep = e['period_id'] as String?;
      // Dana kembali ke jatah asal hanya bila periodenya masih berjalan
      // dan jatahnya masih aktif; selain itu ke Tabungan.
      if (isPocket(wallet) &&
          dir == 'in' &&
          ep != null &&
          (!openByPocket.containsKey(wallet) || ep != openByPocket[wallet])) {
        wallet = 'savings';
        role = 'refund_closed_period';
      }
      await _entry(txn,
          txId: newId,
          wallet: wallet,
          dir: dir,
          amount: e['amount'] as int,
          role: role,
          seq: seq++,
          at: n,
          localDate: ld,
          periodId: open?.id,
          note: reason,
          allowNegative: plan.allowMainOverdraft);
    }
    await txn.update('transactions', {'status': 'voided', 'updated_at': _nowMs},
        where: 'id=?', whereArgs: [txId]);
    await _recomputePeriod(txn, t['period_id'] as String?);
    await _recomputePeriod(txn, open?.id);
    return PostResult.ok(newId, rollover: report);
  }

  // ───────────────────────── ganti plan (M08) ─────────────────────────
  /// Ubah satu jatah ([walletCode]). startNow=false → berlaku periode berikutnya.
  Future<void> changePlan(PlanInput input,
          {required bool startNow, String walletCode = 'allowance'}) =>
      db.transaction((txn) async {
        await _ensureUpToNow(txn);
        final old = await planForWallet(walletCode, txn);
        if (old == null) throw EngineException('Jatah tidak ditemukan.');
        final open = (await openPeriod(old.id, txn))!;
        final eff = effectiveDate(now(), old.boundaryHour);
        if (!startNow) {
          final id = await _insertPlan(txn, input,
              version: old.version + 1,
              active: false,
              anchor: open.endDate,
              walletCode: walletCode);
          await setSetting(_pendingKey(walletCode), id, ex: txn);
          return;
        }
        final anchor = input.anchorDate ?? eff;
        final newId = await _insertPlan(txn, input,
            version: old.version + 1,
            active: false,
            anchor: anchor,
            walletCode: walletCode);
        await _endPeriodToday(txn, old, open, eff);
        await _closePeriod(txn, old, (await _periodById(txn, open.id))!);
        await txn.update('budget_plans', {'is_active': 0, 'end_at': _nowMs},
            where: 'id=?', whereArgs: [old.id]);
        await txn.update('budget_plans', {'is_active': 1},
            where: 'id=?', whereArgs: [newId]);
        await setSetting(_pendingKey(walletCode), '', ex: txn);
        final np = (await _planById(txn, newId))!;
        var spec = PeriodCalc.containing(np, eff);
        if (spec.start.isBefore(eff)) spec = spec.withStart(eff);
        await _openPeriod(txn, np, spec);
      });

  /// Periode berjalan dipotong sampai hari ini (dipakai saat ganti/hapus jatah).
  Future<void> _endPeriodToday(
          DatabaseExecutor txn, BudgetPlan plan, Period open, DateTime eff) =>
      txn.update(
          'periods',
          {
            'local_end_date': ymd(eff),
            'end_at': _at(eff, plan.boundaryHour).millisecondsSinceEpoch
          },
          where: 'id=?',
          whereArgs: [open.id]);

  Future<bool> hasPendingPlan() async {
    final r = await db.query('app_settings',
        where: "key LIKE 'pending_plan_id:%' AND value != ''", limit: 1);
    return r.isNotEmpty;
  }

  /// Perubahan terjadwal untuk satu jatah (null bila tidak ada).
  Future<BudgetPlan?> pendingPlanFor(String walletCode) async {
    final pid = await getSetting(_pendingKey(walletCode));
    if (pid == null || pid.isEmpty) return null;
    return _planById(db, pid);
  }

  // ───────────────────────── multi-jatah ─────────────────────────
  static const _pocketColors = [
    0xFF10B981, // hijau (jatah pertama)
    0xFF0EA5E9, // biru langit
    0xFFF97316, // oranye
    0xFFEC4899, // merah muda
    0xFF8B5CF6, // ungu
    0xFF14B8A6, // teal
  ];

  /// Tambah jatah baru: dompet + plan aktif + periode berjalan diisi sekarang.
  /// Aturan bersama (batas hari, sisa jatah, dst.) disalin dari jatah yang ada.
  /// Mengembalikan kode dompet jatah baru.
  Future<String> addPocket(PlanInput input) => db.transaction((txn) async {
        await _ensureUpToNow(txn);
        final shared = await activePlan(txn);
        final codes = {
          for (final r in await txn.query('wallets', columns: ['code']))
            r['code'] as String
        };
        var n = 2;
        while (codes.contains('allowance_$n')) {
          n++;
        }
        final code = 'allowance_$n';
        final pocketCount = codes.where(isPocket).length;
        final ms = _nowMs;
        await txn.insert('wallets', {
          'id': code,
          'code': code,
          'name': input.name?.trim().isNotEmpty == true
              ? input.name!.trim()
              : input.toPlan(now()).displayName,
          'kind': 'budget',
          'balance': 0,
          'color': _pocketColors[pocketCount % _pocketColors.length],
          'icon': 'calendar-check',
          'sort': 1,
          'is_system': 0,
          'created_at': ms,
          'updated_at': ms,
        });
        final merged = PlanInput(
          type: input.type,
          amount: input.amount,
          name: input.name,
          customDays: input.customDays,
          anchorDay: input.anchorDay,
          weekStartDay: input.weekStartDay,
          boundaryHour: shared?.boundaryHour ?? input.boundaryHour,
          leftoverPolicy: shared?.leftoverPolicy ?? input.leftoverPolicy,
          refillFallbackSavings:
              shared?.refillFallbackSavings ?? input.refillFallbackSavings,
          allowMainOverdraft:
              shared?.allowMainOverdraft ?? input.allowMainOverdraft,
          missedPolicy: shared?.missedPolicy ?? input.missedPolicy,
          countDirectExpense:
              shared?.countDirectExpense ?? input.countDirectExpense,
        );
        final eff = effectiveDate(now(), merged.boundaryHour);
        final id = await _insertPlan(txn, merged,
            version: 1,
            active: true,
            anchor: input.anchorDate ?? eff,
            walletCode: code);
        final plan = (await _planById(txn, id))!;
        var spec = PeriodCalc.containing(plan, eff);
        if (spec.start.isBefore(eff)) spec = spec.withStart(eff);
        await _openPeriod(txn, plan, spec);
        return code;
      });

  /// Ganti nama jatah (tanpa membuat versi plan baru).
  Future<void> renamePocket(String walletCode, String name) =>
      db.transaction((txn) async {
        final n = name.trim();
        await txn.update('budget_plans', {'name': n.isEmpty ? null : n},
            where: 'wallet_code=? AND end_at IS NULL', whereArgs: [walletCode]);
        if (n.isNotEmpty) {
          await txn.update('wallets', {'name': n, 'updated_at': _nowMs},
              where: 'code=?', whereArgs: [walletCode]);
        }
      });

  /// Hapus jatah: periode ditutup hari ini, sisa saldo dipindah ke Tabungan
  /// (apa pun aturan sisa jatahnya, agar uang tidak hilang), plan dinonaktifkan,
  /// kategori yang memakai jatah ini kembali ke default. Riwayat tetap ada.
  Future<void> removePocket(String walletCode) => db.transaction((txn) async {
        await _ensureUpToNow(txn);
        final plans = await activePlans(txn);
        if (plans.length <= 1) {
          throw EngineException('Minimal harus ada satu jatah.');
        }
        final plan = plans.firstWhere((p) => p.walletCode == walletCode,
            orElse: () => throw EngineException('Jatah tidak ditemukan.'));
        final eff = effectiveDate(now(), plan.boundaryHour);
        final open = await openPeriod(plan.id, txn);
        final bal = await _bal(txn, walletCode);
        if (open != null) await _endPeriodToday(txn, plan, open, eff);
        if (bal > 0) {
          await _moveFunds(txn,
              from: walletCode,
              to: 'savings',
              amount: bal,
              type: 'rollover_sweep',
              outRole: 'sweep_out',
              inRole: 'sweep_in',
              at: now(),
              localDate: ymd(eff),
              periodId: open?.id,
              note: 'Jatah ${plan.displayName} dihapus');
        }
        if (open != null) {
          await txn.update(
              'periods',
              {
                'status': 'closed',
                'swept_amount': math.max(0, bal),
                'closed_at': _nowMs
              },
              where: 'id=?',
              whereArgs: [open.id]);
        }
        await txn.update('budget_plans', {'is_active': 0, 'end_at': _nowMs},
            where: 'wallet_code=? AND end_at IS NULL', whereArgs: [walletCode]);
        await setSetting(_pendingKey(walletCode), '', ex: txn);
        await txn.update('categories', {'default_wallet': null},
            where: 'default_wallet=?', whereArgs: [walletCode]);
      });

  /// Aturan bersama untuk semua jatah (aktif & terjadwal).
  Future<void> updateSharedRules({
    required int boundaryHour,
    required String leftoverPolicy,
    required bool refillFallbackSavings,
    required bool allowMainOverdraft,
    required String missedPolicy,
    required bool countDirectExpense,
  }) =>
      db.update(
          'budget_plans',
          {
            'day_boundary_hour': boundaryHour,
            'leftover_policy': leftoverPolicy,
            'refill_fallback_savings': refillFallbackSavings ? 1 : 0,
            'allow_main_overdraft': allowMainOverdraft ? 1 : 0,
            'missed_period_policy': missedPolicy,
            'count_direct_expense': countDirectExpense ? 1 : 0,
          },
          where: 'end_at IS NULL');

  // ───────────────────────── rekonsiliasi, export, restore, reset ─────────────────────────
  Future<List<String>> reconcile({bool fix = false}) async {
    final issues = <String>[];
    final w = await db.query('wallets');
    for (final x in w) {
      final code = x['code'] as String;
      final sum = Sqflite.firstIntValue(await db.rawQuery(
              'SELECT COALESCE(SUM(signed_amount),0) FROM wallet_entries WHERE wallet_id=?',
              [code])) ??
          0;
      final bal = x['balance'] as int;
      if (sum != bal) {
        issues.add(
            'INV-1: $code cache ${Money.fmt(bal)} ≠ ledger ${Money.fmt(sum)}');
        if (fix)
          await db.update('wallets', {'balance': sum},
              where: 'code=?', whereArgs: [code]);
      }
      if (sum < 0 && code != 'main') issues.add('INV-4: $code negatif');
    }
    for (final plan in await activePlans()) {
      final c = Sqflite.firstIntValue(await db.rawQuery(
              "SELECT COUNT(*) FROM periods WHERE plan_id=? AND status='open'",
              [plan.id])) ??
          0;
      if (c != 1) {
        issues.add('INV-6: ${plan.displayName} periode open = $c (harus 1)');
      }
    }
    final bad = Sqflite.firstIntValue(await db.rawQuery(
            "SELECT COUNT(*) FROM transactions t WHERE t.status='posted' AND "
            "(SELECT COUNT(*) FROM wallet_entries e WHERE e.tx_id=t.id)=0")) ??
        0;
    if (bad > 0) issues.add('INV-2: $bad transaksi tanpa entry');
    return issues;
  }

  /// Nama tabel yang ikut backup (urutan aman untuk insert).
  static List<String> get backupTables => List.unmodifiable(_tables);

  /// Tabel riwayat chat: opsional di backup (sesi dulu, baru pesan).
  static const chatTables = ['ai_sessions', 'ai_messages'];

  /// Data backup mentah: metadata + baris tiap tabel. Dipakai JSON & Excel.
  Future<Map<String, Object?>> exportData({bool includeChat = false}) async {
    final out = <String, Object?>{
      'schema_version': 2,
      'exported_at': now().toIso8601String(),
      'app_version': '1.1.0',
    };
    for (final t in _tables) {
      out[t] = await db.query(t, orderBy: 'rowid');
    }
    if (includeChat) {
      for (final t in chatTables) {
        out[t] = await db.query(t, orderBy: 'rowid');
      }
    }
    return out;
  }

  Future<String> exportJson() async => jsonEncode(await exportData());

  /// Replace-all, atomik. Gagal → rollback (FR-M13-06).
  Future<void> restoreJson(String raw) async {
    final Map<String, dynamic> data;
    try {
      data = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      throw EngineException('File backup tidak valid.');
    }
    await restoreData(data);
  }

  /// Pulihkan dari map hasil [exportData] (sumber JSON atau Excel).
  Future<void> restoreData(Map<String, dynamic> data) async {
    final v = data['schema_version'];
    if (v is! int) throw EngineException('File backup tidak valid.');
    if (v > 2)
      throw EngineException(
          'Update aplikasi dulu (backup dari versi lebih baru).');
    if (v < 2) _upgradeBackupTo2(data);
    await db.transaction((txn) async {
      for (final t in [
        'ai_messages',
        'ai_sessions',
        'job_log',
        'wallet_entries',
        'transactions',
        'periods',
        'budget_plans',
        'categories',
        'wallets',
        'app_settings',
        'reminders'
      ]) {
        await txn.delete(t);
      }
      for (final t in [
        'wallets',
        'categories',
        'budget_plans',
        'periods',
        'transactions',
        'wallet_entries',
        'app_settings',
        'reminders'
      ]) {
        final rows = (data[t] as List?) ?? const [];
        for (final r in rows) {
          await txn.insert(t, Map<String, Object?>.from(r as Map));
        }
      }
      // Riwayat chat (hanya bila backup memuatnya). related_tx_id selalu
      // null di data kami, tapi bersihkan agar tidak melanggar FK.
      for (final t in chatTables) {
        for (final r in (data[t] as List?) ?? const []) {
          final row = Map<String, Object?>.from(r as Map);
          if (t == 'ai_messages') row['related_tx_id'] = null;
          await txn.insert(t, row);
        }
      }
    });
    final issues = await reconcile();
    if (issues.isNotEmpty) {
      await reconcile(fix: true);
    }
  }

  /// Backup v1 (satu jatah) → v2. Kolom baru budget_plans.wallet_code /
  /// categories.default_wallet terisi default DB ('allowance' / null);
  /// yang perlu diubah hanya kunci pending plan.
  static void _upgradeBackupTo2(Map<String, dynamic> data) {
    final settings = ((data['app_settings'] as List?) ?? const [])
        .map((r) => Map<String, Object?>.from(r as Map))
        .toList();
    for (final s in settings) {
      if (s['key'] == 'pending_plan_id') s['key'] = _pendingKey('allowance');
    }
    data['app_settings'] = settings;
    data['schema_version'] = 2;
  }

  Future<void> resetAll() => db.transaction((txn) async {
        for (final t in [
          'ai_messages',
          'ai_sessions',
          'job_log',
          'wallet_entries',
          'transactions',
          'periods',
          'budget_plans'
        ]) {
          await txn.delete(t);
        }
        // Kembali ke satu jatah: dompet jatah tambahan dihapus.
        await txn.delete('wallets',
            where: "code LIKE 'allowance\\_%' ESCAPE '\\'");
        await txn.update('wallets', {'balance': 0});
        await txn.update('categories', {'default_wallet': null});
        await txn.delete('app_settings', where: "key LIKE 'pending_plan_id%'");
        await setSetting('onboarding_done', 'false', ex: txn);
        await setSetting('last_rollover_at', '0', ex: txn);
      });
}
