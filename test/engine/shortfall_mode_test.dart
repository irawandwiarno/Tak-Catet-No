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
}
