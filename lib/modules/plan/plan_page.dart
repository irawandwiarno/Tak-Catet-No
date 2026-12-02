import 'package:jatah/app/imports.dart';

// ═════════════════════════ Daftar jatah + aturan bersama ═════════════════════════

/// Halaman "Pengaturan Jatah": daftar semua jatah, aturan bersama,
/// dan pemetaan kategori → jatah.
class PlanController extends GetxController {
  final core = Get.find<CoreController>();
  final boundary = 0.obs;
  final leftover = 'to_savings'.obs;
  final overdraft = false.obs;
  final fallback = false.obs;
  final missed = 'process_all'.obs;
  final countDirect = true.obs;
  final pending = <String, BudgetPlan>{}.obs;

  @override
  void onInit() {
    super.onInit();
    _loadRules();
    ever(core.tick, (_) => _loadPending());
    _loadPending();
  }

  void _loadRules() {
    final p = core.plan.value;
    if (p == null) return;
    boundary.value = p.boundaryHour;
    leftover.value = p.leftoverPolicy;
    overdraft.value = p.allowMainOverdraft;
    fallback.value = p.refillFallbackSavings;
    missed.value = p.missedPolicy;
    countDirect.value = p.countDirectExpense;
  }

  Future<void> _loadPending() async {
    final m = <String, BudgetPlan>{};
    for (final p in core.pockets) {
      final next = await core.engine.pendingPlanFor(p.code);
      if (next != null) m[p.code] = next;
    }
    pending.assignAll(m);
  }

  /// Simpan aturan bersama ke semua jatah (langsung berlaku).
  Future<void> saveRules() async {
    await core.engine.updateSharedRules(
      boundaryHour: boundary.value,
      leftoverPolicy: leftover.value,
      refillFallbackSavings: fallback.value,
      allowMainOverdraft: overdraft.value,
      missedPolicy: missed.value,
      countDirectExpense: countDirect.value,
    );
    await core.refresh(roll: false);
  }

  void setRule<T>(Rx<T> rule, T value) {
    rule.value = value;
    saveRules();
  }

  Future<void> setCategoryPocket(String categoryId, String? pocket) async {
    await core.engine.setCategoryPocket(categoryId, pocket);
    await core.refresh(roll: false);
  }
}

const _types = {
  'daily': 'Harian',
  'weekly': 'Mingguan',
  'monthly': 'Bulanan',
  'custom_days': 'Custom',
};
const _days = ['Senin', 'Selasa', 'Rabu', 'Kamis', 'Jumat', 'Sabtu', 'Minggu'];
const _leftover = [
  ChoiceOption('to_savings', 'Pindah ke Tabungan',
      'Sisa jatah otomatis ditabung di akhir periode'),
  ChoiceOption('carryover', 'Lanjut ke periode berikutnya',
      'Sisa tetap di jatah dan menambah periode berikutnya'),
  ChoiceOption('burn', 'Hangus', 'Sisa dihapus agar disiplin tiap periode'),
];
const _missed = [
  ChoiceOption('process_all', 'Proses semua',
      'Setiap periode yang terlewat diisi dan ditutup berurutan'),
  ChoiceOption('skip_to_current', 'Langsung ke sekarang',
      'Lewati periode lama, modal tidak dipotong'),
];

String _labelOf(List<ChoiceOption<String>> o, String v) =>
    o.firstWhere((x) => x.value == v, orElse: () => o.first).label;

/// "Harian · Rp30.000", "Mingguan (mulai Senin) · Rp200.000", dst.
String planSummary(BudgetPlan p) {
  final type = switch (p.type) {
    'weekly' => 'Mingguan',
    'monthly' => 'Bulanan',
    'custom_days' => 'Tiap ${p.customDays ?? 0} hari',
    _ => 'Harian',
  };
  return '$type · ${Money.fmt(p.amount)}';
}

class PlanPage extends StatelessWidget {
  const PlanPage({super.key});

  @override
  Widget build(BuildContext context) {
    final p = Get.find<PlanController>();
    final core = p.core;
    final c = AppColors.of(context);

    Widget switchTile(
            RxBool v, IconData icon, Color tint, String title, String sub) =>
        Obx(() => SettingsTile(
              icon: icon,
              tint: tint,
              title: title,
              subtitle: sub,
              trailing: Switch.adaptive(
                  value: v.value, onChanged: (x) => p.setRule(v, x)),
              onTap: () => p.setRule(v, !v.value),
            ));

    Widget choiceTile(RxString v, IconData icon, Color tint, String title,
            List<ChoiceOption<String>> opts) =>
        Obx(() => SettingsTile(
              icon: icon,
              tint: tint,
              title: title,
              subtitle: _labelOf(opts, v.value),
              onTap: () async {
                final r = await showChoiceSheet<String>(
                    title: title, selected: v.value, options: opts);
                if (r != null) p.setRule(v, r);
              },
            ));

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        title: const Text('Pengaturan Jatah'),
        backgroundColor: c.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          // ── Daftar jatah ──
          Obx(() {
            core.tick.value;
            final pockets = core.pockets;
            return SettingsGroup(
              label: 'Jatah aktif',
              footer: pockets.length > 1
                  ? 'Tiap jatah diisi dari Utama sesuai jadwalnya. Pengeluaran '
                      'dibebankan ke jatah sesuai kategori, bisa diganti saat mencatat.'
                  : 'Tambah jatah lain, mis. Harian untuk makan + Bulanan untuk kos.',
              children: [
                for (final pk in pockets)
                  SettingsTile(
                    icon: pk.meta.icon,
                    tint: pk.meta.color,
                    title: pk.name,
                    subtitle: p.pending.containsKey(pk.code)
                        ? '${planSummary(pk.plan)} → ${Money.fmt(p.pending[pk.code]!.amount)} periode depan'
                        : planSummary(pk.plan),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      MoneyText(pk.balance,
                          short: true,
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: c.textSecondary)),
                      Icon(Icons.chevron_right_rounded,
                          size: 20, color: c.textMuted),
                    ]),
                    onTap: () => Get.toNamed('/settings/plan/edit',
                        arguments: {'code': pk.code}),
                  ),
                SettingsTile(
                  icon: Icons.add_rounded,
                  tint: c.accent,
                  title: 'Tambah jatah',
                  onTap: () => Get.toNamed('/settings/plan/edit',
                      arguments: <String, String>{}),
                ),
              ],
            );
          }),

          // ── Kategori → jatah (hanya bila >1 jatah) ──
          Obx(() {
            if (core.pockets.length < 2) return const SizedBox.shrink();
            final mapped = core
                .categoriesFor('expense')
                .where((x) =>
                    core.pocketOf(x['default_wallet'] as String?) != null)
                .length;
            return SettingsGroup(
              label: 'Pembebanan',
              children: [
                SettingsTile(
                  icon: Icons.alt_route_rounded,
                  tint: const Color(0xFF0EA5E9),
                  title: 'Kategori → jatah',
                  subtitle: mapped == 0
                      ? 'Semua ke ${core.pockets.first.name}'
                      : '$mapped kategori diatur',
                  onTap: () => Get.to(() => const _CategoryMappingPage()),
                ),
              ],
            );
          }),

          // ── Aturan bersama ──
          SettingsGroup(
            label: 'Aturan semua jatah',
            footer:
                'Urutan dana saat belanja: jatah terpilih → Tabungan → Utama. '
                'Jatah lain tidak ikut terpakai.',
            children: [
              choiceTile(p.leftover, Icons.savings_outlined,
                  WalletMeta.savings.color, 'Sisa jatah', _leftover),
              switchTile(
                  p.fallback,
                  Icons.move_down_rounded,
                  WalletMeta.savings.color,
                  'Isi dari Tabungan',
                  'Saat Utama kurang untuk mengisi jatah'),
              switchTile(
                  p.overdraft,
                  Icons.account_balance_wallet_outlined,
                  c.danger,
                  'Utama boleh minus',
                  'Jika jatah & Tabungan sudah habis'),
              choiceTile(p.missed, Icons.history_rounded,
                  const Color(0xFF64748B), 'Periode terlewat', _missed),
              switchTile(
                  p.countDirect,
                  Icons.insights_rounded,
                  const Color(0xFF0EA5E9),
                  'Hitung di statistik',
                  'Belanja langsung dari Tabungan/Utama ikut dihitung'),
              Obx(() => SettingsTile(
                    icon: Icons.bedtime_outlined,
                    tint: const Color(0xFF6366F1),
                    title: 'Pergantian hari',
                    subtitle: 'Cocok kalau tidur lewat tengah malam',
                    trailing: StepperPill(
                        value: p.boundary.value,
                        min: 0,
                        max: 6,
                        format: (v) => '0$v:00',
                        onChanged: (v) => p.setRule(p.boundary, v)),
                  )),
            ],
          ),
        ],
      ),
    );
  }
}

/// Atur jatah default untuk tiap kategori pengeluaran.
class _CategoryMappingPage extends StatelessWidget {
  const _CategoryMappingPage();

  @override
  Widget build(BuildContext context) {
    final p = Get.find<PlanController>();
    final core = p.core;
    final c = AppColors.of(context);
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        title: const Text('Kategori → jatah'),
        backgroundColor: c.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      body: Obx(() {
        core.tick.value;
        final first = core.pockets.isEmpty ? null : core.pockets.first;
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            SettingsGroup(
              footer:
                  'Kategori tanpa pengaturan memakai ${first?.name ?? 'jatah pertama'}. '
                  'Saat mencatat, jatah tetap bisa diganti.',
              children: [
                for (final cat in core.categoriesFor('expense'))
                  () {
                    final pk = core.pocketOf(cat['default_wallet'] as String?);
                    final shown = pk ?? first;
                    return SettingsTile(
                      icon: iconFor(cat['icon'] as String),
                      tint: Color(cat['color'] as int),
                      title: cat['name'] as String,
                      subtitle: pk == null
                          ? '${shown?.name ?? '-'} (default)'
                          : pk.name,
                      onTap: () async {
                        final r = await showChoiceSheet<String>(
                          title: cat['name'] as String,
                          selected: pk?.code ?? '',
                          options: [
                            ChoiceOption('',
                                'Default (${first?.name ?? 'jatah pertama'})'),
                            for (final x in core.pockets)
                              ChoiceOption(x.code, x.name, planSummary(x.plan)),
                          ],
                        );
                        if (r != null) {
                          await p.setCategoryPocket(
                              cat['id'] as String, r.isEmpty ? null : r);
                        }
                      },
                    );
                  }(),
              ],
            ),
          ],
        );
      }),
    );
  }
}

// ═════════════════════════ Tambah / ubah satu jatah ═════════════════════════

class PocketEditController extends GetxController {
  PocketEditController(this.code);

  /// null = tambah jatah baru.
  final String? code;
  final core = Get.find<CoreController>();
  final nameCtrl = TextEditingController();
  final type = 'daily'.obs;
  final amount = 30000.obs;
  final amountCtrl = TextEditingController();
  final customDays = 7.obs;
  final weekStart = 1.obs;
  final anchorDay = 1.obs;
  final startNow = false.obs;
  final saving = false.obs;

  bool get isNew => code == null;
  Pocket? get pocket => core.pocketOf(code);

  @override
  void onInit() {
    super.onInit();
    final p = pocket?.plan;
    if (p != null) {
      type.value = p.type;
      amount.value = p.amount;
      customDays.value = p.customDays ?? 7;
      weekStart.value = p.weekStartDay;
      anchorDay.value = p.anchorDay ?? 1;
      nameCtrl.text = p.name ?? '';
    } else {
      // Jatah kedua biasanya untuk periode lain: sarankan tipe yang belum ada.
      final used = {for (final x in core.pockets) x.plan.type};
      final t = ['daily', 'weekly', 'monthly']
          .firstWhere((x) => !used.contains(x), orElse: () => 'daily');
      type.value = t;
      amount.value = _preset[t]!;
      startNow.value = true;
    }
    amountCtrl.text = Money.fmt(amount.value, symbol: false);
    anchorDay.value = anchorDay.value.clamp(1, 31).toInt();
  }

  static const _preset = {
    'daily': 30000,
    'weekly': 200000,
    'monthly': 800000,
    'custom_days': 200000
  };
  void setType(String t) {
    type.value = t;
    amount.value = _preset[t]!;
    amountCtrl.text = Money.fmt(amount.value, symbol: false);
  }

  void setAmount(int v) {
    amount.value = v;
    amountCtrl.text = Money.fmt(v, symbol: false);
  }

  /// Jumlah hari per periode (perkiraan untuk bulanan) — untuk info "≈ per hari".
  int get periodDays => switch (type.value) {
        'weekly' => 7,
        'monthly' => 30,
        'custom_days' => customDays.value,
        _ => 1,
      };

  BudgetPlan? get _shared => core.plan.value;
  int get _boundary => _shared?.boundaryHour ?? 0;
  DateTime get _eff => effectiveDate(DateTime.now(), _boundary);

  PlanInput get input {
    final s = _shared;
    return PlanInput(
      type: type.value,
      amount: amount.value,
      name: nameCtrl.text.trim(),
      customDays: type.value == 'custom_days' ? customDays.value : null,
      anchorDay: type.value == 'monthly' ? anchorDay.value : null,
      anchorDate: _eff,
      weekStartDay: weekStart.value,
      // Aturan bersama ikut jatah yang ada.
      boundaryHour: _boundary,
      leftoverPolicy: s?.leftoverPolicy ?? 'to_savings',
      refillFallbackSavings: s?.refillFallbackSavings ?? false,
      allowMainOverdraft: s?.allowMainOverdraft ?? false,
      missedPolicy: s?.missedPolicy ?? 'process_all',
      countDirectExpense: s?.countDirectExpense ?? true,
    );
  }

  /// Ada perubahan selain nama? (nama diganti langsung tanpa versi baru)
  bool get scheduleChanged {
    final p = pocket?.plan;
    if (p == null) return true;
    return p.type != type.value ||
        p.amount != amount.value ||
        (type.value == 'custom_days' && p.customDays != customDays.value) ||
        (type.value == 'weekly' && p.weekStartDay != weekStart.value) ||
        (type.value == 'monthly' && p.anchorDay != anchorDay.value);
  }

  /// Preview 3 periode (FR-M08, langkah 10).
  List<PeriodSpec> get preview {
    final now = startNow.value || isNew;
    final anchor = now ? _eff : (pocket?.period?.endDate ?? _eff);
    final plan = input.toPlan(anchor);
    var spec = PeriodCalc.containing(plan, anchor);
    if (spec.start.isBefore(anchor)) spec = spec.withStart(anchor);
    final out = [spec];
    for (var i = 0; i < 2; i++) {
      out.add(PeriodCalc.next(plan, out.last));
    }
    return out;
  }

  String get simulation {
    final refill = amount.value < core.main.value
        ? amount.value
        : (core.main.value < 0 ? 0 : core.main.value);
    if (isNew) {
      return 'Jatah baru langsung aktif: diisi ${Money.fmt(refill)} dari Utama sekarang.';
    }
    if (!startNow.value) {
      return 'Perubahan aktif mulai periode berikutnya. Periode berjalan tidak disentuh.';
    }
    final left = pocket?.balance ?? 0;
    final leftover = _shared?.leftoverPolicy ?? 'to_savings';
    final sweep = leftover == 'to_savings'
        ? 'sisa ${Money.fmt(left)} → Tabungan'
        : (leftover == 'burn'
            ? 'sisa ${Money.fmt(left)} hangus'
            : 'sisa ${Money.fmt(left)} tetap di jatah');
    return 'Jika diterapkan sekarang: $sweep, isi ${Money.fmt(refill)} dari Utama.';
  }

  Future<void> save() async {
    if (amount.value < 1) {
      AppToast.error('Nominal minimal Rp1.');
      return;
    }
    if (isNew) {
      final ok = await confirmDialog('Tambah jatah?', simulation, ok: 'Tambah');
      if (!ok) return;
    } else if (scheduleChanged) {
      final changedType = pocket?.plan.type != type.value;
      final ok = await confirmDialog(
          changedType ? 'Ganti tipe periode?' : 'Terapkan perubahan?',
          startNow.value
              ? 'Periode berjalan ditutup sekarang. $simulation'
              : 'Mulai periode berikutnya. Histori lama tetap utuh.',
          ok: 'Terapkan');
      if (!ok) return;
    }
    saving.value = true;
    try {
      if (isNew) {
        await core.engine.addPocket(input);
      } else {
        if ((pocket?.plan.name ?? '') != nameCtrl.text.trim()) {
          await core.engine.renamePocket(code!, nameCtrl.text);
        }
        if (scheduleChanged) {
          await core.engine
              .changePlan(input, startNow: startNow.value, walletCode: code!);
        }
      }
      await core.refresh();
      Get.back();
      AppToast.success(isNew
          ? 'Jatah ditambahkan'
          : (!scheduleChanged
              ? 'Tersimpan'
              : (startNow.value
                  ? 'Jatah baru aktif'
                  : 'Perubahan dijadwalkan')));
    } catch (e) {
      AppToast.error('$e');
    } finally {
      saving.value = false;
    }
  }

  Future<void> remove() async {
    final pk = pocket;
    if (pk == null) return;
    final ok = await confirmDialog(
        'Hapus jatah ${pk.name}?',
        'Sisa saldo ${Money.fmt(pk.balance)} dipindah ke Tabungan. '
            'Kategori yang memakai jatah ini kembali ke default. Riwayat tetap tersimpan.',
        ok: 'Hapus',
        danger: true);
    if (!ok) return;
    try {
      await core.engine.removePocket(pk.code);
      await core.refresh();
      Get.back();
      AppToast.info('Jatah ${pk.name} dihapus');
    } catch (e) {
      AppToast.error('$e');
    }
  }

  @override
  void onClose() {
    amountCtrl.dispose();
    nameCtrl.dispose();
    super.onClose();
  }
}

class PocketEditPage extends StatelessWidget {
  const PocketEditPage({super.key});

  @override
  Widget build(BuildContext context) {
    final p = Get.find<PocketEditController>();
    final c = AppColors.of(context);
    const noBorder = OutlineInputBorder(
        borderSide: BorderSide.none,
        borderRadius: BorderRadius.all(Radius.circular(14)));

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        title:
            Text(p.isNew ? 'Jatah baru' : 'Ubah ${p.pocket?.name ?? 'jatah'}'),
        backgroundColor: c.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          // ── Hero: nama, tipe periode, nominal ──
          Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: c.border),
            ),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(
                controller: p.nameCtrl,
                textCapitalization: TextCapitalization.sentences,
                maxLength: 30,
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: c.textPrimary),
                decoration: InputDecoration(
                  hintText: 'Nama jatah (mis. Makan, Bensin, Kos)',
                  hintStyle: TextStyle(color: c.textMuted),
                  counterText: '',
                  filled: true,
                  fillColor: c.surfaceAlt,
                  isDense: true,
                  prefixIcon: Icon(Icons.label_outline_rounded,
                      size: 20, color: c.textMuted),
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  border: noBorder,
                  enabledBorder: noBorder,
                  focusedBorder: noBorder.copyWith(
                      borderSide: BorderSide(color: c.accent, width: 1.4)),
                ),
              ),
              const SizedBox(height: 14),
              Obx(() => SegmentedPicker<String>(
                    value: p.type.value,
                    onChanged: p.setType,
                    labels: _types,
                    expand: true,
                  )),
              const SizedBox(height: 18),
              Text('Nominal per periode',
                  style: TextStyle(fontSize: 12.5, color: c.textMuted)),
              AmountField(
                  controller: p.amountCtrl,
                  autofocus: false,
                  onChanged: (v) => p.amount.value = v),
              Obx(() {
                final days = p.periodDays;
                return Text(
                    days <= 1
                        ? 'Diisi dari Utama setiap hari'
                        : '≈ ${Money.fmt((p.amount.value / days).round())} per hari · diisi dari Utama',
                    style: TextStyle(fontSize: 12.5, color: c.textMuted));
              }),
              const SizedBox(height: 12),
              Obx(() => QuickChips(
                  values: switch (p.type.value) {
                    'weekly' => const [150000, 200000, 300000, 500000],
                    'monthly' => const [500000, 800000, 1500000, 3000000],
                    'custom_days' => const [100000, 200000, 300000],
                    _ => const [20000, 30000, 50000, 75000],
                  },
                  onTap: p.setAmount)),
            ]),
          ),

          // ── Jadwal periode ──
          Obx(() {
            final t = p.type.value;
            if (t == 'daily') return const SizedBox.shrink();
            return SettingsGroup(label: 'Jadwal', children: [
              if (t == 'weekly')
                SettingsTile(
                  icon: Icons.calendar_view_week_rounded,
                  tint: WalletMeta.allowance.color,
                  title: 'Minggu dimulai',
                  subtitle: _days[p.weekStart.value - 1],
                  onTap: () async {
                    final r = await showChoiceSheet<int>(
                      title: 'Minggu dimulai',
                      selected: p.weekStart.value,
                      options: [
                        for (var i = 0; i < 7; i++)
                          ChoiceOption(i + 1, _days[i]),
                      ],
                    );
                    if (r != null) p.weekStart.value = r;
                  },
                ),
              if (t == 'monthly')
                SettingsTile(
                  icon: Icons.event_rounded,
                  tint: WalletMeta.allowance.color,
                  title: 'Tanggal mulai',
                  subtitle: 'Bulan pendek memakai tanggal terakhir',
                  trailing: StepperPill(
                      value: p.anchorDay.value,
                      min: 1,
                      max: 31,
                      format: (v) => 'Tgl $v',
                      onChanged: (v) => p.anchorDay.value = v),
                ),
              if (t == 'custom_days')
                SettingsTile(
                  icon: Icons.date_range_rounded,
                  tint: WalletMeta.allowance.color,
                  title: 'Panjang periode',
                  trailing: StepperPill(
                      value: p.customDays.value,
                      min: 2,
                      max: 90,
                      format: (v) => '$v hari',
                      onChanged: (v) => p.customDays.value = v),
                ),
            ]);
          }),

          // ── Mulai berlaku + preview ──
          SettingsGroup(label: 'Mulai berlaku', children: [
            if (!p.isNew)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Obx(() => SegmentedPicker<bool>(
                      value: p.startNow.value,
                      onChanged: (v) => p.startNow.value = v,
                      labels: const {
                        false: 'Periode berikutnya',
                        true: 'Sekarang',
                      },
                      expand: true,
                    )),
              ),
            Obx(() {
              p.type.value;
              p.weekStart.value;
              p.anchorDay.value;
              p.customDays.value;
              p.startNow.value;
              final amount = p.amount.value;
              final specs = p.preview;
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                child: Column(children: [
                  for (var i = 0; i < specs.length; i++)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: i == 0 ? c.accent : c.border,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                              specs[i].end.difference(specs[i].start).inDays <=
                                      1
                                  ? fmtDate(specs[i].start)
                                  : '${fmtShort(specs[i].start)} – ${fmtShort(addDays(specs[i].end, -1))}',
                              style: TextStyle(
                                  fontSize: 14,
                                  color: i == 0
                                      ? c.textPrimary
                                      : c.textSecondary)),
                        ),
                        MoneyText(amount,
                            style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: c.textPrimary)),
                      ]),
                    ),
                ]),
              );
            }),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
            child: Obx(() {
              p.startNow.value;
              p.amount.value;
              return Text(p.simulation,
                  style:
                      TextStyle(fontSize: 12, height: 1.4, color: c.textMuted));
            }),
          ),

          // ── Hapus (bila bukan satu-satunya jatah) ──
          if (!p.isNew && p.core.pockets.length > 1)
            SettingsGroup(children: [
              SettingsTile(
                icon: Icons.delete_outline_rounded,
                tint: c.danger,
                title: 'Hapus jatah ini',
                danger: true,
                onTap: p.remove,
              ),
            ]),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Obx(() => FilledButton(
                onPressed: p.saving.value ? null : p.save,
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  backgroundColor: c.accent,
                  foregroundColor:
                      Theme.of(context).brightness == Brightness.dark
                          ? const Color(0xFF0B0F14)
                          : Colors.white,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16)),
                ),
                child: Text(
                    p.saving.value
                        ? 'Menyimpan…'
                        : (p.isNew ? 'Tambah jatah' : 'Simpan'),
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w600)),
              )),
        ),
      ),
    );
  }
}
