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

  Future<BudgetPlan?> activePlan([DatabaseExecutor? ex]) async {
    final r =
        await (ex ?? db).query('budget_plans', where: 'is_active=1', limit: 1);
    return r.isEmpty ? null : BudgetPlan.fromMap(r.first);
  }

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
        final planId = await _insertPlan(txn, plan,
            version: 1, active: true, anchor: anchor);
        await setSetting('active_plan_id', planId, ex: txn);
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
      required DateTime anchor}) async {
    final id = _id();
    final n = now();
    await txn.insert('budget_plans', {
      'id': id,
      'version': version,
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
    var plan = await activePlan(txn);
    if (plan == null) return report;
    final nowDt = now();
    final last =
        int.tryParse(await getSetting('last_rollover_at', ex: txn) ?? '0') ?? 0;
    if (last > 0 && nowDt.millisecondsSinceEpoch < last - 6 * 3600 * 1000) {
      report.blocked = true;
      return report;
    }
    final eff = effectiveDate(nowDt, plan.boundaryHour);
    var open = await openPeriod(plan.id, txn);
    if (open == null) {
      open =
          (await _openPeriod(txn, plan, PeriodCalc.containing(plan, eff))).$1;
    }
    var guard = 0;
    while (!eff.isBefore(open!.endDate)) {
      if (++guard > 3650)
        throw EngineException('Catch-up terlalu panjang. Atur ulang jatah.');
      var next = PeriodCalc.containing(plan!, open.endDate);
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

  RolloverStep _step(
          BudgetPlan plan, Period closed, int swept, (Period, int) o) =>
      RolloverStep(
          closed: closed,
          swept: swept,
          opened: o.$1,
          refilled: o.$2,
          shortfall: math.max(0, plan.amount - o.$2));

  Future<BudgetPlan?> _switchPendingPlan(
      DatabaseExecutor txn, BudgetPlan old) async {
    final pid = await getSetting('pending_plan_id', ex: txn);
    if (pid == null || pid.isEmpty) return null;
    final r = await txn.query('budget_plans', where: 'id=?', whereArgs: [pid]);
    if (r.isEmpty) return null;
    await txn.update('budget_plans', {'is_active': 0, 'end_at': _nowMs},
        where: 'id=?', whereArgs: [old.id]);
    await txn.update('budget_plans', {'is_active': 1},
        where: 'id=?', whereArgs: [pid]);
    await setSetting('active_plan_id', pid, ex: txn);
    await setSetting('pending_plan_id', '', ex: txn);
    return BudgetPlan.fromMap(
        (await txn.query('budget_plans', where: 'id=?', whereArgs: [pid]))
            .first);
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
          to: 'allowance',
          amount: refill,
          type: 'rollover_refill',
          outRole: 'refill_out',
          inRole: 'refill_in',
          at: at,
          localDate: ld,
          periodId: p.id,
          note: 'Isi jatah ${fmtShort(spec.start)} dari Modal');
    }
    if (plan.refillFallbackSavings && refill < plan.amount) {
      final extra = math.min(plan.amount - refill, await _bal(txn, 'savings'));
      if (extra > 0) {
        await _moveFunds(txn,
            from: 'savings',
            to: 'allowance',
            amount: extra,
            type: 'rollover_refill',
            outRole: 'refill_fallback',
            inRole: 'refill_in',
            at: at,
            localDate: ld,
            periodId: p.id,
            note: 'Isi jatah ${fmtShort(spec.start)} dari Tabungan');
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
    final leftover = await _bal(txn, 'allowance');
    var swept = 0;
    final at = _at(p.endDate, plan.boundaryHour);
    final ld = ymd(p.endDate);
    if (leftover > 0) {
      if (plan.leftoverPolicy == 'to_savings') {
        await _moveFunds(txn,
            from: 'allowance',
            to: 'savings',
            amount: leftover,
            type: 'rollover_sweep',
            outRole: 'sweep_out',
            inRole: 'sweep_in',
            at: at,
            localDate: ld,
            periodId: p.id,
            note: 'Sisa jatah ${fmtShort(p.startDate)}');
        swept = leftover;
      } else if (plan.leftoverPolicy == 'burn') {
        final id = await _insertTx(txn,
            type: 'adjustment',
            amount: leftover,
            note: 'Sisa jatah hangus',
            source: 'auto',
            at: at,
            localDate: ld,
            periodId: p.id,
            isCorrection: true,
            fundingMode: 'single',
            targetWallet: 'allowance');
        await _entry(txn,
            txId: id,
            wallet: 'allowance',
            dir: 'out',
            amount: leftover,
            role: 'adjust_out',
            seq: 0,
            at: at,
            localDate: ld,
            periodId: p.id,
            note: 'Sisa jatah hangus');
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
      bool allowNegative = false}) async {
    final bal = await _bal(txn, wallet);
    final nb = dir == 'in' ? bal + amount : bal - amount;
    if (nb < 0 && !(wallet == 'main' && allowNegative)) {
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

  /// Hitung ulang agregat periode dari ledger (BR-33).
  Future<void> _recompute(
      DatabaseExecutor txn, String? periodId, BudgetPlan plan) async {
    if (periodId == null) return;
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
      if (r['w'] == 'allowance') fromAllow += a;
      if (r['r'] == 'overflow_savings') covS += a;
      if (r['r'] == 'overflow_main') covM += a;
    }
    final topup = Sqflite.firstIntValue(await txn.rawQuery(
            "SELECT COALESCE(SUM(e.amount),0) FROM wallet_entries e JOIN transactions t ON t.id=e.tx_id "
            "WHERE e.wallet_id='allowance' AND e.direction='in' AND e.period_id=? AND t.status='posted' "
            "AND t.type IN ('income','transfer','adjustment')",
            [periodId])) ??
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
    final plan = await activePlan(txn);
    if (plan == null) throw EngineException('Belum ada pengaturan jatah.');
    if (d.idempotencyKey != null) {
      final ex = await txn.query('transactions',
          columns: ['id'],
          where: 'idempotency_key=?',
          whereArgs: [d.idempotencyKey]);
      if (ex.isNotEmpty) return PostResult.ok(ex.first['id'] as String);
    }
    if (d.amount < 1 || d.amount > Money.max)
      throw EngineException('Nominal tidak valid.');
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
          where:
              "local_start_date<=? AND local_end_date>? AND status!='skipped'",
          whereArgs: [ymd(eff), ymd(eff)],
          orderBy: 'local_start_date DESC',
          limit: 1);
      if (pr.isNotEmpty) periodId = pr.first['id'] as String;
    }
    final single = d.mode == 'single';
    final alloc = allocate(
        amount: d.amount,
        single: single,
        targetWallet: d.walletCode,
        balances: await balances(txn),
        order: plan.overflowOrder,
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
          allowNegative: plan.allowMainOverdraft);
    }
    await _recompute(txn, periodId, plan);
    return PostResult.ok(txId, legs: alloc.legs, rollover: report);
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
    final at = atIn ?? now();
    final ld = ymd(effectiveDate(at, plan.boundaryHour));
    final open = await openPeriod(plan.id, txn);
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
    await _recompute(txn, open?.id, plan);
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
      final bal = await _bal(txn, wallet);
      if (amount > bal && !(wallet == 'main' && plan.allowMainOverdraft))
        return PostResult.shortage(amount - bal);
      final a = at ?? now();
      final ld = ymd(effectiveDate(a, plan.boundaryHour));
      final open = await openPeriod(plan.id, txn);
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
    final bal = await _bal(txn, from);
    if (amount > bal && !(from == 'main' && plan.allowMainOverdraft)) {
      return PostResult.shortage(amount - bal);
    }
    final a = at ?? now();
    final ld = ymd(effectiveDate(a, plan.boundaryHour));
    final open = await openPeriod(plan.id, txn);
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
    await _recompute(txn, open?.id, plan);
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
    final open = await openPeriod(plan.id, txn);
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
      if (wallet == 'allowance' &&
          dir == 'in' &&
          ep != null &&
          ep != open?.id) {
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
    await _recompute(txn, t['period_id'] as String?, plan);
    await _recompute(txn, open?.id, plan);
    return PostResult.ok(newId, rollover: report);
  }

  // ───────────────────────── ganti plan (M08) ─────────────────────────
  Future<void> changePlan(PlanInput input, {required bool startNow}) =>
      db.transaction((txn) async {
        await _ensureUpToNow(txn);
        final old = (await activePlan(txn))!;
        final open = (await openPeriod(old.id, txn))!;
        final eff = effectiveDate(now(), old.boundaryHour);
        if (!startNow) {
          final id = await _insertPlan(txn, input,
              version: old.version + 1, active: false, anchor: open.endDate);
          await setSetting('pending_plan_id', id, ex: txn);
          return;
        }
        final anchor = input.anchorDate ?? eff;
        final newId = await _insertPlan(txn, input,
            version: old.version + 1, active: false, anchor: anchor);
        await txn.update(
            'periods',
            {
              'local_end_date': ymd(eff),
              'end_at': _at(eff, old.boundaryHour).millisecondsSinceEpoch
            },
            where: 'id=?',
            whereArgs: [open.id]);
        await _closePeriod(txn, old, (await _periodById(txn, open.id))!);
        await txn.update('budget_plans', {'is_active': 0, 'end_at': _nowMs},
            where: 'id=?', whereArgs: [old.id]);
        await txn.update('budget_plans', {'is_active': 1},
            where: 'id=?', whereArgs: [newId]);
        await setSetting('active_plan_id', newId, ex: txn);
        await setSetting('pending_plan_id', '', ex: txn);
        final np = (await activePlan(txn))!;
        var spec = PeriodCalc.containing(np, eff);
        if (spec.start.isBefore(eff)) spec = spec.withStart(eff);
        await _openPeriod(txn, np, spec);
      });

  Future<bool> hasPendingPlan() async =>
      ((await getSetting('pending_plan_id')) ?? '').isNotEmpty;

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
    final plan = await activePlan();
    if (plan != null) {
      final c = Sqflite.firstIntValue(await db.rawQuery(
              "SELECT COUNT(*) FROM periods WHERE plan_id=? AND status='open'",
              [plan.id])) ??
          0;
      if (c != 1) issues.add('INV-6: periode open = $c (harus 1)');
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

  /// Data backup mentah: metadata + baris tiap tabel. Dipakai JSON & Excel.
  Future<Map<String, Object?>> exportData() async {
    final out = <String, Object?>{
      'schema_version': 1,
      'exported_at': now().toIso8601String(),
      'app_version': '1.0.1',
    };
    for (final t in _tables) {
      out[t] = await db.query(t, orderBy: 'rowid');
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
    if (v > 1)
      throw EngineException(
          'Update aplikasi dulu (backup dari versi lebih baru).');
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
    });
    final issues = await reconcile();
    if (issues.isNotEmpty) {
      await reconcile(fix: true);
    }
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
        await txn.update('wallets', {'balance': 0});
        await setSetting('onboarding_done', 'false', ex: txn);
        await setSetting('pending_plan_id', '', ex: txn);
        await setSetting('last_rollover_at', '0', ex: txn);
      });
}
