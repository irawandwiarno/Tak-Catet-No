import 'dart:async';
import 'package:jatah/app/imports.dart';
import 'package:jatah/domain/engine/runway_calc.dart';
import 'package:jatah/modules/history/tx_widgets.dart';
import 'package:uuid/uuid.dart';

// ───────────────────────── M04a Dompet list ─────────────────────────
class WalletsController extends GetxController {
  final core = Get.find<CoreController>();
}

class WalletsPage extends StatelessWidget {
  const WalletsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final core = Get.find<CoreController>();
    final c = AppColors.of(context);
    return SafeArea(
      bottom: false,
      child: Obx(() {
        core.tick.value;
        final total = core.total;
        final plan = core.plan.value;
        final p = core.period.value;
        final vals = {
          'main': core.main.value,
          'allowance': core.allowance.value,
          'savings': core.savings.value
        };
        String info(String code) {
          switch (code) {
            case 'main':
              final days = (plan == null || plan.amount == 0)
                  ? 0
                  : (vals['main']! ~/ plan.amount);
              return 'Sumber refill · cukup untuk ±${days < 0 ? 0 : days} periode';
            case 'allowance':
              final budget = (p?.budgetAmount ?? 0) + (p?.topupAmount ?? 0);
              final pct =
                  budget <= 0 ? 0 : (vals['allowance']! * 100 ~/ budget);
              return p == null
                  ? 'Belum ada periode'
                  : 'Periode ${fmtShort(p.startDate)} · sisa $pct%';
            default:
              return 'Menampung sisa jatah & buffer overflow';
          }
        }

        return ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 100),
            children: [
              const Text('Dompet',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
              const SizedBox(height: 16),
              Text('Kekayaan total',
                  style: TextStyle(color: c.textSecondary, fontSize: 13)),
              MoneyText(total,
                  style: const TextStyle(
                      fontSize: 32, fontWeight: FontWeight.w700)),
              Text('Utama + Jatah + Tabungan',
                  style: TextStyle(color: c.textMuted, fontSize: 12)),
              const SizedBox(height: 16),
              for (final w in WalletMeta.all)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => Get.toNamed('/wallets/detail',
                        arguments: {'code': w.code}),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                          color: c.surface,
                          border: Border.all(color: c.border),
                          borderRadius: BorderRadius.circular(20)),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(children: [
                              Icon(w.icon, color: w.color),
                              const SizedBox(width: 8),
                              Text('Dompet ${w.name}',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600)),
                              const Spacer(),
                              Icon(Icons.chevron_right, color: c.textMuted),
                            ]),
                            const SizedBox(height: 8),
                            MoneyText(vals[w.code]!,
                                style: TextStyle(
                                    fontSize: 22,
                                    fontWeight: FontWeight.w700,
                                    color: vals[w.code]! < 0
                                        ? c.danger
                                        : c.textPrimary)),
                            if (vals[w.code]! < 0)
                              Text('Minus ${Money.fmt(-vals[w.code]!)}',
                                  style:
                                      TextStyle(color: c.danger, fontSize: 12)),
                            const SizedBox(height: 8),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                  value: total <= 0
                                      ? 0
                                      : (vals[w.code]! / total)
                                          .clamp(0.0, 1.0)
                                          .toDouble(),
                                  minHeight: 6,
                                  backgroundColor: c.surfaceAlt,
                                  color: w.color),
                            ),
                            const SizedBox(height: 8),
                            Text(info(w.code),
                                style: TextStyle(
                                    fontSize: 12, color: c.textSecondary)),
                          ]),
                    ),
                  ),
                ),
              Row(children: [
                Expanded(
                    child: OutlinedButton.icon(
                        onPressed: () => showTransferSheet(),
                        icon: const Icon(Icons.swap_horiz, size: 18),
                        label: const Text('Transfer'))),
                const SizedBox(width: 12),
                Expanded(
                    child: OutlinedButton.icon(
                        onPressed: () => showAdjustSheet(),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Tambah/Kurang'))),
              ]),
            ]);
      }),
    );
  }
}

// ───────────────────────── M04b Detail dompet + log ─────────────────────────
class WalletDetailController extends GetxController {
  WalletDetailController(this.code);
  final String code;
  final core = Get.find<CoreController>();
  final items = <DbRow>[].obs;
  final loading = false.obs;
  final hasMore = true.obs;
  final q = ''.obs;
  final from = RxnString();
  final to = RxnString();
  final rangeLabel = RxnString();
  final dir = 'all'.obs;
  final showBalance = true.obs;
  final summary = <String, int>{'n': 0, 'in': 0, 'out': 0}.obs;
  final scroll = ScrollController();
  final searchCtrl = TextEditingController();
  static const _page = 30;

  QueryFilter get _filter => QueryFilter(
      wallet: code,
      from: from.value,
      to: to.value,
      q: q.value,
      direction: dir.value == 'all' ? null : dir.value);

  @override
  void onInit() {
    super.onInit();
    debounce(q, (_) => load(reset: true),
        time: const Duration(milliseconds: 300));
    ever(dir, (_) => load(reset: true));
    ever(core.tick, (_) => load(reset: true));
    scroll.addListener(() {
      if (scroll.position.pixels > scroll.position.maxScrollExtent - 300)
        load();
    });
    load(reset: true);
  }

  Future<void> load({bool reset = false}) async {
    if (loading.value) return;
    if (!reset && !hasMore.value) return;
    loading.value = true;
    try {
      final offset = reset ? 0 : items.length;
      final rows =
          await core.repo.walletEntries(_filter, limit: _page, offset: offset);
      if (reset) {
        items.assignAll(rows);
        final s = await core.repo.walletEntrySummary(_filter);
        summary.value = {
          'n': s['n'] as int,
          'in': s['tin'] as int,
          'out': s['tout'] as int
        };
      } else {
        items.addAll(rows);
      }
      hasMore.value = rows.length == _page;
    } finally {
      loading.value = false;
    }
  }

  void setRange(DateTime a, DateTime b, {String? label}) {
    from.value = ymd(a.isBefore(b) ? a : b);
    to.value = ymd(a.isBefore(b) ? b : a);
    rangeLabel.value = label;
    load(reset: true);
  }

  void clearRange() {
    from.value = null;
    to.value = null;
    rangeLabel.value = null;
    load(reset: true);
  }

  void setQuery(String v) {
    if (searchCtrl.text != v) searchCtrl.text = v;
    q.value = v;
  }

  void resetFilters() {
    setQuery('');
    dir.value = 'all';
    clearRange();
  }

  String get rangeText => rangeTextOf(from.value, to.value, rangeLabel.value);

  Future<void> pickRangeSheet() async {
    final r = await showRangeSheet(
        from: from.value, to: to.value, label: rangeLabel.value);
    if (r == null) return;
    if (r.all) return clearRange();
    setRange(r.start!, r.end!, label: r.label);
  }

  @override
  void onClose() {
    scroll.dispose();
    searchCtrl.dispose();
    super.onClose();
  }
}

class WalletDetailPage extends StatelessWidget {
  const WalletDetailPage({super.key});

  @override
  Widget build(BuildContext context) {
    final d = Get.find<WalletDetailController>();
    final core = d.core;
    final c = AppColors.of(context);
    final w = WalletMeta.of(d.code);
    const noBorder = OutlineInputBorder(
        borderSide: BorderSide.none,
        borderRadius: BorderRadius.all(Radius.circular(14)));

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        title: Text('Dompet ${w.name}'),
        backgroundColor: c.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        actions: [
          Obx(() => IconButton(
                tooltip: d.showBalance.value
                    ? 'Sembunyikan saldo berjalan'
                    : 'Tampilkan saldo berjalan',
                onPressed: () => d.showBalance.toggle(),
                icon: Icon(
                    d.showBalance.value
                        ? Icons.account_balance_wallet_rounded
                        : Icons.account_balance_wallet_outlined,
                    color: d.showBalance.value ? w.color : c.textMuted),
              )),
          const SizedBox(width: 4),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => core.refresh(),
        child: Obx(() {
          core.tick.value;
          final bal = d.code == 'main'
              ? core.main.value
              : (d.code == 'allowance'
                  ? core.allowance.value
                  : core.savings.value);
          final s = d.summary;
          final filtered = d.q.value.isNotEmpty ||
              d.from.value != null ||
              d.dir.value != 'all';
          return ListView(
              controller: d.scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
              children: [
                // ── Hero saldo ──
                _WalletHero(
                    meta: w,
                    balance: bal,
                    caption: _walletCaption(d.code, core)),
                const SizedBox(height: 16),

                // ── Pencarian ──
                TextField(
                  controller: d.searchCtrl,
                  onChanged: (v) => d.q.value = v,
                  textInputAction: TextInputAction.search,
                  style: TextStyle(fontSize: 15, color: c.textPrimary),
                  decoration: InputDecoration(
                    hintText: 'Cari catatan, kategori, nominal…',
                    hintStyle: TextStyle(color: c.textMuted),
                    prefixIcon: Icon(Icons.search_rounded, color: c.textMuted),
                    suffixIcon: d.q.value.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Hapus',
                            onPressed: () => d.setQuery(''),
                            icon: Icon(Icons.close_rounded,
                                size: 20, color: c.textMuted)),
                    filled: true,
                    fillColor: c.surfaceAlt,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    border: noBorder,
                    enabledBorder: noBorder,
                    focusedBorder: noBorder.copyWith(
                        borderSide: BorderSide(color: c.accent, width: 1.4)),
                  ),
                ),
                const SizedBox(height: 12),

                // ── Arah / sumber ──
                SegmentedPicker<String>(
                  value: d.dir.value,
                  onChanged: (v) => d.dir.value = v,
                  labels: const {
                    'all': 'Semua',
                    'in': 'Masuk',
                    'out': 'Keluar',
                    'auto': 'Auto',
                    'manual': 'Manual',
                  },
                  expand: true,
                ),
                const SizedBox(height: 12),

                // ── Ringkasan + rentang ──
                SummaryCard(
                  countText: '${s['n']} catatan',
                  rangeText: d.rangeText,
                  rangeActive: d.from.value != null,
                  onRange: d.pickRangeSheet,
                  totalOut: s['out'] ?? 0,
                  totalIn: s['in'] ?? 0,
                ),

                // ── Daftar ──
                if (d.items.isEmpty && !d.loading.value)
                  SizedBox(
                      height: 260,
                      child: EmptyState(
                          filtered
                              ? 'Tidak ada catatan untuk filter ini'
                              : 'Belum ada catatan di dompet ini',
                          icon: Icons.receipt_long_outlined,
                          cta: filtered ? 'Reset filter' : null,
                          onCta: d.resetFilters))
                else
                  ...groupedByDate(context, d.items,
                      dateKey: 'local_date',
                      outOf: EntryTile.outOf,
                      tile: (r) =>
                          EntryTile(r, showBalance: d.showBalance.value)),
                if (d.loading.value)
                  const Padding(
                      padding: EdgeInsets.all(20),
                      child: Center(
                          child: SizedBox(
                              width: 22,
                              height: 22,
                              child:
                                  CircularProgressIndicator(strokeWidth: 2)))),
              ]);
        }),
      ),
    );
  }
}

/// Keterangan singkat peran dompet di bawah saldo.
String _walletCaption(String code, CoreController core) {
  final plan = core.plan.value;
  switch (code) {
    case 'main':
      if (plan == null || plan.amount <= 0) return 'Sumber pengisian jatah';
      final today = effectiveDate(DateTime.now(), plan.boundaryHour);
      final r = RunwayCalc.compute(plan, today, core.main.value);
      return 'Mengisi jatah · cukup ${r.fullPeriods} periode lagi (s/d ${fmtShort(r.fundedUntil)})';
    case 'allowance':
      final p = core.period.value;
      if (p == null) return 'Belum ada periode aktif';
      final budget = p.budgetAmount + p.topupAmount;
      final pct = budget <= 0
          ? 0
          : (core.allowance.value * 100 ~/ budget).clamp(0, 100);
      final last = addDays(p.endDate, -1);
      final range = p.startDate == last
          ? fmtShort(p.startDate)
          : '${fmtShort(p.startDate)} – ${fmtShort(last)}';
      return 'Periode $range · sisa $pct%';
    default:
      return 'Menampung sisa jatah & cadangan';
  }
}

class _WalletHero extends StatelessWidget {
  const _WalletHero(
      {required this.meta, required this.balance, required this.caption});
  final WalletMeta meta;
  final int balance;
  final String caption;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    Widget action(IconData icon, String label, VoidCallback onTap) => Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: c.bg,
                    shape: BoxShape.circle,
                    border:
                        Border.all(color: meta.color.withValues(alpha: .25)),
                  ),
                  child: Icon(icon, size: 20, color: meta.color),
                ),
                const SizedBox(height: 6),
                Text(label,
                    style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: c.textSecondary)),
              ]),
            ),
          ),
        );

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            meta.color.withValues(alpha: .16),
            meta.color.withValues(alpha: .04),
          ],
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: meta.color.withValues(alpha: .22)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
                color: meta.color.withValues(alpha: .18),
                borderRadius: BorderRadius.circular(10)),
            child: Icon(meta.icon, size: 18, color: meta.color),
          ),
          const SizedBox(width: 10),
          Text('Saldo ${meta.name}',
              style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: c.textSecondary)),
        ]),
        const SizedBox(height: 12),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: MoneyText(balance,
              style: TextStyle(
                  fontSize: 34,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.5,
                  color: balance < 0 ? c.danger : c.textPrimary)),
        ),
        const SizedBox(height: 4),
        Text(balance < 0 ? 'Minus ${Money.fmt(-balance)} · $caption' : caption,
            style: TextStyle(
                fontSize: 12.5, color: balance < 0 ? c.danger : c.textMuted)),
        const SizedBox(height: 14),
        Row(children: [
          action(Icons.add_rounded, 'Tambah',
              () => showAdjustSheet(wallet: meta.code, direction: 'in')),
          action(Icons.remove_rounded, 'Kurang',
              () => showAdjustSheet(wallet: meta.code, direction: 'out')),
          action(Icons.swap_horiz_rounded, 'Transfer',
              () => showTransferSheet(from: meta.code)),
        ]),
      ]),
    );
  }
}

// ───────────────────────── M05a Tambah / Kurang ─────────────────────────
class AdjustController extends GetxController {
  AdjustController(String w, String d) {
    wallet.value = w;
    dir.value = d;
  }
  final core = Get.find<CoreController>();
  final dir = 'in'.obs;
  final wallet = 'main'.obs;
  final amount = 0.obs;
  final amountCtrl = TextEditingController();
  final noteCtrl = TextEditingController();
  final category = 'c_other'.obs;
  final correction = false.obs;
  final saving = false.obs;
  final _idem = const Uuid().v4();

  int get balance => wallet.value == 'main'
      ? core.main.value
      : (wallet.value == 'allowance'
          ? core.allowance.value
          : core.savings.value);
  int get after =>
      dir.value == 'in' ? balance + amount.value : balance - amount.value;

  void setDir(String d) {
    dir.value = d;
    category.value = d == 'in' ? 'ci_other' : 'c_other';
  }

  @override
  void onInit() {
    super.onInit();
    category.value = dir.value == 'in' ? 'ci_other' : 'c_other';
  }

  Future<void> save() async {
    if (amount.value < 1) return;
    if (correction.value && noteCtrl.text.trim().length < 3) {
      AppToast.error('Alasan koreksi minimal 3 karakter.');
      return;
    }
    saving.value = true;
    try {
      final res = await core.engine.adjust(
          wallet: wallet.value,
          direction: dir.value,
          amount: amount.value,
          note: noteCtrl.text.trim(),
          categoryId: category.value,
          isCorrection: correction.value,
          idem: _idem);
      if (!res.ok) {
        final auto = await confirmDialog(
            'Saldo kurang ${Money.fmt(res.shortage)}',
            'Ambil dari dompet lain secara otomatis (Jatah → Tabungan → Utama)?',
            ok: 'Pakai Auto');
        if (!auto) return;
        final r2 = await core.engine.postExpense(ExpenseDraft(
            amount: amount.value,
            categoryId: category.value,
            note: noteCtrl.text.trim(),
            occurredAt: DateTime.now()));
        if (!r2.ok) {
          AppToast.error('Dana total kurang ${Money.fmt(r2.shortage)}');
          return;
        }
      }
      await core.refresh(roll: false);
      Get.back();
      AppToast.success('Tersimpan');
    } catch (e) {
      AppToast.error('$e');
    } finally {
      saving.value = false;
    }
  }

  @override
  void onClose() {
    amountCtrl.dispose();
    noteCtrl.dispose();
    super.onClose();
  }
}

void showAdjustSheet({String wallet = 'main', String direction = 'in'}) {
  showAppSheet(_AdjustView(wallet: wallet, direction: direction));
}

class _AdjustView extends StatefulWidget {
  const _AdjustView({required this.wallet, required this.direction});

  final String wallet;
  final String direction;

  @override
  State<_AdjustView> createState() => _AdjustViewState();
}

class _AdjustViewState extends State<_AdjustView> {
  final _tag = UniqueKey().toString();
  late final AdjustController a;

  @override
  void initState() {
    super.initState();
    a = Get.put(
      AdjustController(widget.wallet, widget.direction),
      tag: _tag,
    );
  }

  @override
  void dispose() {
    Get.delete<AdjustController>(tag: _tag, force: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Obx(() {
      a.core.tick.value;
      final isIn = a.dir.value == 'in';
      final cats = a.core.categoriesFor(isIn ? 'income' : 'expense');
      final reasons = isIn
          ? ['Gaji', 'Kiriman', 'Bonus', 'Jual barang']
          : ['Bayar kos', 'Servis', 'Belanja bulanan', 'Darurat'];
      final amt = a.amount.value;
      final cat = cats.firstWhereOrNull((x) => x['id'] == a.category.value);
      final w = WalletMeta.of(a.wallet.value);
      final warn = !isIn && a.after < 0 && a.wallet.value != 'main';
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SegmentedPicker<String>(
          value: a.dir.value,
          onChanged: a.setDir,
          labels: const {'in': 'Tambah saldo', 'out': 'Kurangi saldo'},
          expand: true,
        ),
        const SizedBox(height: 16),
        _BigAmount(
            controller: a.amountCtrl,
            onChanged: (v) => a.amount.value = v,
            prefix: isIn ? '+' : '−',
            color: isIn ? c.success : c.textPrimary),
        const SizedBox(height: 8),
        _PillRow(children: [
          for (final r in reasons)
            _Pill(r,
                selected: a.noteCtrl.text == r,
                onTap: () => setState(() => a.noteCtrl.text = r)),
        ]),
        const _Label('Dompet'),
        _WalletChooser(
          selected: a.wallet.value,
          balanceOf: (code) => code == 'main'
              ? a.core.main.value
              : (code == 'allowance'
                  ? a.core.allowance.value
                  : a.core.savings.value),
          onChanged: (v) => a.wallet.value = v,
        ),
        const _Label('Detail'),
        _Card(children: [
          _NoteField(
              controller: a.noteCtrl,
              hint: a.correction.value
                  ? 'Alasan koreksi (wajib)'
                  : 'Catatan (opsional)'),
          if (!a.correction.value)
            SettingsTile(
              icon: Icons.category_outlined,
              tint: cat == null ? c.textMuted : Color(cat['color'] as int),
              title: 'Kategori',
              subtitle: (cat?['name'] as String?) ?? 'Pilih kategori',
              onTap: () async {
                final r = await showChoiceSheet<String>(
                  title: 'Kategori',
                  selected: a.category.value,
                  options: [
                    for (final x in cats)
                      ChoiceOption(x['id'] as String, x['name'] as String),
                  ],
                );
                if (r != null) a.category.value = r;
              },
            ),
          SettingsTile(
            icon: Icons.build_circle_outlined,
            tint: c.warning,
            title: 'Koreksi saldo',
            subtitle: 'Tidak masuk laporan pemasukan/pengeluaran',
            trailing: Switch.adaptive(
                value: a.correction.value,
                onChanged: (v) => a.correction.value = v),
            onTap: () => a.correction.toggle(),
          ),
        ]),
        const SizedBox(height: 12),
        _BeforeAfter(rows: [
          (w, a.balance, a.after),
        ], warn: warn ? 'Saldo ${w.name} akan minus' : null),
        const SizedBox(height: 16),
        _PrimaryButton(
          label: a.saving.value
              ? 'Menyimpan…'
              : (amt < 1
                  ? (isIn ? 'Tambah saldo' : 'Kurangi saldo')
                  : '${isIn ? 'Tambah' : 'Kurangi'} ${Money.fmt(amt)}'),
          onPressed: (amt < 1 || a.saving.value) ? null : a.save,
        ),
      ]);
    });
  }
}

// ───────────────────────── M05b Transfer ─────────────────────────
class TransferController extends GetxController {
  TransferController(String f) {
    from.value = f;
    to.value = f == 'savings' ? 'main' : 'savings';
  }
  final core = Get.find<CoreController>();
  final from = 'main'.obs;
  final to = 'savings'.obs;
  final amount = 0.obs;
  final amountCtrl = TextEditingController();
  final noteCtrl = TextEditingController();
  final saving = false.obs;
  final _idem = const Uuid().v4();

  int bal(String code) => code == 'main'
      ? core.main.value
      : (code == 'allowance' ? core.allowance.value : core.savings.value);
  String? get error {
    if (from.value == to.value) return 'Dompet asal dan tujuan harus berbeda.';
    if (amount.value > bal(from.value) &&
        !(from.value == 'main' &&
            (core.plan.value?.allowMainOverdraft ?? false))) {
      return 'Saldo ${WalletMeta.of(from.value).name} kurang ${Money.fmt(amount.value - bal(from.value))}';
    }
    return null;
  }

  void setAmount(int v) {
    amount.value = v;
    amountCtrl.text = v == 0 ? '' : Money.fmt(v, symbol: false);
  }

  void swap() {
    final f = from.value;
    from.value = to.value;
    to.value = f;
  }

  void presetSecure() {
    from.value = 'allowance';
    to.value = 'savings';
    setAmount(core.allowance.value);
  }

  void presetRefill() {
    from.value = 'savings';
    to.value = 'allowance';
    final need = (core.plan.value?.amount ?? 0) - core.allowance.value;
    setAmount(need <= 0
        ? 0
        : (need > core.savings.value ? core.savings.value : need));
  }

  Future<void> save() async {
    if (amount.value < 1 || error != null) return;
    saving.value = true;
    try {
      final r = await core.engine.transfer(
          from: from.value,
          to: to.value,
          amount: amount.value,
          note: noteCtrl.text.trim().isEmpty ? null : noteCtrl.text.trim(),
          idem: _idem);
      if (!r.ok) {
        AppToast.error('Saldo kurang ${Money.fmt(r.shortage)}');
        return;
      }
      await core.refresh(roll: false);
      Get.back();
      AppToast.success('Transfer tersimpan');
    } catch (e) {
      AppToast.error('$e');
    } finally {
      saving.value = false;
    }
  }

  @override
  void onClose() {
    amountCtrl.dispose();
    noteCtrl.dispose();
    super.onClose();
  }
}

void showTransferSheet({String from = 'main'}) {
  showAppSheet(_TransferView(from: from));
}

/// Sheet memiliki controller-nya sendiri dan menghapusnya di [dispose],
/// yaitu setelah animasi tutup selesai. (Menghapus di `whenComplete`
/// membuang TextEditingController saat sheet masih terlihat → error merah.)
class _TransferView extends StatefulWidget {
  const _TransferView({required this.from});
  final String from;

  @override
  State<_TransferView> createState() => _TransferViewState();
}

class _TransferViewState extends State<_TransferView> {
  final _tag = UniqueKey().toString();
  late final TransferController t;

  @override
  void initState() {
    super.initState();
    t = Get.put(TransferController(widget.from), tag: _tag);
  }

  @override
  void dispose() {
    Get.delete<TransferController>(tag: _tag, force: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);

    Future<void> choose(RxString v, String title) async {
      final r = await showChoiceSheet<String>(
        title: title,
        selected: v.value,
        options: [
          for (final w in WalletMeta.all)
            ChoiceOption(w.code, w.name, 'Saldo ${Money.fmt(t.bal(w.code))}'),
        ],
      );
      if (r == null) return;
      // Pilih dompet yang sama di sisi lain → tukar otomatis.
      if (v == t.from && r == t.to.value) return t.swap();
      if (v == t.to && r == t.from.value) return t.swap();
      v.value = r;
    }

    Widget walletRow(String label, RxString v) {
      final w = WalletMeta.of(v.value);
      return InkWell(
        onTap: () => choose(v, label),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Row(children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                  color: w.color.withValues(alpha: .14),
                  borderRadius: BorderRadius.circular(11)),
              child: Icon(w.icon, size: 19, color: w.color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(w.name,
                        style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: c.textPrimary)),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text('$label · ',
                            style: TextStyle(fontSize: 12, color: c.textMuted)),
                        MoneyText(t.bal(w.code),
                            style: TextStyle(fontSize: 12, color: c.textMuted)),
                      ]),
                    ),
                  ]),
            ),
            // Ruang kosong untuk tombol tukar yang menumpang di tengah kartu.
            const SizedBox(width: 56),
            Icon(Icons.keyboard_arrow_down_rounded, color: c.textMuted),
          ]),
        ),
      );
    }

    return Obx(() {
      t.core.tick.value;
      final err =
          t.amount.value > 0 || t.from.value == t.to.value ? t.error : null;
      final amt = t.amount.value;
      final f = WalletMeta.of(t.from.value), to = WalletMeta.of(t.to.value);
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Transfer',
            style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w700,
                color: c.textPrimary)),
        const SizedBox(height: 14),
        // Dari / Ke dengan tombol tukar di tengah.
        Stack(alignment: Alignment.centerRight, children: [
          _Card(children: [
            walletRow('Dari', t.from),
            walletRow('Ke', t.to),
          ]),
          Positioned(
            right: 38, // di atas SizedBox(56) pada baris dompet
            child: Material(
              color: c.bg,
              shape: CircleBorder(side: BorderSide(color: c.border)),
              child: IconButton(
                tooltip: 'Tukar',
                onPressed: t.swap,
                icon: Icon(Icons.swap_vert_rounded, color: c.accent),
              ),
            ),
          ),
        ]),
        const SizedBox(height: 16),
        _BigAmount(
            controller: t.amountCtrl,
            onChanged: (v) => t.amount.value = v,
            color: c.textPrimary),
        const SizedBox(height: 8),
        _PillRow(children: [
          _Pill('Semua saldo ${f.name}',
              onTap: () => t.setAmount(t.bal(t.from.value).clamp(0, 1 << 52))),
          _Pill('Amankan sisa jatah', onTap: t.presetSecure),
          _Pill('Isi jatah dari tabungan', onTap: t.presetRefill),
        ]),
        const SizedBox(height: 12),
        _Card(children: [
          _NoteField(controller: t.noteCtrl, hint: 'Catatan (opsional)'),
        ]),
        const SizedBox(height: 12),
        _BeforeAfter(
          rows: [
            (f, t.bal(f.code), t.bal(f.code) - amt),
            (to, t.bal(to.code), t.bal(to.code) + amt),
          ],
          warn: err,
        ),
        const SizedBox(height: 16),
        _PrimaryButton(
          label: t.saving.value
              ? 'Menyimpan…'
              : (amt < 1 ? 'Transfer' : 'Transfer ${Money.fmt(amt)}'),
          onPressed: (amt < 1 || err != null || t.saving.value) ? null : t.save,
        ),
      ]);
    });
  }
}

// ───────────────────────── Komponen sheet bersama ─────────────────────────

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
        child: Text(text.toUpperCase(),
            style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                letterSpacing: .8,
                color: AppColors.of(context).textMuted)),
      );
}

/// Kartu dengan pemisah antar baris.
class _Card extends StatelessWidget {
  const _Card({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.border),
      ),
      child: Column(children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) Divider(height: 1, thickness: 1, color: c.border),
          children[i],
        ],
      ]),
    );
  }
}

/// Input nominal besar di tengah, tanpa border.
class _BigAmount extends StatelessWidget {
  const _BigAmount(
      {required this.controller,
      required this.onChanged,
      required this.color,
      this.prefix = ''});
  final TextEditingController controller;
  final ValueChanged<int> onChanged;
  final Color color;
  final String prefix;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    const style = TextStyle(fontSize: 36, fontWeight: FontWeight.w700);
    return TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      inputFormatters: [ThousandsFormatter()],
      textAlign: TextAlign.center,
      style: style.copyWith(color: color, letterSpacing: -.5),
      decoration: InputDecoration(
        prefixText: '${prefix}Rp ',
        prefixStyle: style.copyWith(color: c.textMuted),
        hintText: '0',
        hintStyle: style.copyWith(color: c.border),
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        contentPadding: const EdgeInsets.symmetric(vertical: 4),
      ),
      onChanged: (s) => onChanged(Money.parseDigits(s) ?? 0),
    );
  }
}

class _PillRow extends StatelessWidget {
  const _PillRow({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => SizedBox(
        height: 34,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: children.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (_, i) => children[i],
        ),
      );
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, {required this.onTap, this.selected = false});
  final String text;
  final VoidCallback onTap;
  final bool selected;
  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Material(
      color: selected ? c.accent.withValues(alpha: .12) : c.surfaceAlt,
      borderRadius: BorderRadius.circular(17),
      child: InkWell(
        borderRadius: BorderRadius.circular(17),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Center(
            child: Text(text,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: selected ? c.accent : c.textSecondary)),
          ),
        ),
      ),
    );
  }
}

/// Tiga kartu dompet sejajar untuk memilih dompet.
class _WalletChooser extends StatelessWidget {
  const _WalletChooser(
      {required this.selected,
      required this.balanceOf,
      required this.onChanged});
  final String selected;
  final int Function(String) balanceOf;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Row(children: [
      for (final w in WalletMeta.all) ...[
        if (w != WalletMeta.all.first) const SizedBox(width: 8),
        Expanded(
          child: GestureDetector(
            onTap: () => onChanged(w.code),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
              decoration: BoxDecoration(
                color: selected == w.code
                    ? w.color.withValues(alpha: .10)
                    : c.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                    color: selected == w.code ? w.color : c.border,
                    width: selected == w.code ? 1.5 : 1),
              ),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(w.icon, size: 18, color: w.color),
                    const SizedBox(height: 6),
                    Text(w.name,
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: c.textPrimary)),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: MoneyText(balanceOf(w.code),
                          short: true,
                          style: TextStyle(fontSize: 12, color: c.textMuted)),
                    ),
                  ]),
            ),
          ),
        ),
      ],
    ]);
  }
}

class _NoteField extends StatelessWidget {
  const _NoteField({required this.controller, required this.hint});
  final TextEditingController controller;
  final String hint;
  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return TextField(
      controller: controller,
      textCapitalization: TextCapitalization.sentences,
      style: TextStyle(fontSize: 15, color: c.textPrimary),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: c.textMuted),
        prefixIcon: Icon(Icons.notes_rounded, size: 20, color: c.textMuted),
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        contentPadding: const EdgeInsets.symmetric(vertical: 14),
      ),
    );
  }
}

/// Pratinjau saldo sebelum → sesudah per dompet, opsional peringatan.
class _BeforeAfter extends StatelessWidget {
  const _BeforeAfter({required this.rows, this.warn});
  final List<(WalletMeta, int, int)> rows;
  final String? warn;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: warn != null ? c.danger.withValues(alpha: .08) : c.surfaceAlt,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(children: [
        for (final (w, before, after) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              Container(
                  width: 8,
                  height: 8,
                  decoration:
                      BoxDecoration(color: w.color, shape: BoxShape.circle)),
              const SizedBox(width: 8),
              Text(w.name,
                  style: TextStyle(fontSize: 13, color: c.textSecondary)),
              const SizedBox(width: 12),
              // Nominal mengecil bila tidak muat (angka besar / layar sempit).
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    MoneyText(before,
                        style: TextStyle(fontSize: 13, color: c.textMuted)),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Icon(Icons.arrow_forward_rounded,
                          size: 14, color: c.textMuted),
                    ),
                    MoneyText(after,
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: after < 0 ? c.danger : c.textPrimary)),
                  ]),
                ),
              ),
            ]),
          ),
        if (warn != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(children: [
              Icon(Icons.error_outline_rounded, size: 16, color: c.danger),
              const SizedBox(width: 6),
              Expanded(
                child: Text(warn!,
                    style: TextStyle(fontSize: 12.5, color: c.danger)),
              ),
            ]),
          ),
      ]),
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({required this.label, required this.onPressed});
  final String label;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        backgroundColor: c.accent,
        foregroundColor: dark ? const Color(0xFF0B0F14) : Colors.white,
        disabledBackgroundColor: c.surfaceAlt,
        disabledForegroundColor: c.textMuted,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      child: Text(label,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
    );
  }
}
