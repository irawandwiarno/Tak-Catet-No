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

/// Hasil estimasi untuk beberapa jatah sekaligus.
class MultiRunway {
  MultiRunway(
      {required this.refills,
      required this.fundedUntil,
      required this.days,
      required this.remainder,
      required this.capped});

  /// Jumlah pengisian (semua jatah) yang masih bisa dibayar Utama.
  final int refills;

  /// Tanggal terakhir (inklusif) semua jatah masih terisi penuh.
  final DateTime fundedUntil;

  /// Hari dari hari ini s/d [fundedUntil] (inklusif).
  final int days;

  /// Sisa Utama yang tidak cukup untuk pengisian berikutnya.
  final int remainder;

  /// true bila simulasi dihentikan karena terlalu panjang (> ~10 tahun).
  final bool capped;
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

  /// Beberapa jatah sekaligus: simulasikan pengisian berikutnya dari semua
  /// jatah urut tanggal, kurangi Utama, berhenti saat Utama tidak cukup untuk
  /// mengisi penuh. Periode berjalan dianggap sudah terdanai.
  static MultiRunway computeAll(
      List<BudgetPlan> plans, DateTime today, int mainBalance) {
    final t = dOnly(today);
    final specs = {for (final p in plans) p: PeriodCalc.containing(p, t)};
    var bal = mainBalance < 0 ? 0 : mainBalance;
    var refills = 0;
    DateTime? fail;
    const maxSteps = 5000;
    final horizon = addDays(t, 3660);
    var capped = false;
    while (plans.isNotEmpty) {
      // Pengisian paling awal di antara semua jatah.
      BudgetPlan? next;
      for (final p in plans) {
        if (next == null || specs[p]!.end.isBefore(specs[next]!.end)) next = p;
      }
      final at = specs[next!]!.end;
      if (refills >= maxSteps || at.isAfter(horizon)) {
        capped = true;
        fail = at;
        break;
      }
      if (next.amount > bal) {
        fail = at;
        break;
      }
      bal -= next.amount;
      refills++;
      specs[next] = PeriodCalc.next(next, specs[next]!);
    }
    final until = addDays(fail ?? t, -1);
    return MultiRunway(
      refills: refills,
      fundedUntil: until.isBefore(t) ? t : until,
      days: until.isBefore(t) ? 1 : diffDays(until, t) + 1,
      remainder: bal,
      capped: capped,
    );
  }
}
