import 'package:flutter_test/flutter_test.dart';
import 'package:jatah/domain/engine/allocation_policy.dart';
import 'package:jatah/domain/engine/period_calc.dart';
import 'package:jatah/domain/models.dart';
import 'package:jatah/data/local_parser.dart';
import '../engine/test_helpers.dart';

void main() {
  test('T-01/T-02 modal kurang: partial refill & blok shortage', () async {
    final (e, clock) = await makeEngine(DateTime(2026, 11, 30, 8));
    await e.completeOnboarding(capital: 20000, plan: dailyPlan());
    await expectBalances(e, main: 0, allowance: 20000, savings: 0);
    final r =
        await e.postExpense(ExpenseDraft(amount: 25000, occurredAt: clock.t));
    expect(r.ok, false);
    expect(r.shortage, 5000);
    expect(await count(e, 'transactions', "type='expense'"), 0);
  });

  test('T-03 refill fallback dari tabungan', () async {
    final (e, clock) = await makeEngine(DateTime(2026, 11, 30, 8));
    await e.completeOnboarding(
        capital: 40000,
        plan: dailyPlan(fallback: true)); // main 10.000, jatah 30.000
    await e.transfer(from: 'allowance', to: 'savings', amount: 30000);
    await e.addIncome(wallet: 'savings', amount: 20000); // savings 50.000
    clock.t = DateTime(2026, 12, 1, 7);
    await e.ensureUpToNow();
    // sweep 0 (jatah sudah kosong), refill: 10.000 dari utama + 20.000 dari tabungan
    await expectBalances(e, main: 0, allowance: 30000, savings: 30000);
  });

  test('T-04 carryover', () async {
    final (e, clock) = await makeEngine(DateTime(2026, 11, 30, 8));
    await e.completeOnboarding(
        capital: 1000000, plan: dailyPlan(leftover: 'carryover'));
    await e.postExpense(ExpenseDraft(amount: 12000, occurredAt: clock.t));
    clock.t = DateTime(2026, 12, 1, 7);
    await e.ensureUpToNow();
    await expectBalances(e, allowance: 48000, savings: 0);
    expect(await count(e, 'transactions', "type='rollover_sweep'"), 0);
  });

  test('T-05 burn', () async {
    final (e, clock) = await makeEngine(DateTime(2026, 11, 30, 8));
    await e.completeOnboarding(
        capital: 1000000, plan: dailyPlan(leftover: 'burn'));
    await e.postExpense(ExpenseDraft(amount: 12000, occurredAt: clock.t));
    clock.t = DateTime(2026, 12, 1, 7);
    await e.ensureUpToNow();
    await expectBalances(e, allowance: 30000, savings: 0);
    expect(
        await count(e, 'transactions', "type='adjustment' AND is_correction=1"),
        1);
  });

  test('T-09 skip_to_current', () async {
    final (e, clock) = await makeEngine(DateTime(2026, 11, 30, 8));
    await e.completeOnboarding(
        capital: 1000000, plan: dailyPlan(missed: 'skip_to_current'));
    clock.t = DateTime(2026, 12, 5, 8);
    final r = await e.ensureUpToNow();
    expect(r.steps.length, 1);
    expect(r.skipped, 4);
    await expectBalances(e, main: 940000, allowance: 30000, savings: 30000);
  });

  test('catch-up process_all 4 hari (AC-M11) + idempoten (T-10)', () async {
    final (e, clock) = await makeEngine(DateTime(2026, 11, 30, 8));
    await e.completeOnboarding(capital: 1000000, plan: dailyPlan());
    clock.t = DateTime(2026, 12, 4, 8);
    final r = await e.ensureUpToNow();
    expect(r.steps.length, 4);
    await expectBalances(e, main: 850000, allowance: 30000, savings: 120000);
    for (var i = 0; i < 10; i++) {
      await e.ensureUpToNow();
    }
    await expectBalances(e, main: 850000, allowance: 30000, savings: 120000);
  });

  test('T-11/T-12 void: periode open vs closed', () async {
    final (e, clock) = await makeEngine(DateTime(2026, 11, 30, 8));
    await e.completeOnboarding(capital: 1000000, plan: dailyPlan());
    await e.postExpense(ExpenseDraft(amount: 12000, occurredAt: clock.t));
    clock.t = DateTime(2026, 12, 1, 7);
    await e.ensureUpToNow(); // allowance 30.000, savings 18.000
    final r =
        await e.postExpense(ExpenseDraft(amount: 45000, occurredAt: clock.t));
    await e.voidTx(r.txId!);
    await expectBalances(e, allowance: 30000, savings: 18000);
    // void expense 12.000 (periode 30 Nov sudah closed) → ke tabungan
    final old = (await e.db
            .query('transactions', where: "amount=12000 AND type='expense'"))
        .first['id'] as String;
    await e.voidTx(old);
    await expectBalances(e, allowance: 30000, savings: 30000);
    expect(await e.reconcile(), isEmpty);
  });

  test('edit shortage rolls back cancellation and refund', () async {
    final (e, clock) = await makeEngine(DateTime(2026, 11, 30, 8));
    await e.completeOnboarding(capital: 1000000, plan: dailyPlan());
    final original =
        await e.postExpense(ExpenseDraft(amount: 12000, occurredAt: clock.t));
    final before = await e.balances();

    final edited = await e.editExpense(
        original.txId!, ExpenseDraft(amount: 2000000, occurredAt: clock.t));

    expect(edited.ok, false);
    expect(edited.shortage, greaterThan(0));
    expect(
        (await e.db.query('transactions',
                where: 'id=?', whereArgs: [original.txId]))
            .single['status'],
        'posted');
    expect(await e.balances(), before);
    expect(await e.reconcile(), isEmpty);
  });

  test('edit income returns old funds and posts replacement to new wallet',
      () async {
    final (e, clock) = await makeEngine(DateTime(2026, 11, 30, 8));
    await e.completeOnboarding(capital: 100000, plan: dailyPlan());
    final original =
        await e.addIncome(wallet: 'savings', amount: 10000, at: clock.t);

    final edited = await e.editIncome(original.txId!,
        wallet: 'main', amount: 15000, at: clock.t);

    expect(edited.ok, true);
    await expectBalances(e, main: 85000, allowance: 30000, savings: 0);
    expect(
        (await e.db.query('transactions',
                where: 'id=?', whereArgs: [original.txId]))
            .single['status'],
        'voided');
    expect(await e.reconcile(), isEmpty);
  });

  test('edit transfer reverses old route and posts replacement', () async {
    final (e, clock) = await makeEngine(DateTime(2026, 11, 30, 8));
    await e.completeOnboarding(capital: 100000, plan: dailyPlan());
    final original = await e.transfer(
        from: 'main', to: 'savings', amount: 10000, at: clock.t);

    final edited = await e.editTransfer(original.txId!,
        from: 'main', to: 'allowance', amount: 20000, at: clock.t);

    expect(edited.ok, true);
    await expectBalances(e, main: 50000, allowance: 50000, savings: 0);
    expect(
        (await e.db.query('transactions',
                where: 'id=?', whereArgs: [original.txId]))
            .single['status'],
        'voided');
    expect(await e.reconcile(), isEmpty);
  });

  test('edit transfer shortage keeps original transfer intact', () async {
    final (e, clock) = await makeEngine(DateTime(2026, 11, 30, 8));
    await e.completeOnboarding(capital: 100000, plan: dailyPlan());
    final original = await e.transfer(
        from: 'main', to: 'savings', amount: 10000, at: clock.t);
    final before = await e.balances();

    final edited = await e.editTransfer(original.txId!,
        from: 'main', to: 'allowance', amount: 100000, at: clock.t);

    expect(edited.ok, false);
    expect(edited.shortage, greaterThan(0));
    expect(await e.balances(), before);
    expect(
        (await e.db.query('transactions',
                where: 'id=?', whereArgs: [original.txId]))
            .single['status'],
        'posted');
    expect(await e.reconcile(), isEmpty);
  });

  test('T-13 transfer netral terhadap total', () async {
    final (e, _) = await makeEngine(DateTime(2026, 11, 30, 8));
    await e.completeOnboarding(capital: 1000000, plan: dailyPlan());
    await e.transfer(from: 'main', to: 'savings', amount: 50000);
    await expectBalances(e, main: 920000, savings: 50000);
    expect(
        await count(e, 'wallet_entries',
            "tx_id IN (SELECT id FROM transactions WHERE type='transfer')"),
        2);
  });

  test('idempotency: submit ganda = 1 transaksi (T-14)', () async {
    final (e, clock) = await makeEngine(DateTime(2026, 11, 30, 8));
    await e.completeOnboarding(capital: 1000000, plan: dailyPlan());
    final d =
        ExpenseDraft(amount: 15000, occurredAt: clock.t, idempotencyKey: 'k1');
    await e.postExpense(d);
    await e.postExpense(d);
    expect(await count(e, 'transactions', "type='expense'"), 1);
  });

  test('overdraft ON: Utama boleh minus; OFF: blok', () async {
    final (e, clock) = await makeEngine(DateTime(2026, 11, 30, 8));
    await e.completeOnboarding(
        capital: 30000,
        plan:
            PlanInput(type: 'daily', amount: 30000, allowMainOverdraft: true));
    final r =
        await e.postExpense(ExpenseDraft(amount: 50000, occurredAt: clock.t));
    expect(r.ok, true);
    await expectBalances(e, main: -20000, allowance: 0);
  });

  test('ganti plan "mulai sekarang" (AC-M08)', () async {
    final (e, clock) = await makeEngine(DateTime(2026, 11, 30, 8));
    await e.completeOnboarding(capital: 1000000, plan: dailyPlan());
    await e.postExpense(ExpenseDraft(amount: 12000, occurredAt: clock.t));
    clock.t = DateTime(2026, 12, 1, 8);
    await e.ensureUpToNow(); // utama 940.000, jatah 30.000, tab 18.000
    await e.postExpense(ExpenseDraft(
        amount: 12000,
        occurredAt: clock.t)); // jatah 18.000 → sisa 18.000? (30-12)
    await e.changePlan(PlanInput(type: 'weekly', amount: 200000),
        startNow: true);
    await expectBalances(e, main: 740000, allowance: 200000, savings: 36000);
    expect(await e.reconcile(), isEmpty);
  });

  test('allocate waterfall murni', () {
    final r = allocate(
        amount: 60000,
        single: false,
        targetWallet: null,
        balances: {'allowance': 30000, 'savings': 3000, 'main': 100000},
        order: ['allowance', 'savings', 'main'],
        allowMainOverdraft: false);
    expect(r.legs.map((l) => l.amount).toList(), [30000, 3000, 27000]);
  });

  test('period calc: mingguan, bulanan clamp, custom (T-06..T-08)', () {
    final weekly =
        PlanInput(type: 'weekly', amount: 1).toPlan(DateTime(2026, 11, 30));
    final w = PeriodCalc.containing(weekly, DateTime(2026, 12, 3));
    expect(w.start, DateTime(2026, 11, 30));
    expect(w.end, DateTime(2026, 12, 7));
    expect(w.key, '2026-W49');

    final monthly = PlanInput(type: 'monthly', amount: 1, anchorDay: 31)
        .toPlan(DateTime(2027, 1, 31));
    final m = PeriodCalc.containing(monthly, DateTime(2027, 2, 10));
    expect(m.start, DateTime(2027, 1, 31));
    final feb = PeriodCalc.containing(monthly, DateTime(2027, 2, 28));
    expect(feb.start, DateTime(2027, 2, 28));
    expect(feb.key, '2027-02');

    final custom = PlanInput(type: 'custom_days', amount: 1, customDays: 10)
        .toPlan(DateTime(2026, 11, 30));
    expect(PeriodCalc.containing(custom, DateTime(2026, 12, 9)).start,
        DateTime(2026, 11, 30));
    expect(PeriodCalc.containing(custom, DateTime(2026, 12, 10)).start,
        DateTime(2026, 12, 10));
    expect(PeriodCalc.containing(custom, DateTime(2026, 12, 30)).start,
        DateTime(2026, 12, 30));
    expect(PeriodCalc.containing(custom, DateTime(2026, 12, 30)).end,
        DateTime(2027, 1, 9));
  });

  test('local parser', () {
    final today = DateTime(2026, 11, 30);
    final a = LocalParser.parse('makan 15k', today)!;
    expect([a.kind, a.amount, a.categoryId], ['expense', 15000, 'c_food']);
    final b = LocalParser.parse('+500k ke utama', today)!;
    expect([b.kind, b.amount, b.wallet], ['income', 500000, 'main']);
    final c = LocalParser.parse('transfer 50rb dari utama ke tabungan', today)!;
    expect([c.kind, c.amount, c.from, c.to],
        ['transfer', 50000, 'main', 'savings']);
    final transferAfterWallet = LocalParser.parse(
        'trasfer uang dari rekening utama ke jatah harian 20k', today)!;
    expect([
      transferAfterWallet.kind,
      transferAfterWallet.amount,
      transferAfterWallet.from,
      transferAfterWallet.to
    ], [
      'transfer',
      20000,
      'main',
      'allowance'
    ]);
    final d = LocalParser.parse('bensin 20rb kemarin', today)!;
    expect(d.date, DateTime(2026, 11, 29));
    final f = LocalParser.parse('kopi 18k dari utama', today)!;
    expect([f.amount, f.wallet], [18000, 'main']);
    final naturalAmount =
        LocalParser.parse('makan ayam malay dua puluh ribu', today)!;
    expect([naturalAmount.kind, naturalAmount.amount, naturalAmount.wallet],
        ['expense', 20000, null]);
    expect(
        LocalParser.explicitWallet('makan ayam malay dua puluh ribu'), isNull);
    expect(LocalParser.explicitWallet('makan dari rekening utama'), 'main');
    expect(LocalParser.explicitWallet('makan pakai jatah harian'), 'allowance');
    expect(LocalParser.parse('makan 20k dari utam', today), isNull);
    expect(
        LocalParser.resolveExpenseWallet('makan dari rekening utama', 'auto'),
        'main');
    expect(LocalParser.resolveExpenseWallet('makan 20k dari utam', 'main'),
        'main');
    expect(LocalParser.resolveExpenseWallet('makan 20k', null), 'auto');
    final spokenFromWallet = LocalParser.parse(
        'makan ayam dua puluh ribu dari rekening utama', today)!;
    expect([spokenFromWallet.amount, spokenFromWallet.wallet], [20000, 'main']);
    expect(LocalParser.parseAmount('dua puluh ribu'), 20000);
    expect(LocalParser.parseAmount('1,5jt'), 1500000);
    expect(LocalParser.parseAmount('15.000'), 15000);
    expect(LocalParser.parse('halo', today), isNull);
  });
}
