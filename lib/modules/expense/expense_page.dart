import 'package:jatah/app/imports.dart';
import 'package:jatah/modules/wallets/wallets_page.dart';
import 'package:uuid/uuid.dart';

class ExpenseController extends GetxController {
  final core = Get.find<CoreController>();
  final amountCtrl = TextEditingController();
  final noteCtrl = TextEditingController();
  final amount = 0.obs;

  /// auto (jatah → Tabungan → Utama) | pocket (jatah terpilih saja) | savings | main
  final source = 'auto'.obs;
  final categoryId = 'c_food'.obs;

  /// Jatah yang dibebani. Mengikuti default kategori sampai user memilih sendiri.
  final pocket = RxnString();
  bool _pocketPicked = false;
  final date = Rx<DateTime>(dOnly(DateTime.now()));
  final saving = false.obs;
  final fromAi = false.obs;
  String? editTxId;
  String _idem = const Uuid().v4();
  String _origSource = 'manual';

  @override
  void onInit() {
    super.onInit();
    final a = (Get.arguments is Map) ? Get.arguments as Map : const {};
    if (a['amount'] != null) {
      amount.value = a['amount'] as int;
      amountCtrl.text = Money.fmt(amount.value, symbol: false);
    }
    if (a['categoryId'] != null) categoryId.value = a['categoryId'] as String;
    if (a['note'] != null) noteCtrl.text = a['note'] as String;
    if (a['source'] != null) _applySource(a['source'] as String);
    if (a['pocket'] != null && core.pocketOf(a['pocket'] as String) != null) {
      pocket.value = a['pocket'] as String;
      _pocketPicked = true;
    }
    if (a['date'] != null) date.value = dOnly(a['date'] as DateTime);
    editTxId = a['editTxId'] as String?;
    fromAi.value = a['fromAi'] == true;
    _origSource = fromAi.value ? 'ai' : 'manual';
    _followCategory();
    () async {
      if (a['categoryId'] == null) {
        final last = await core.engine.getSetting('last_used_category_id');
        if (last != null) setCategory(last);
      }
      if (a['source'] == null) {
        final def = await core.engine.getSetting('default_expense_source');
        if (def != null)
          source.value = def == 'pocket' || def == 'allowance'
              ? 'pocket'
              : (def == 'savings' || def == 'main' ? def : 'auto');
      }
    }();
  }

  /// Sumber dari argumen lama: kode dompet jatah → 'pocket' + pilih jatahnya.
  void _applySource(String s) {
    if (isPocket(s)) {
      source.value = 'pocket';
      if (core.pocketOf(s) != null) {
        pocket.value = s;
        _pocketPicked = true;
      }
    } else {
      source.value = (s == 'savings' || s == 'main') ? s : 'auto';
    }
  }

  void setCategory(String id) {
    categoryId.value = id;
    _followCategory();
  }

  void pickPocket(String code) {
    pocket.value = code;
    _pocketPicked = true;
  }

  /// Jatah mengikuti default kategori (bila user belum memilih sendiri).
  void _followCategory() {
    if (_pocketPicked && core.pocketOf(pocket.value) != null) return;
    final cat = core.categoryById(categoryId.value);
    final def = core.pocketOf(cat?['default_wallet'] as String?);
    pocket.value =
        def?.code ?? (core.pockets.isEmpty ? null : core.pockets.first.code);
  }

  Pocket? get selectedPocket => core.pocketOf(pocket.value);

  @override
  void onClose() {
    amountCtrl.dispose();
    noteCtrl.dispose();
    super.onClose();
  }

  /// Dompet tujuan untuk mode single (null = auto).
  String? get _singleWallet => switch (source.value) {
        'pocket' => pocket.value,
        'savings' || 'main' => source.value,
        _ => null,
      };

  AllocationResult? get preview {
    final pk = selectedPocket;
    if (pk == null || amount.value < 1) return null;
    final target = _singleWallet;
    return allocate(
      amount: amount.value,
      single: target != null,
      targetWallet: target,
      balances: {
        for (final p in core.pockets) p.code: p.balance,
        'savings': core.savings.value,
        'main': core.main.value,
      },
      order: pk.plan.fundingOrderOn(
          effectiveDate(occurredAt, pk.plan.boundaryHour),
          pk.period?.startDate),
      allowMainOverdraft: pk.plan.allowMainOverdraft,
      savingsAbsorbs: core.savingsMinus.value && target == null,
    );
  }

  void setAmount(int v) {
    amount.value = v;
    amountCtrl.text = Money.fmt(v, symbol: false);
    amountCtrl.selection =
        TextSelection.collapsed(offset: amountCtrl.text.length);
  }

  bool get valid {
    final p = preview;
    return amount.value >= 1 && p != null && !p.isShortage;
  }

  DateTime get occurredAt {
    final d = date.value;
    final today = dOnly(DateTime.now());
    return d == today ? DateTime.now() : DateTime(d.year, d.month, d.day, 12);
  }

  Future<void> pickDate() async {
    final plan = core.plan.value;
    final first = plan == null
        ? DateTime(2020)
        : dOnly(DateTime.fromMillisecondsSinceEpoch(plan.startAt));
    final d = await showDatePicker(
        context: Get.context!,
        initialDate: date.value,
        firstDate: first,
        lastDate: dOnly(DateTime.now()));
    if (d != null) date.value = d;
  }

  Future<void> save({bool again = false}) async {
    if (saving.value || !valid) return;
    saving.value = true;
    try {
      final target = _singleWallet;
      final draft = ExpenseDraft(
        amount: amount.value,
        categoryId: categoryId.value,
        note: noteCtrl.text.trim().isEmpty ? null : noteCtrl.text.trim(),
        mode: target != null ? 'single' : 'auto',
        walletCode: target,
        pocket: pocket.value,
        occurredAt: occurredAt,
        source: _origSource,
        idempotencyKey: _idem,
      );
      final res = editTxId != null
          ? await core.engine.editExpense(editTxId!, draft)
          : await core.engine.postExpense(draft);
      if (!res.ok) {
        await _shortage(res.shortage);
        return;
      }
      await core.engine.setSetting('last_used_category_id', categoryId.value);
      await core.engine.setSetting('default_expense_source', source.value);
      await core.refresh(roll: false);
      HapticFeedback.lightImpact();
      final txId = res.txId!;
      if (again) {
        amount.value = 0;
        amountCtrl.clear();
        noteCtrl.clear();
        _idem = const Uuid().v4();
      } else {
        Get.back();
      }
      final pk = selectedPocket;
      AppToast.success(
          pk == null
              ? 'Tercatat'
              : 'Tercatat · Sisa ${pk.name} ${Money.fmt(pk.balance)}',
          actionLabel: 'Urungkan', onAction: () async {
        try {
          await core.engine.voidTx(txId, reason: 'Diurungkan');
          await core.refresh(roll: false);
          AppToast.info('Transaksi diurungkan');
        } catch (e) {
          AppToast.error('$e');
        }
      });
    } catch (e) {
      AppToast.error('$e');
    } finally {
      saving.value = false;
    }
  }

  Future<void> _shortage(int short) async {
    final c = AppColors.of(Get.context!);
    final r = await showAppSheet<String>(
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Dana kurang ${Money.fmt(short)}',
          style: TextStyle(
              fontSize: 18, fontWeight: FontWeight.w700, color: c.textPrimary)),
      const SizedBox(height: 4),
      Text('Saldo dompet yang dipakai tidak cukup untuk pengeluaran ini.',
          style: TextStyle(fontSize: 13, color: c.textSecondary)),
      SettingsGroup(children: [
        SettingsTile(
            icon: Icons.add_rounded,
            tint: WalletMeta.main.color,
            title: 'Tambah modal',
            subtitle: 'Isi saldo Utama',
            onTap: () => Get.back(result: 'add')),
        SettingsTile(
            icon: Icons.swap_horiz_rounded,
            tint: WalletMeta.savings.color,
            title: 'Pindahkan dana',
            subtitle: 'Transfer dari dompet lain',
            onTap: () => Get.back(result: 'transfer')),
        SettingsTile(
            icon: Icons.edit_outlined,
            tint: c.textMuted,
            title: 'Ubah nominal',
            onTap: () => Get.back()),
      ]),
    ]));
    if (r == 'add') showAdjustSheet(wallet: 'main', direction: 'in');
    if (r == 'transfer') showTransferSheet();
  }
}

/// Pilihan jatah horizontal: titik warna, nama, sisa saldo.
class PocketPicker extends StatelessWidget {
  const PocketPicker(
      {super.key,
      required this.pockets,
      required this.selected,
      required this.onPick});
  final List<Pocket> pockets;
  final String? selected;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return SizedBox(
      height: 58,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: pockets.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final p = pockets[i];
          final on = p.code == selected;
          return GestureDetector(
            onTap: () => onPick(p.code),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.fromLTRB(12, 8, 14, 8),
              decoration: BoxDecoration(
                color: on ? p.meta.color.withValues(alpha: .12) : c.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                    color: on ? p.meta.color : c.border, width: on ? 1.5 : 1),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(p.meta.icon, size: 18, color: p.meta.color),
                const SizedBox(width: 8),
                Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(p.name,
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: c.textPrimary)),
                      MoneyText(p.balance,
                          short: true,
                          style: TextStyle(fontSize: 12, color: c.textMuted)),
                    ]),
              ]),
            ),
          );
        },
      ),
    );
  }
}

class ExpensePage extends StatelessWidget {
  const ExpensePage({super.key});

  @override
  Widget build(BuildContext context) {
    final e = Get.find<ExpenseController>();
    final core = e.core;
    final c = AppColors.of(context);
    final onAccent = c.onAccent;

    Widget label(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(4, 22, 4, 10),
          child: Text(t.toUpperCase(),
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: .8,
                  color: c.textMuted)),
        );

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        backgroundColor: c.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
            icon: const Icon(Icons.close_rounded),
            tooltip: 'Tutup',
            onPressed: () => Get.back()),
        title:
            Text(e.editTxId != null ? 'Ubah pengeluaran' : 'Catat pengeluaran'),
        actions: [
          Obx(() => e.fromAi.value
              ? Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: Row(children: [
                    Icon(Icons.auto_awesome_rounded, size: 14, color: c.accent),
                    const SizedBox(width: 4),
                    Text('dari AI',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: c.accent)),
                  ]))
              : const SizedBox.shrink())
        ],
      ),
      body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          children: [
            // ── Nominal besar di tengah ──
            const SizedBox(height: 8),
            _HeroAmount(e: e),
            const SizedBox(height: 12),
            _AmountPills(onTap: e.setAmount),

            // ── Kategori: ikon bulat ──
            label('Kategori'),
            Obx(() {
              final cats = core.categoriesFor('expense');
              final sel = e.categoryId.value;
              return GridView.count(
                crossAxisCount: 4,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 6,
                crossAxisSpacing: 4,
                childAspectRatio: .9,
                children: [
                  for (final cat in cats)
                    _CategoryItem(
                      icon: iconFor(cat['icon'] as String),
                      color: tinted(Color(cat['color'] as int)),
                      name: cat['name'] as String,
                      selected: sel == cat['id'],
                      onTap: () => e.setCategory(cat['id'] as String),
                    ),
                ],
              );
            }),

            // ── Jatah yang dibebani (bila lebih dari satu) ──
            Obx(() {
              core.tick.value;
              if (core.pockets.length < 2) return const SizedBox.shrink();
              return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    label('Dibebankan ke'),
                    PocketPicker(
                      pockets: core.pockets,
                      selected: e.pocket.value,
                      onPick: e.pickPocket,
                    ),
                  ]);
            }),

            // ── Sumber dana + rincian ──
            label('Sumber dana'),
            Obx(() => SegmentedPicker<String>(
                  value: e.source.value,
                  onChanged: (v) => e.source.value = v,
                  labels: {
                    'auto': 'Auto',
                    'pocket': core.pockets.length > 1
                        ? (e.selectedPocket?.name ?? 'Jatah')
                        : 'Jatah',
                    'savings': 'Tabungan',
                    'main': 'Utama',
                  },
                  expand: true,
                )),
            const SizedBox(height: 10),
            Obx(() {
              core.tick.value;
              e.amount.value;
              e.source.value;
              e.pocket.value;
              return _FundingPreview(e: e);
            }),

            // ── Detail: tanggal & catatan ──
            label('Detail'),
            Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: c.border),
              ),
              child: Column(children: [
                Obx(() {
                  final d = e.date.value;
                  final today = dOnly(DateTime.now());
                  final text = d == today
                      ? 'Hari ini'
                      : (d == addDays(today, -1) ? 'Kemarin' : fmtDate(d));
                  return InkWell(
                    onTap: () => _pickDate(e),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                      child: Row(children: [
                        Icon(Icons.calendar_today_rounded,
                            size: 19, color: c.textMuted),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text('Tanggal',
                              style: TextStyle(
                                  fontSize: 15, color: c.textPrimary)),
                        ),
                        Text(text,
                            style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: c.textSecondary)),
                        Icon(Icons.keyboard_arrow_down_rounded,
                            color: c.textMuted),
                      ]),
                    ),
                  );
                }),
                Divider(height: 1, thickness: 1, color: c.border),
                TextField(
                  controller: e.noteCtrl,
                  maxLength: 200,
                  maxLines: 1,
                  textCapitalization: TextCapitalization.sentences,
                  style: TextStyle(fontSize: 15, color: c.textPrimary),
                  decoration: InputDecoration(
                    hintText: 'Catatan (mis. makan siang di warung)',
                    hintStyle: TextStyle(color: c.textMuted),
                    counterText: '',
                    prefixIcon:
                        Icon(Icons.notes_rounded, size: 20, color: c.textMuted),
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ]),
            ),
          ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Obx(() {
            core.tick.value;
            e.amount.value;
            e.source.value;
            e.pocket.value;
            final ok = e.valid && !e.saving.value;
            final amt = e.amount.value;
            return Row(children: [
              if (e.editTxId == null) ...[
                TextButton(
                  onPressed: ok ? () => e.save(again: true) : null,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 52),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    foregroundColor: c.textSecondary,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16)),
                  ),
                  child: const Text('Simpan & lagi',
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: FilledButton(
                  onPressed: ok ? () => e.save() : null,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    backgroundColor: c.accent,
                    foregroundColor: onAccent,
                    disabledBackgroundColor: c.surfaceAlt,
                    disabledForegroundColor: c.textMuted,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16)),
                  ),
                  child: Text(
                      e.saving.value
                          ? 'Menyimpan…'
                          : (amt < 1 ? 'Simpan' : 'Simpan ${Money.fmt(amt)}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w600)),
                ),
              ),
            ]);
          }),
        ),
      ),
    );
  }

  /// Hari ini / Kemarin / pilih tanggal lain.
  Future<void> _pickDate(ExpenseController e) async {
    final today = dOnly(DateTime.now());
    final d = e.date.value;
    final cur = d == today
        ? 'today'
        : (d == addDays(today, -1) ? 'yesterday' : 'other');
    final r = await showChoiceSheet<String>(
      title: 'Tanggal',
      selected: cur,
      options: [
        ChoiceOption('today', 'Hari ini', fmtDate(today)),
        ChoiceOption('yesterday', 'Kemarin', fmtDate(addDays(today, -1))),
        ChoiceOption(
            'other', 'Pilih tanggal…', cur == 'other' ? fmtDate(d) : null),
      ],
    );
    if (r == 'today') e.date.value = today;
    if (r == 'yesterday') e.date.value = addDays(today, -1);
    if (r == 'other') await e.pickDate();
  }
}

/// Input nominal besar di tengah + sisa jatah setelah transaksi.
class _HeroAmount extends StatelessWidget {
  const _HeroAmount({required this.e});
  final ExpenseController e;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    const style =
        TextStyle(fontSize: AppText.hero, fontWeight: FontWeight.w700);
    return Column(children: [
      // "Rp" kecil menempel di kiri angka; keduanya di tengah sebagai satu
      // kesatuan (IntrinsicWidth membuat field selebar isinya).
      Center(
          child: IntrinsicWidth(
              child: TextField(
        controller: e.amountCtrl,
        autofocus: e.amount.value == 0,
        keyboardType: TextInputType.number,
        inputFormatters: [ThousandsFormatter()],
        style: style.copyWith(color: c.textPrimary, letterSpacing: -.8),
        decoration: InputDecoration(
          prefixText: 'Rp ',
          prefixStyle: TextStyle(
              fontSize: AppText.heading,
              fontWeight: FontWeight.w600,
              color: c.textMuted),
          hintText: '0',
          hintStyle: style.copyWith(color: c.border),
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 4),
        ),
        onChanged: (s) => e.amount.value = Money.parseDigits(s) ?? 0,
      ))),
      Obx(() {
        e.core.tick.value;
        final pk = e.selectedPocket;
        final amt = e.amount.value;
        if (pk == null) return const SizedBox.shrink();
        final p = e.preview;
        final fromPocket = p == null || p.isShortage ? 0 : p.amountOf(pk.code);
        final after = pk.balance - fromPocket;
        return Text(
            amt < 1
                ? 'Sisa ${pk.name} ${Money.fmt(pk.balance)}'
                : 'Sisa ${pk.name} ${Money.fmt(pk.balance)} → ${Money.fmt(after)}',
            style: TextStyle(fontSize: 13, color: c.textMuted));
      }),
    ]);
  }
}

/// Pilihan nominal cepat (pil, bisa digeser).
class _AmountPills extends StatelessWidget {
  const _AmountPills({required this.onTap});
  final ValueChanged<int> onTap;
  static const _values = [5000, 10000, 15000, 20000, 30000, 50000, 100000];

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _values.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) => Material(
          color: c.surfaceAlt,
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => onTap(_values[i]),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Center(
                child: Text(Money.short(_values[i]).replaceFirst('Rp', ''),
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: c.textSecondary)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Kategori: ikon dalam lingkaran berwarna + nama.
class _CategoryItem extends StatelessWidget {
  const _CategoryItem(
      {required this.icon,
      required this.color,
      required this.name,
      required this.selected,
      required this.onTap});
  final IconData icon;
  final Color color;
  final String name;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: selected ? color : color.withValues(alpha: .12),
            boxShadow: selected
                ? [
                    BoxShadow(
                        color: color.withValues(alpha: .35),
                        blurRadius: 10,
                        offset: const Offset(0, 3))
                  ]
                : null,
          ),
          child: Icon(icon, size: 22, color: selected ? Colors.white : color),
        ),
        const SizedBox(height: 6),
        Text(name,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 12,
                height: 1.2,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? c.textPrimary : c.textSecondary)),
      ]),
    );
  }
}

/// Rincian dana yang terpakai, atau peringatan bila kurang.
class _FundingPreview extends StatelessWidget {
  const _FundingPreview({required this.e});
  final ExpenseController e;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final p = e.preview;
    final name = e.selectedPocket?.name ?? 'Jatah';
    if (p == null) {
      return Text(
          e.source.value == 'auto'
              ? 'Dipakai berurutan: $name → Tabungan → Utama'
              : 'Hanya dari ${e.source.value == 'pocket' ? name : WalletMeta.of(e.source.value).name}',
          style: TextStyle(fontSize: 13, color: c.textMuted));
    }
    if (p.isShortage) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
            color: c.danger.withValues(alpha: .08),
            borderRadius: BorderRadius.circular(12)),
        child: Row(children: [
          Icon(Icons.error_outline_rounded, size: 18, color: c.danger),
          const SizedBox(width: 8),
          Expanded(
            child: Text('Dana kurang ${Money.fmt(p.shortage)}',
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: c.danger)),
          ),
        ]),
      );
    }
    return Wrap(spacing: 8, runSpacing: 6, children: [
      for (final l in p.legs)
        Container(
          padding: const EdgeInsets.fromLTRB(8, 5, 10, 5),
          decoration: BoxDecoration(
              color: WalletMeta.of(l.walletCode).color.withValues(alpha: .10),
              borderRadius: BorderRadius.circular(10)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                    color: WalletMeta.of(l.walletCode).color,
                    shape: BoxShape.circle)),
            const SizedBox(width: 6),
            Text(WalletMeta.of(l.walletCode).name,
                style: TextStyle(fontSize: 13, color: c.textSecondary)),
            const SizedBox(width: 6),
            MoneyText(l.amount,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: c.textPrimary)),
          ]),
        ),
    ]);
  }
}
