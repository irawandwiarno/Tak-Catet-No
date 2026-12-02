import 'package:jatah/app/imports.dart';

class PlanController extends GetxController {
  final core = Get.find<CoreController>();
  final type = 'daily'.obs;
  final amount = 30000.obs;
  final amountCtrl = TextEditingController();
  final customDays = 7.obs;
  final weekStart = 1.obs;
  final anchorDay = 1.obs;
  final boundary = 0.obs;
  final leftover = 'to_savings'.obs;
  final overdraft = false.obs;
  final fallback = false.obs;
  final missed = 'process_all'.obs;
  final countDirect = true.obs;
  final startNow = false.obs;
  final saving = false.obs;

  @override
  void onInit() {
    super.onInit();
    final p = core.plan.value;
    if (p != null) {
      type.value = p.type;
      amount.value = p.amount;
      customDays.value = p.customDays ?? 7;
      weekStart.value = p.weekStartDay;
      anchorDay.value = p.anchorDay ?? 1;
      boundary.value = p.boundaryHour;
      leftover.value = p.leftoverPolicy;
      overdraft.value = p.allowMainOverdraft;
      fallback.value = p.refillFallbackSavings;
      missed.value = p.missedPolicy;
      countDirect.value = p.countDirectExpense;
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

  DateTime get _eff => effectiveDate(DateTime.now(), boundary.value);

  PlanInput get input => PlanInput(
        type: type.value,
        amount: amount.value,
        customDays: type.value == 'custom_days' ? customDays.value : null,
        anchorDay: type.value == 'monthly' ? anchorDay.value : null,
        anchorDate: _eff,
        weekStartDay: weekStart.value,
        boundaryHour: boundary.value,
        leftoverPolicy: leftover.value,
        refillFallbackSavings: fallback.value,
        allowMainOverdraft: overdraft.value,
        missedPolicy: missed.value,
        countDirectExpense: countDirect.value,
      );

  /// Preview 3 periode berikutnya (FR-M08, langkah 10).
  List<PeriodSpec> get preview {
    final anchor = startNow.value ? _eff : (core.period.value?.endDate ?? _eff);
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
    final left = core.allowance.value;
    final refill = amount.value < core.main.value
        ? amount.value
        : (core.main.value < 0 ? 0 : core.main.value);
    if (!startNow.value) {
      return 'Perubahan aktif mulai periode berikutnya. Periode berjalan tidak disentuh.';
    }
    final sweep = leftover.value == 'to_savings'
        ? 'sisa ${Money.fmt(left)} → Tabungan'
        : (leftover.value == 'burn'
            ? 'sisa ${Money.fmt(left)} hangus'
            : 'sisa ${Money.fmt(left)} tetap di Jatah');
    return 'Jika diterapkan sekarang: $sweep, refill ${Money.fmt(refill)} dari Utama.';
  }

  Future<void> save() async {
    if (amount.value < 1) {
      AppToast.error('Nominal minimal Rp1.');
      return;
    }
    final changedType = core.plan.value?.type != type.value;
    final ok = await confirmDialog(
        changedType ? 'Ganti tipe periode?' : 'Terapkan perubahan?',
        startNow.value
            ? 'Periode berjalan ditutup sekarang. $simulation'
            : 'Mulai periode berikutnya. Histori lama tetap utuh.',
        ok: 'Terapkan');
    if (!ok) return;
    saving.value = true;
    try {
      await core.engine.changePlan(input, startNow: startNow.value);
      await core.refresh();
      Get.back();
      AppToast.success(
          startNow.value ? 'Jatah baru aktif' : 'Perubahan dijadwalkan');
    } catch (e) {
      AppToast.error('$e');
    } finally {
      saving.value = false;
    }
  }

  @override
  void onClose() {
    amountCtrl.dispose();
    super.onClose();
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
      'Sisa tetap di Jatah dan menambah periode berikutnya'),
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

class PlanPage extends StatelessWidget {
  const PlanPage({super.key});

  @override
  Widget build(BuildContext context) {
    final p = Get.find<PlanController>();
    final c = AppColors.of(context);

    Widget switchTile(
            RxBool v, IconData icon, Color tint, String title, String sub) =>
        Obx(() => SettingsTile(
              icon: icon,
              tint: tint,
              title: title,
              subtitle: sub,
              trailing: Switch.adaptive(
                  value: v.value, onChanged: (x) => v.value = x),
              onTap: () => v.toggle(),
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
                if (r != null) v.value = r;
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
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          // ── Hero: tipe periode + nominal ──
          Container(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: c.border),
            ),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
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

          // ── Periode ──
          Obx(() => SettingsGroup(label: 'Periode', children: [
                if (p.type.value == 'weekly')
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
                if (p.type.value == 'monthly')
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
                if (p.type.value == 'custom_days')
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
                SettingsTile(
                  icon: Icons.bedtime_outlined,
                  tint: const Color(0xFF6366F1),
                  title: 'Pergantian hari',
                  subtitle: 'Cocok kalau tidur lewat tengah malam',
                  trailing: StepperPill(
                      value: p.boundary.value,
                      min: 0,
                      max: 6,
                      format: (v) => '0$v:00',
                      onChanged: (v) => p.boundary.value = v),
                ),
              ])),

          // ── Aturan dana ──
          SettingsGroup(
            label: 'Aturan',
            footer: 'Urutan dana saat belanja: Jatah → Tabungan → Utama.',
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
                  'Jika Jatah & Tabungan sudah habis'),
              choiceTile(p.missed, Icons.history_rounded,
                  const Color(0xFF64748B), 'Periode terlewat', _missed),
              switchTile(
                  p.countDirect,
                  Icons.insights_rounded,
                  const Color(0xFF0EA5E9),
                  'Hitung di statistik',
                  'Belanja langsung dari Tabungan/Utama ikut dihitung'),
            ],
          ),

          // ── Mulai berlaku + preview ──
          SettingsGroup(label: 'Mulai berlaku', children: [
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
              // Daftarkan dependensi reaktif yang dipakai preview.
              p.type.value;
              p.weekStart.value;
              p.anchorDay.value;
              p.customDays.value;
              p.boundary.value;
              final amount = p.amount.value;
              final specs = p.preview;
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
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
              p.leftover.value;
              p.amount.value;
              return Text(p.simulation,
                  style:
                      TextStyle(fontSize: 12, height: 1.4, color: c.textMuted));
            }),
          ),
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
                child: Text(p.saving.value ? 'Menyimpan…' : 'Terapkan',
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w600)),
              )),
        ),
      ),
    );
  }
}
