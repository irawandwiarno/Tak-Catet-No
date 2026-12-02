import 'package:jatah/core/utils/date_util.dart';
import 'package:jatah/domain/engine/period_calc.dart';
import 'package:jatah/domain/models.dart';

class Runway {
  Runway({
    required this.fullPeriods,
    required this.remainder,
    required this.fundedUntil,
    required this.days,
  });

  /// Jumlah periode penuh yang bisa diisi dari saldo Utama.
  final int fullPeriods;

  /// Sisa Utama setelah mengisi [fullPeriods] periode (tidak cukup 1 periode).
  final int remainder;

  /// Tanggal terakhir (inklusif) yang masih terdanai Jatah.
  final DateTime fundedUntil;

  /// Jumlah hari dari hari ini s/d [fundedUntil] (inklusif).
  final int days;
}

/// Murni Dart: berapa lama Utama bisa mengisi jatah tiap awal periode.
/// Periode berjalan sudah terdanai oleh saldo Jatah; Utama mendanai periode berikutnya.
class RunwayCalc {
  static Runway compute(BudgetPlan plan, DateTime today, int mainBalance) {
    final t = dOnly(today);
    var spec = PeriodCalc.containing(plan, t);
    final n = plan.amount <= 0
        ? 0
        : (mainBalance <= 0 ? 0 : mainBalance ~/ plan.amount);
    final remainder =
        plan.amount <= 0 ? mainBalance : mainBalance - n * plan.amount;
    DateTime endExclusive;
    if (n > 3660) {
      endExclusive = addDays(spec.end, n * plan.approxDays);
    } else {
      for (var i = 0; i < n; i++) {
        spec = PeriodCalc.next(plan, spec);
      }
      endExclusive = spec.end;
    }
    final until = addDays(endExclusive, -1);
    return Runway(
      fullPeriods: n,
      remainder: remainder,
      fundedUntil: until,
      days: diffDays(until, t) + 1,
    );
  }
}
