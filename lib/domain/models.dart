import 'package:jatah/core/utils/date_util.dart';

/// Kode dompet jatah: 'allowance' (jatah pertama) atau 'allowance_<n>'.
bool isPocket(String? code) =>
    code == 'allowance' || (code?.startsWith('allowance_') ?? false);

class PlanInput {
  PlanInput({
    required this.type,
    required this.amount,
    this.name,
    this.customDays,
    this.anchorDate,
    this.anchorDay,
    this.weekStartDay = 1,
    this.boundaryHour = 0,
    this.leftoverPolicy = 'to_savings',
    this.refillFallbackSavings = false,
    this.allowMainOverdraft = false,
    this.missedPolicy = 'process_all',
    this.countDirectExpense = true,
  });
  final String type; // daily|weekly|monthly|custom_days
  final int amount;

  /// Nama jatah (mis. "Makan harian"); null = label tipe.
  final String? name;
  final int? customDays;
  final DateTime? anchorDate;
  final int? anchorDay;
  final int weekStartDay;
  final int boundaryHour;
  final String leftoverPolicy;
  final bool refillFallbackSavings;
  final bool allowMainOverdraft;
  final String missedPolicy;
  final bool countDirectExpense;

  BudgetPlan toPlan(DateTime anchor,
          {String id = 'preview',
          int version = 1,
          String walletCode = 'allowance'}) =>
      BudgetPlan(
        id: id,
        version: version,
        walletCode: walletCode,
        name: name,
        type: type,
        amount: amount,
        customDays: customDays,
        anchorDate: anchor,
        anchorDay: anchorDay ?? anchor.day,
        weekStartDay: weekStartDay,
        boundaryHour: boundaryHour,
        leftoverPolicy: leftoverPolicy,
        overflowOrder: const ['allowance', 'savings', 'main'],
        refillFallbackSavings: refillFallbackSavings,
        allowMainOverdraft: allowMainOverdraft,
        missedPolicy: missedPolicy,
        countDirectExpense: countDirectExpense,
        startAt: 0,
      );
}

class BudgetPlan {
  BudgetPlan({
    required this.id,
    required this.version,
    this.walletCode = 'allowance',
    this.name,
    required this.type,
    required this.amount,
    this.customDays,
    required this.anchorDate,
    this.anchorDay,
    this.weekStartDay = 1,
    this.boundaryHour = 0,
    this.leftoverPolicy = 'to_savings',
    this.overflowOrder = const ['allowance', 'savings', 'main'],
    this.refillFallbackSavings = false,
    this.allowMainOverdraft = false,
    this.missedPolicy = 'process_all',
    this.countDirectExpense = true,
    required this.startAt,
  });

  final String id;
  final int version;

  /// Dompet jatah yang diisi plan ini.
  final String walletCode;
  final String? name;
  final String type;
  final int amount;
  final int? customDays;
  final DateTime anchorDate;
  final int? anchorDay;
  final int weekStartDay;
  final int boundaryHour;
  final String leftoverPolicy;
  final List<String> overflowOrder;
  final bool refillFallbackSavings;
  final bool allowMainOverdraft;
  final String missedPolicy;
  final bool countDirectExpense;
  final int startAt;

  factory BudgetPlan.fromMap(Map<String, Object?> m) => BudgetPlan(
        id: m['id'] as String,
        version: m['version'] as int,
        walletCode: (m['wallet_code'] as String?) ?? 'allowance',
        name: m['name'] as String?,
        type: m['type'] as String,
        amount: m['amount'] as int,
        customDays: m['custom_days'] as int?,
        anchorDate: parseYmd(m['anchor_date'] as String),
        anchorDay: m['anchor_day'] as int?,
        weekStartDay: (m['week_start_day'] as int?) ?? 1,
        boundaryHour: m['day_boundary_hour'] as int,
        leftoverPolicy: m['leftover_policy'] as String,
        overflowOrder: (m['overflow_order'] as String).split(','),
        refillFallbackSavings: (m['refill_fallback_savings'] as int) == 1,
        allowMainOverdraft: (m['allow_main_overdraft'] as int) == 1,
        missedPolicy: m['missed_period_policy'] as String,
        countDirectExpense: (m['count_direct_expense'] as int) == 1,
        startAt: m['start_at'] as int,
      );

  /// Urutan dana untuk pengeluaran auto: jatah ini → Tabungan → Utama.
  /// ('allowance' di overflow_order = "jatah milik plan ini".)
  List<String> get fundingOrder => [
        for (final c in overflowOrder) c == 'allowance' ? walletCode : c,
      ];

  /// Urutan dana untuk pengeluaran bertanggal [eff] (tanggal efektif).
  /// Bila [eff] jatuh di periode yang sudah ditutup (sebelum [openStart]),
  /// sisa jatah periode itu sudah disapu ke Tabungan / hangus → jatah yang
  /// berjalan tidak ikut dibebani (mulai dari Tabungan). Kecuali kebijakan
  /// sisa 'carryover': sisanya memang masih ada di jatah.
  List<String> fundingOrderOn(DateTime eff, DateTime? openStart) =>
      openStart != null &&
              eff.isBefore(openStart) &&
              leftoverPolicy != 'carryover'
          ? [for (final w in fundingOrder) if (w != walletCode) w]
          : fundingOrder;

  /// Nama tampilan: nama kustom, atau label tipe tanpa awalan "Jatah ".
  String get displayName {
    final n = name?.trim() ?? '';
    return n.isNotEmpty ? n : label.replaceFirst('Jatah ', '');
  }

  String get label {
    switch (type) {
      case 'weekly':
        return 'Jatah Mingguan';
      case 'monthly':
        return 'Jatah Bulanan';
      case 'custom_days':
        return 'Jatah per ${customDays ?? 0} Hari';
      default:
        return 'Jatah Harian';
    }
  }

  /// Hari ekuivalen untuk garis budget harian (statistik).
  int get approxDays {
    switch (type) {
      case 'weekly':
        return 7;
      case 'monthly':
        return 30;
      case 'custom_days':
        return customDays ?? 1;
      default:
        return 1;
    }
  }
}

class Period {
  Period({
    required this.id,
    required this.planId,
    required this.idx,
    required this.key,
    required this.startDate,
    required this.endDate,
    required this.budgetAmount,
    required this.refilledAmount,
    required this.topupAmount,
    required this.spentTotal,
    required this.spentFromAllowance,
    required this.coveredFromSavings,
    required this.coveredFromMain,
    required this.sweptAmount,
    required this.status,
  });

  final String id;
  final String planId;
  final int idx;
  final String key;
  final DateTime startDate;
  final DateTime endDate; // exclusive
  final int budgetAmount;
  final int refilledAmount;
  final int topupAmount;
  final int spentTotal;
  final int spentFromAllowance;
  final int coveredFromSavings;
  final int coveredFromMain;
  final int sweptAmount;
  final String status;

  bool get hasOverflow => coveredFromSavings + coveredFromMain > 0;

  factory Period.fromMap(Map<String, Object?> m) => Period(
        id: m['id'] as String,
        planId: m['plan_id'] as String,
        idx: m['idx'] as int,
        key: m['key'] as String,
        startDate: parseYmd(m['local_start_date'] as String),
        endDate: parseYmd(m['local_end_date'] as String),
        budgetAmount: m['budget_amount'] as int,
        refilledAmount: m['refilled_amount'] as int,
        topupAmount: m['topup_amount'] as int,
        spentTotal: m['spent_total'] as int,
        spentFromAllowance: m['spent_from_allowance'] as int,
        coveredFromSavings: m['covered_from_savings'] as int,
        coveredFromMain: m['covered_from_main'] as int,
        sweptAmount: m['swept_amount'] as int,
        status: m['status'] as String,
      );
}

class ExpenseDraft {
  ExpenseDraft({
    required this.amount,
    this.categoryId,
    this.note,
    this.mode = 'auto', // auto | single
    this.walletCode,
    this.pocket,
    required this.occurredAt,
    this.source = 'manual',
    this.idempotencyKey,
    this.reversesTxId,
  });
  final int amount;
  final String? categoryId;
  final String? note;
  final String mode;
  final String? walletCode;

  /// Jatah yang dibebani. Null → default kategori → jatah pertama.
  /// Mode single ke dompet jatah juga menentukan jatahnya.
  final String? pocket;
  final DateTime occurredAt;
  final String source;
  final String? idempotencyKey;
  final String? reversesTxId;
}

class Leg {
  const Leg(this.walletCode, this.amount, this.role, this.seq);
  final String walletCode;
  final int amount;
  final String role;
  final int seq;
}

class RolloverStep {
  RolloverStep({
    required this.closed,
    required this.swept,
    required this.opened,
    required this.refilled,
    required this.shortfall,
  });
  final Period closed;
  final int swept;
  final Period opened;
  final int refilled;
  final int shortfall;
}

class RolloverReport {
  final List<RolloverStep> steps = [];
  int skipped = 0;
  bool blocked = false;
  bool get isEmpty => steps.isEmpty && skipped == 0;
  int get totalSwept => steps.fold(0, (a, s) => a + s.swept);
  int get totalRefilled => steps.fold(0, (a, s) => a + s.refilled);
}

class PostResult {
  PostResult.ok(this.txId, {this.legs = const [], this.rollover})
      : shortage = 0;
  PostResult.shortage(this.shortage)
      : txId = null,
        legs = const [],
        rollover = null;
  final String? txId;
  final int shortage;
  final List<Leg> legs;
  final RolloverReport? rollover;
  bool get ok => shortage == 0 && txId != null;
}

class EngineException implements Exception {
  EngineException(this.message);
  final String message;
  @override
  String toString() => message;
}
