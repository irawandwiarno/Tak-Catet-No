import 'dart:math' as math;
import 'package:jatah/domain/models.dart';

class AllocationResult {
  AllocationResult.ok(this.legs) : shortage = 0;
  AllocationResult.shortage(this.shortage) : legs = const [];
  final List<Leg> legs;
  final int shortage;
  bool get isShortage => shortage > 0;
  int amountOf(String code) =>
      legs.where((l) => l.walletCode == code).fold(0, (a, l) => a + l.amount);
}

String _roleFor(String code) => isPocket(code)
    ? 'primary'
    : (code == 'savings' ? 'overflow_savings' : 'overflow_main');

/// Waterfall BR-19..BR-21. Dipakai engine DAN preview UI (single source of truth).
AllocationResult allocate({
  required int amount,
  required bool single,
  required String? targetWallet,
  required Map<String, int> balances,
  required List<String> order,
  required bool allowMainOverdraft,

  /// Skema "Tabungan boleh minus": setelah jatah habis, Tabungan menanggung
  /// SISA pengeluaran (saldo bisa negatif) dan Utama tidak disentuh. Hanya
  /// berlaku untuk mode auto; pilihan dompet manual (single) tetap ketat.
  bool savingsAbsorbs = false,
}) {
  if (single) {
    final bal = balances[targetWallet] ?? 0;
    final canOver = targetWallet == 'main' && allowMainOverdraft;
    if (amount > bal && !canOver)
      return AllocationResult.shortage(amount - math.max(0, bal));
    return AllocationResult.ok([Leg(targetWallet!, amount, 'primary', 0)]);
  }
  var rest = amount;
  final legs = <Leg>[];
  var seq = 0;
  for (final code in order) {
    if (rest <= 0) break;
    if (savingsAbsorbs && code == 'main') continue;
    if (savingsAbsorbs && code == 'savings') {
      legs.add(Leg(code, rest, _roleFor(code), seq++));
      rest = 0;
      break;
    }
    final take = math.min(rest, math.max(0, balances[code] ?? 0));
    if (take > 0) {
      legs.add(Leg(code, take, _roleFor(code), seq++));
      rest -= take;
    }
  }
  if (rest > 0) {
    if (!allowMainOverdraft) return AllocationResult.shortage(rest);
    final i = legs.indexWhere((l) => l.walletCode == 'main');
    if (i >= 0) {
      final l = legs[i];
      legs[i] = Leg('main', l.amount + rest, l.role, l.seq);
    } else {
      legs.add(Leg('main', rest, 'overflow_main', seq));
    }
  }
  return AllocationResult.ok(legs);
}
