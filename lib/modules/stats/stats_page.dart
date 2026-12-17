import 'dart:math' as math;
import 'package:jatah/app/imports.dart';
import 'package:jatah/app/app.dart';
import 'package:jatah/modules/history/history_page.dart';

class StatsController extends GetxController {
  final core = Get.find<CoreController>();
  final mode = 'period'.obs; // period | month | 30d
  final loading = true.obs;
  final total = 0.obs;
  final prevTotal = 0.obs;
  final days = 1.obs;
  final overflowDayCount = 0.obs;
  final cats = <DbRow>[].obs;
  final daily = <String, int>{}.obs;
  final monthDaily = <String, int>{}.obs;
  final monthOverflow = <String>{}.obs;
  final rangeFrom = Rx<DateTime>(DateTime.now());
  final rangeTo = Rx<DateTime>(DateTime.now());
  final calMonth =
      Rx<DateTime>(DateTime(DateTime.now().year, DateTime.now().month, 1));

  /// Hari pertama pencatatan (periode jatah paling awal). Hari sebelum ini
  /// tidak diberi penanda "aman" di kalender.
  final trackStart = Rxn<DateTime>();

  @override
  void onInit() {
    super.onInit();
    ever(mode, (_) => load());
    load();
  }

  Future<void> load() async {
    loading.value = true;
    final plan = core.plan.value;
    final today = effectiveDate(DateTime.now(), plan?.boundaryHour ?? 0);
    DateTime a, b;
    if (mode.value == 'period' && core.period.value != null) {
      a = core.period.value!.startDate;
      b = today;
    } else if (mode.value == 'month') {
      a = DateTime(today.year, today.month, 1);
      b = today;
    } else {
      a = addDays(today, -29);
      b = today;
    }
    if (b.isBefore(a)) b = a;
    rangeFrom.value = a;
    rangeTo.value = b;
    final n = diffDays(b, a) + 1;
    days.value = n;
    total.value = await core.repo.expenseTotal(ymd(a), ymd(b));
    prevTotal.value =
        await core.repo.expenseTotal(ymd(addDays(a, -n)), ymd(addDays(a, -1)));
    cats.assignAll(await core.repo.categoryBreakdown(ymd(a), ymd(b)));
    daily.assignAll(await core.repo.dailyExpense(ymd(a), ymd(b)));
    overflowDayCount.value =
        (await core.repo.overflowDays(ymd(a), ymd(b))).length;
    await loadMonth();
    loading.value = false;
  }

  Future<void> loadMonth() async {
    if (trackStart.value == null) {
      final r = await core.engine.db
          .rawQuery('SELECT MIN(local_start_date) AS d FROM periods');
      final d = r.first['d'] as String?;
      if (d != null) trackStart.value = parseYmd(d);
    }
    final m = calMonth.value;
    final f = ymd(DateTime(m.year, m.month, 1));
    final t = ymd(DateTime(m.year, m.month, daysInMonth(m.year, m.month)));
    monthDaily.assignAll(await core.repo.dailyExpense(f, t));
    monthOverflow.assignAll(await core.repo.overflowDays(f, t));
  }

  void shiftMonth(int d) {
    final m = calMonth.value;
    calMonth.value = DateTime(m.year, m.month + d, 1);
    loadMonth();
  }

  void openDay(DateTime d) {
    Get.until((r) => r.isFirst);
    Get.find<ShellController>().tab.value = 1;
    Get.find<HistoryController>().setRange(d, d);
  }
}

class StatsPage extends StatelessWidget {
  const StatsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = Get.find<StatsController>();
    final core = s.core;
    final c = AppColors.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Kalender & Statistik')),
      body: Obx(() {
        core.tick.value;
        if (s.loading.value)
          return const Center(child: CircularProgressIndicator());
        final plan = core.plan.value;
        final n = s.days.value;
        final avg = n == 0 ? 0 : s.total.value ~/ n;
        final delta = s.prevTotal.value == 0
            ? null
            : ((s.total.value - s.prevTotal.value) * 100 ~/ s.prevTotal.value);
        // Garis anggaran harian = jumlah setara-harian semua jatah.
        final budgetDay = plan == null
            ? 0
            : core.pockets
                .fold<int>(0, (a, p) => a + p.plan.amount ~/ p.plan.approxDays);
        final wealth = core.total;
        Widget stat(String label, String value, {String? sub}) => Expanded(
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                    color: c.surface,
                    border: Border.all(color: c.border),
                    borderRadius: BorderRadius.circular(16)),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label,
                          style:
                              TextStyle(fontSize: 12, color: c.textSecondary)),
                      const SizedBox(height: 4),
                      FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(value,
                              style: const TextStyle(
                                  fontSize: 18, fontWeight: FontWeight.w700))),
                      if (sub != null)
                        Text(sub,
                            style: TextStyle(fontSize: 11, color: c.textMuted)),
                    ]),
              ),
            );
        final topCat = s.cats.isEmpty ? null : s.cats.first;
        final topPct = (topCat == null || s.total.value == 0)
            ? 0
            : ((topCat['total'] as int) * 100 ~/ s.total.value);
        return ListView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 40),
            children: [
              Wrap(spacing: 8, children: [
                for (final m in const {
                  'period': 'Periode ini',
                  'month': 'Bulan ini',
                  '30d': '30 hari'
                }.entries)
                  ChoiceChip(
                      label: Text(m.value),
                      selected: s.mode.value == m.key,
                      onSelected: (_) => s.mode.value = m.key),
              ]),
              const SizedBox(height: 4),
              Text(
                  '${fmtShort(s.rangeFrom.value)} – ${fmtShort(s.rangeTo.value)}',
                  style: TextStyle(color: c.textMuted, fontSize: 12)),
              const SizedBox(height: 12),
              Row(children: [
                stat('Total pengeluaran', Money.fmt(s.total.value),
                    sub: delta == null
                        ? null
                        : '${delta >= 0 ? '▲' : '▼'} ${delta.abs()}% vs sebelumnya'),
                const SizedBox(width: 12),
                stat('Rata-rata/hari', Money.fmt(avg)),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                stat('Hari jebol', '${s.overflowDayCount.value} dari $n'),
                const SizedBox(width: 12),
                stat('Sisa tertabung', Money.fmt(core.savings.value)),
              ]),
              const SectionHeader('Kalender'),
              _Heat(s: s, budgetDay: budgetDay),
              const SectionHeader('Per hari'),
              _Bars(s: s, budgetDay: budgetDay),
              const SectionHeader('Kategori'),
              if (s.cats.isEmpty)
                Text('Belum ada pengeluaran.',
                    style: TextStyle(color: c.textMuted)),
              for (final cat in s.cats.take(6))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(children: [
                    Row(children: [
                      Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                              color: tinted(Color(cat['color'] as int)),
                              shape: BoxShape.circle)),
                      const SizedBox(width: 8),
                      Expanded(child: Text(cat['name'] as String)),
                      MoneyText(cat['total'] as int),
                      const SizedBox(width: 8),
                      SizedBox(
                          width: 40,
                          child: Text(
                              '${s.total.value == 0 ? 0 : (cat['total'] as int) * 100 ~/ s.total.value}%',
                              textAlign: TextAlign.end,
                              style: TextStyle(color: c.textSecondary))),
                    ]),
                    const SizedBox(height: 4),
                    ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                            value: s.total.value == 0
                                ? 0
                                : (cat['total'] as int) / s.total.value,
                            minHeight: 5,
                            backgroundColor: c.surfaceAlt,
                            color: tinted(Color(cat['color'] as int)))),
                  ]),
                ),
              const SectionHeader('Insight'),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                    color: c.surface,
                    border: Border.all(color: c.border),
                    borderRadius: BorderRadius.circular(16)),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(topCat == null
                          ? 'Belum cukup data untuk insight.'
                          : '${topCat['name']} $topPct% dari total. ${s.overflowDayCount.value} hari jebol dalam rentang ini.'),
                      const SizedBox(height: 8),
                      if (avg > 0)
                        Text(
                            'Dengan rata-rata ${Money.fmt(avg)}/hari, total dana ${Money.fmt(wealth)} cukup sekitar ${wealth ~/ avg} hari.',
                            style: TextStyle(color: c.textSecondary)),
                      const SizedBox(height: 8),
                      OutlinedButton(
                          onPressed: () => Get.toNamed('/ai',
                              arguments: {'prompt': 'Aku boros di mana?'}),
                          child: const Text('Tanya AI soal ini')),
                    ]),
              ),
            ]);
      }),
    );
  }
}

class _Heat extends StatelessWidget {
  const _Heat({required this.s, required this.budgetDay});
  final StatsController s;
  final int budgetDay;
  @override
  Widget build(BuildContext context) => Obx(() => _body(context));

  Widget _body(BuildContext context) {
    final c = AppColors.of(context);
    final today = dOnly(DateTime.now());
    final m = s.calMonth.value;
    final first = DateTime(m.year, m.month, 1);
    final lead = first.weekday - 1;
    final dim = daysInMonth(m.year, m.month);
    const names = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'Mei',
      'Jun',
      'Jul',
      'Agu',
      'Sep',
      'Okt',
      'Nov',
      'Des'
    ];
    return Column(children: [
      Row(children: [
        IconButton(
            onPressed: () => s.shiftMonth(-1),
            icon: const Icon(Icons.chevron_left),
            tooltip: 'Bulan sebelumnya'),
        Expanded(
            child: Center(
                child: Text('${names[m.month - 1]} ${m.year}',
                    style: const TextStyle(fontWeight: FontWeight.w600)))),
        IconButton(
            onPressed: () => s.shiftMonth(1),
            icon: const Icon(Icons.chevron_right),
            tooltip: 'Bulan berikutnya'),
      ]),
      Row(children: [
        for (final d in const ['S', 'S', 'R', 'K', 'J', 'S', 'M'])
          Expanded(
              child: Center(
                  child: Text(d,
                      style: TextStyle(fontSize: 11, color: c.textMuted))))
      ]),
      const SizedBox(height: 4),
      GridView.count(
        crossAxisCount: 7,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 4,
        crossAxisSpacing: 4,
        children: [
          for (var i = 0; i < lead; i++) const SizedBox.shrink(),
          for (var d = 1; d <= dim; d++)
            Builder(builder: (_) {
              final date = DateTime(m.year, m.month, d);
              final key = ymd(date);
              final spent = s.monthDaily[key] ?? 0;
              final ratio =
                  budgetDay <= 0 ? 0.0 : math.min(1.0, spent / budgetDay);
              final over = s.monthOverflow.contains(key);
              final isToday = date == today;
              return InkWell(
                onTap: date.isAfter(today) ? null : () => s.openDay(date),
                child: Container(
                  decoration: BoxDecoration(
                      color: spent == 0
                          ? c.surface
                          : c.accent.withValues(alpha: .12 + .38 * ratio),
                      borderRadius: BorderRadius.circular(8),
                      border: isToday
                          ? Border.all(color: c.accent, width: 2)
                          : null),
                  child: Stack(alignment: Alignment.center, children: [
                    Text('$d',
                        style: TextStyle(
                            fontSize: AppText.caption,
                            fontWeight:
                                isToday ? FontWeight.w700 : FontWeight.w400,
                            color: c.textPrimary)),
                    if (over)
                      Positioned(
                          bottom: 3,
                          child: Icon(Icons.circle, size: 5, color: c.danger)),
                    if (!over &&
                        spent == 0 &&
                        !date.isAfter(today) &&
                        s.trackStart.value != null &&
                        !date.isBefore(s.trackStart.value!))
                      Positioned(
                          bottom: 3,
                          child: Icon(Icons.circle,
                              size: 4, color: c.success.withValues(alpha: .5))),
                  ]),
                ),
              );
            }),
        ],
      ),
    ]);
  }
}

class _Bars extends StatelessWidget {
  const _Bars({required this.s, required this.budgetDay});
  final StatsController s;
  final int budgetDay;
  @override
  Widget build(BuildContext context) => Obx(() => _body(context));

  Widget _body(BuildContext context) {
    final c = AppColors.of(context);
    final start = s.rangeFrom.value;
    final n = math.min(s.days.value, 31);
    final first = addDays(s.rangeTo.value, -(n - 1));
    // Minimal 7 slot: satu-dua hari data tidak jadi balok selebar layar.
    final slots = math.max(n, 7);
    final vals = <int?>[
      for (var i = 0; i < slots - n; i++) null,
      for (var i = 0; i < n; i++) s.daily[ymd(addDays(first, i))] ?? 0
    ];
    final maxV = math.max(math.max(budgetDay, 1),
        vals.fold<int>(0, (a, v) => math.max(a, v ?? 0)));
    const h = 120.0;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        height: h + 4,
        child: Stack(children: [
          if (budgetDay > 0)
            Positioned(
                left: 0,
                right: 0,
                bottom: h * budgetDay / maxV,
                child: Container(
                    height: 1, color: c.accent.withValues(alpha: .6))),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (final v in vals)
              Expanded(
                  child: Padding(
                      padding:
                          EdgeInsets.symmetric(horizontal: slots > 14 ? 1 : 8),
                      child: v == null
                          ? const SizedBox.shrink()
                          : Container(
                              height: math.max(2.0, h * v / maxV),
                              decoration: BoxDecoration(
                                  color: v > budgetDay && budgetDay > 0
                                      ? c.danger
                                      : c.accent,
                                  borderRadius: const BorderRadius.vertical(
                                      top: Radius.circular(4)))))),
          ]),
        ]),
      ),
      const SizedBox(height: 4),
      Text(
          'Garis = budget harian ${Money.fmt(budgetDay)} · mulai ${fmtShort(start.isBefore(first) ? first : start)}',
          style: TextStyle(fontSize: 11, color: c.textMuted)),
    ]);
  }
}
