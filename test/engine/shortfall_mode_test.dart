import 'package:flutter_test/flutter_test.dart';
import 'package:jatah/domain/engine/allocation_policy.dart';
import 'package:jatah/domain/engine/jatah_engine.dart';
import 'package:jatah/domain/models.dart';
import 'test_helpers.dart';

void main() {
  test('allocate: Tabungan menanggung sisa (minus), Utama tidak disentuh', () {
    final r = allocate(
        amount: 130,
        single: false,
        targetWallet: null,
        balances: {'allowance': 100, 'savings': 10, 'main': 1000},
        order: ['allowance', 'savings', 'main'],
        allowMainOverdraft: false,
        savingsAbsorbs: true);
    expect(r.legs.map((l) => (l.walletCode, l.amount)).toList(),
        [('allowance', 100), ('savings', 30)]);
    // Bawaan: Tabungan habis dulu, sisanya dari Utama.
    final d = allocate(
        amount: 130,
        single: false,
        targetWallet: null,
        balances: {'allowance': 100, 'savings': 10, 'main': 1000},
        order: ['allowance', 'savings', 'main'],
        allowMainOverdraft: false);
    expect(d.legs.map((l) => (l.walletCode, l.amount)).toList(),
        [('allowance', 100), ('savings', 10), ('main', 20)]);
  });

  test('Engine: default ambil dari Utama; mode savings_minus → Tabungan minus',
      () async {
    final (e, clock) = await makeEngine(DateTime(2026, 11, 30, 8));
    await e.completeOnboarding(capital: 1000000, plan: dailyPlan());
    final b0 = await e.balances();
    final jatah = b0['allowance']!;

    // Bawaan: jatah habis, Tabungan 0 → sisa dari Utama.
    var res = await e
        .postExpense(ExpenseDraft(amount: jatah + 5000, occurredAt: clock.t));
    expect(res.ok, isTrue);
    var b = await e.balances();
    expect(b['allowance'], 0);
    expect(b['savings'], b0['savings']);
    expect(b['main'], b0['main']! - 5000);

    // Tabungan minus: Utama tidak berubah, Tabungan negatif.
    await e.setSetting(
        JatahEngine.shortfallKey, JatahEngine.shortfallSavingsMinus);
    res = await e.postExpense(ExpenseDraft(amount: 7000, occurredAt: clock.t));
    expect(res.ok, isTrue);
    final b2 = await e.balances();
    expect(b2['main'], b['main'], reason: 'Utama tidak disentuh');
    expect(b2['savings'], b['savings']! - 7000);
    expect(b2['savings']!, lessThan(0));

    // Pilihan dompet manual tetap ketat (Tabungan negatif tidak boleh dipilih).
    final strict = await e.postExpense(ExpenseDraft(
        amount: 1000,
        mode: 'single',
        walletCode: 'savings',
        occurredAt: clock.t));
    expect(strict.ok, isFalse);
  });

  test(
      'Rollover tetap jalan saat Tabungan minus: sisa jatah masuk ke Tabungan '
      'yang masih negatif, lalu jatah diisi ulang dari Utama', () async {
    final (e, clock) = await makeEngine(DateTime(2026, 11, 30, 8));
    await e.completeOnboarding(capital: 1000000, plan: dailyPlan());
    await e.setSetting(
        JatahEngine.shortfallKey, JatahEngine.shortfallSavingsMinus);

    // Hari 1: jatah 30k habis + Tabungan minus 10k.
    var res =
        await e.postExpense(ExpenseDraft(amount: 40000, occurredAt: clock.t));
    expect(res.ok, isTrue);
    expect((await e.balances())['savings'], -10000);

    // Hari 2: jatah diisi lagi, belanja 27k → sisa 3k.
    clock.t = DateTime(2026, 12, 1, 8);
    await e.ensureUpToNow();
    res = await e.postExpense(ExpenseDraft(amount: 27000, occurredAt: clock.t));
    expect(res.ok, isTrue);
    final mainBefore = (await e.balances())['main']!;

    // Hari 3: sisa 3k masuk Tabungan (-10k → -7k), jatah diisi 30k dari Utama.
    clock.t = DateTime(2026, 12, 2, 8);
    final rep = await e.ensureUpToNow();
    expect(rep.steps, isNotEmpty);
    await expectBalances(e,
        savings: -7000, allowance: 30000, main: mainBefore - 30000);
  });

  test('Pemasukan ke Utama yang overdraft tidak ditolak', () async {
    final (e, clock) = await makeEngine(DateTime(2026, 11, 30, 8));
    await e.completeOnboarding(capital: 30000, plan: dailyPlan());
    await e.db.update('budget_plans', {'allow_main_overdraft': 1});
    final res =
        await e.postExpense(ExpenseDraft(amount: 50000, occurredAt: clock.t));
    expect(res.ok, isTrue);
    final main0 = (await e.balances())['main']!;
    expect(main0, lessThan(0));
    await e.addIncome(wallet: 'main', amount: 5000);
    expect((await e.balances())['main'], main0 + 5000);
  });

  group('Pengeluaran bertanggal mundur (lupa catat kemarin)', () {
    test('Periode kemarin sudah ditutup → potong Tabungan, jatah hari ini utuh',
        () async {
      final (e, clock) = await makeEngine(DateTime(2026, 11, 30, 8));
      await e.completeOnboarding(capital: 1000000, plan: dailyPlan());
      // Hari 1 tidak belanja → sisa 30k disapu ke Tabungan malamnya.
      clock.t = DateTime(2026, 12, 1, 8);
      await e.ensureUpToNow();
      final b0 = await e.balances();
      expect(b0['savings'], 30000);
      expect(b0['allowance'], 30000);

      final res = await e.postExpense(ExpenseDraft(
          amount: 12000, occurredAt: DateTime(2026, 11, 30, 19)));
      expect(res.ok, isTrue);
      expect(res.legs.map((l) => l.walletCode).toList(), ['savings']);
      await expectBalances(e,
          allowance: 30000, savings: 18000, main: b0['main']);
    });

    test('Tabungan kurang → sisanya dari Utama, jatah hari ini tetap utuh',
        () async {
      final (e, clock) = await makeEngine(DateTime(2026, 11, 30, 8));
      await e.completeOnboarding(capital: 1000000, plan: dailyPlan());
      clock.t = DateTime(2026, 12, 1, 8);
      await e.ensureUpToNow();
      final b0 = await e.balances();
      final res = await e.postExpense(ExpenseDraft(
          amount: 50000, occurredAt: DateTime(2026, 11, 30, 19)));
      expect(res.ok, isTrue);
      await expectBalances(e,
          allowance: 30000, savings: 0, main: b0['main']! - 20000);
    });

    test('Kebijakan sisa "carryover" → jatah tetap dipakai dulu', () async {
      final (e, clock) = await makeEngine(DateTime(2026, 11, 30, 8));
      await e.completeOnboarding(
          capital: 1000000, plan: dailyPlan(leftover: 'carryover'));
      clock.t = DateTime(2026, 12, 1, 8);
      await e.ensureUpToNow();
      final res = await e.postExpense(ExpenseDraft(
          amount: 12000, occurredAt: DateTime(2026, 11, 30, 19)));
      expect(res.ok, isTrue);
      expect(res.legs.first.walletCode, 'allowance');
    });

    test('Masih periode yang sama (hari ini) → jatah dipakai dulu', () async {
      final (e, clock) = await makeEngine(DateTime(2026, 11, 30, 8));
      await e.completeOnboarding(capital: 1000000, plan: dailyPlan());
      final res = await e.postExpense(ExpenseDraft(
          amount: 12000, occurredAt: DateTime(2026, 11, 30, 7, 30)));
      expect(res.ok, isTrue);
      expect(res.legs.first.walletCode, 'allowance');
    });
  });
}
