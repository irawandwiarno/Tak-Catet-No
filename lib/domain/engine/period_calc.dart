import 'dart:math' as math;
import 'package:jatah/core/utils/date_util.dart';
import 'package:jatah/domain/models.dart';

class PeriodSpec {
  PeriodSpec(this.key, this.start, this.end);
  final String key;
  final DateTime start;
  final DateTime end; // exclusive
  PeriodSpec withStart(DateTime s) => PeriodSpec(key, s, end);
}

/// Murni Dart: hitung periode berdasarkan plan (BR-07..BR-10).
class PeriodCalc {
  static PeriodSpec containing(BudgetPlan plan, DateTime day) {
    final d = dOnly(day);
    switch (plan.type) {
      case 'weekly':
        final back = (d.weekday - plan.weekStartDay + 7) % 7;
        final s = addDays(d, -back);
        return PeriodSpec(_weekKey(s), s, addDays(s, 7));
      case 'monthly':
        final a = plan.anchorDay ?? 1;
        DateTime startOf(int y, int m) {
          final n = DateTime(y, m, 1);
          return DateTime(
              n.year, n.month, math.min(a, daysInMonth(n.year, n.month)));
        }

        var s = startOf(d.year, d.month);
        if (d.isBefore(s)) s = startOf(d.year, d.month - 1);
        final e = startOf(s.year, s.month + 1);
        return PeriodSpec('${s.year}-${two(s.month)}', s, e);
      case 'custom_days':
        final n = plan.customDays ?? 7;
        final diff = diffDays(d, plan.anchorDate);
        final idx = diff >= 0 ? diff ~/ n : -((-diff + n - 1) ~/ n);
        final s = addDays(plan.anchorDate, idx * n);
        return PeriodSpec('C$n-${ymd(plan.anchorDate)}#$idx', s, addDays(s, n));
      default:
        return PeriodSpec(ymd(d), d, addDays(d, 1));
    }
  }

  static PeriodSpec next(BudgetPlan plan, PeriodSpec cur) =>
      containing(plan, cur.end);

  static String _weekKey(DateTime start) {
    final thursday = addDays(start, 4 - start.weekday);
    final doy = diffDays(thursday, DateTime(thursday.year, 1, 1)) + 1;
    return '${thursday.year}-W${two(((doy - 1) ~/ 7) + 1)}';
  }
}
