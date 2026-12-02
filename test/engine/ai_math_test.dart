import 'package:flutter_test/flutter_test.dart';
import 'package:jatah/core/utils/calc.dart';
import 'package:jatah/domain/engine/runway_calc.dart';
import 'package:jatah/domain/models.dart';

BudgetPlan plan(String type, int amount, {int? anchorDay, int? customDays}) =>
    BudgetPlan(
        id: 'p',
        version: 1,
        type: type,
        amount: amount,
        anchorDay: anchorDay,
        customDays: customDays,
        anchorDate: DateTime(2026, 1, 1),
        startAt: 0);

void main() {
  group('Calc', () {
    test('operator precedence & parentheses', () {
      expect(Calc.eval('1500000 / 50000'), 30);
      expect(Calc.eval('(1500000 + 45000) / 30000'), closeTo(51.5, 1e-9));
      expect(Calc.eval('2 + 3 * 4'), 14);
      expect(Calc.eval('-5 + 10'), 5);
      expect(Calc.eval('100 x 3'), 300);
    });
    test('invalid input returns null', () {
      expect(Calc.eval('1/0'), isNull);
      expect(Calc.eval('2 +'), isNull);
      expect(Calc.eval('abc'), isNull);
      expect(Calc.eval('(1+2'), isNull);
    });
  });

  group('RunwayCalc', () {
    test('daily: Utama 1.5jt / 50rb = 30 periode setelah hari ini', () {
      final r = RunwayCalc.compute(
          plan('daily', 50000), DateTime(2026, 12, 2), 1500000);
      expect(r.fullPeriods, 30);
      expect(r.remainder, 0);
      expect(r.fundedUntil, DateTime(2027, 1, 1));
      expect(r.days, 31); // hari ini (dari Jatah) + 30 hari dari Utama
    });
    test('weekly: sisa minggu berjalan + n minggu', () {
      // 2026-12-02 = Rabu; minggu mulai Senin 2026-11-30 s/d 2026-12-06.
      final r = RunwayCalc.compute(
          plan('weekly', 350000), DateTime(2026, 12, 2), 800000);
      expect(r.fullPeriods, 2);
      expect(r.remainder, 100000);
      expect(r.fundedUntil, DateTime(2026, 12, 20));
      expect(r.days, 19);
    });
    test('monthly mengikuti tanggal kalender', () {
      final r = RunwayCalc.compute(plan('monthly', 3000000, anchorDay: 1),
          DateTime(2026, 12, 2), 6500000);
      expect(r.fullPeriods, 2);
      expect(r.fundedUntil, DateTime(2027, 2, 28));
    });
    test('computeAll: Harian 30rb + Mingguan 200rb dari Utama 500rb', () {
      // Rabu 2 Des. Isi berikutnya: Harian tiap hari mulai 3 Des,
      // Mingguan Senin 7 Des. 3–6 Des: 4×30rb → 380rb; 7 Des: 30rb + 200rb
      // → 150rb; 8–12 Des: 5×30rb → 0; 13 Des tidak cukup.
      final r = RunwayCalc.computeAll(
          [plan('daily', 30000), plan('weekly', 200000)],
          DateTime(2026, 12, 2),
          500000);
      expect(r.refills, 11);
      expect(r.remainder, 0);
      expect(r.fundedUntil, DateTime(2026, 12, 12));
      expect(r.days, 11);
      expect(r.capped, isFalse);
    });

    test('computeAll: satu jatah = compute biasa', () {
      final one = RunwayCalc.computeAll(
          [plan('daily', 50000)], DateTime(2026, 12, 2), 1500000);
      final single = RunwayCalc.compute(
          plan('daily', 50000), DateTime(2026, 12, 2), 1500000);
      expect(one.fundedUntil, single.fundedUntil);
      expect(one.days, single.days);
    });

    test('Utama kosong: hanya periode berjalan', () {
      final r =
          RunwayCalc.compute(plan('daily', 50000), DateTime(2026, 12, 2), 0);
      expect(r.fullPeriods, 0);
      expect(r.days, 1);
    });
  });
}
