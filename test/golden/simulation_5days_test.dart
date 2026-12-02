import 'package:flutter_test/flutter_test.dart';
import 'package:jatah/domain/models.dart';
import '../engine/test_helpers.dart';

/// PRD §19.1 — simulasi 5 hari, angka eksak.
void main() {
  test('golden: simulasi 5 hari', () async {
    final (e, clock) = await makeEngine(DateTime(2026, 11, 30, 8));

    // 30 Nov: onboarding
    await e.completeOnboarding(capital: 1000000, plan: dailyPlan());
    await expectBalances(e, main: 970000, allowance: 30000, savings: 0);
    expect(await count(e, 'transactions'), 2);
    expect(await count(e, 'wallet_entries'), 3); // AC-M01

    clock.t = DateTime(2026, 11, 30, 12);
    await e.postExpense(ExpenseDraft(amount: 12000, categoryId: 'c_food', occurredAt: clock.t));
    await expectBalances(e, main: 970000, allowance: 18000, savings: 0);

    // 1 Des
    clock.t = DateTime(2026, 12, 1, 7);
    final r1 = await e.ensureUpToNow();
    expect(r1.steps.length, 1);
    await expectBalances(e, main: 940000, allowance: 30000, savings: 18000);
    expect(await count(e, 'transactions', "type IN ('rollover_sweep','rollover_refill') AND local_date='2026-12-01'"), 2);

    clock.t = DateTime(2026, 12, 1, 12);
    final p45 = await e.postExpense(ExpenseDraft(amount: 45000, categoryId: 'c_food', occurredAt: clock.t));
    expect(p45.legs.map((l) => '${l.role}:${l.amount}').toList(), ['primary:30000', 'overflow_savings:15000']);
    await expectBalances(e, main: 940000, allowance: 0, savings: 3000);

    // 2 Des: sweep 0 → tidak ada tx sweep (BR-16)
    clock.t = DateTime(2026, 12, 2, 7);
    await e.ensureUpToNow();
    await expectBalances(e, main: 910000, allowance: 30000, savings: 3000);
    expect(await count(e, 'transactions', "type='rollover_sweep'"), 1);

    clock.t = DateTime(2026, 12, 2, 12);
    final p60 = await e.postExpense(ExpenseDraft(amount: 60000, categoryId: 'c_food', occurredAt: clock.t));
    expect(p60.legs.length, 3);
    await expectBalances(e, main: 883000, allowance: 0, savings: 0);

    // 3 Des: hari hemat
    clock.t = DateTime(2026, 12, 3, 7);
    await e.ensureUpToNow();
    await expectBalances(e, main: 853000, allowance: 30000, savings: 0);

    // 4 Des
    clock.t = DateTime(2026, 12, 4, 7);
    await e.ensureUpToNow();
    await expectBalances(e, main: 823000, allowance: 30000, savings: 30000);

    clock.t = DateTime(2026, 12, 4, 10);
    await e.postExpense(ExpenseDraft(
        amount: 200000, categoryId: 'c_home', note: 'Bayar kos', mode: 'single', walletCode: 'main', occurredAt: clock.t));
    await expectBalances(e, main: 623000, allowance: 30000, savings: 30000);

    await e.postExpense(ExpenseDraft(amount: 8000, categoryId: 'c_food', occurredAt: clock.t));
    await expectBalances(e, main: 623000, allowance: 22000, savings: 30000);

    // verifikasi akhir
    final b = await e.balances();
    expect(b.values.fold(0, (a, v) => a + v), 675000);
    expect(await count(e, 'transactions'), 13);
    expect(await count(e, 'wallet_entries'), 23);
    expect(await e.reconcile(), isEmpty);

    // AC-M05: kurang dari Utama tidak menyentuh Jatah; agregat periode
    final plan = (await e.activePlan())!;
    final p = (await e.openPeriod(plan.id))!;
    expect(p.spentTotal, 208000); // hari ini: 200.000 + 8.000
    // hari jebol & total overflow
    final overflowDays = await count(e, 'transactions', "type='expense' AND id IN (SELECT tx_id FROM wallet_entries WHERE role LIKE 'overflow%')");
    expect(overflowDays, 2);
  });
}
