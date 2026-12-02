import 'package:jatah/app/imports.dart';
import 'package:jatah/modules/wallets/wallets_page.dart';
import 'package:uuid/uuid.dart';

class ExpenseController extends GetxController {
  final core = Get.find<CoreController>();
  final amountCtrl = TextEditingController();
  final noteCtrl = TextEditingController();
  final amount = 0.obs;
  final source = 'auto'.obs; // auto | allowance | savings | main
  final categoryId = 'c_food'.obs;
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
    if (a['source'] != null) source.value = a['source'] as String;
    if (a['date'] != null) date.value = dOnly(a['date'] as DateTime);
    editTxId = a['editTxId'] as String?;
    fromAi.value = a['fromAi'] == true;
    _origSource = fromAi.value ? 'ai' : 'manual';
    () async {
      if (a['categoryId'] == null) {
        final last = await core.engine.getSetting('last_used_category_id');
        if (last != null) categoryId.value = last;
      }
      if (a['source'] == null) {
        final def = await core.engine.getSetting('default_expense_source');
        if (def != null) source.value = def;
      }
    }();
  }

  @override
  void onClose() {
    amountCtrl.dispose();
    noteCtrl.dispose();
    super.onClose();
  }

  AllocationResult? get preview {
    final plan = core.plan.value;
    if (plan == null || amount.value < 1) return null;
    final single = source.value != 'auto';
    return allocate(
      amount: amount.value,
      single: single,
      targetWallet: single ? source.value : null,
      balances: {
        'allowance': core.allowance.value,
        'savings': core.savings.value,
        'main': core.main.value
      },
      order: plan.overflowOrder,
      allowMainOverdraft: plan.allowMainOverdraft,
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
      final single = source.value != 'auto';
      final draft = ExpenseDraft(
        amount: amount.value,
        categoryId: categoryId.value,
        note: noteCtrl.text.trim().isEmpty ? null : noteCtrl.text.trim(),
        mode: single ? 'single' : 'auto',
        walletCode: single ? source.value : null,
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
      AppToast.success(
          'Tercatat · Sisa jatah ${Money.fmt(core.allowance.value)}',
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
    await Get.dialog(AlertDialog(
      title: const Text('Dana kurang'),
      content: Text(
          'Dana kurang ${Money.fmt(short)}. Tambah modal, pindah dana, atau ubah nominal?'),
      actions: [
        TextButton(
            onPressed: () {
              Get.back();
              showAdjustSheet(wallet: 'main', direction: 'in');
            },
            child: const Text('Tambah modal')),
        TextButton(
            onPressed: () {
              Get.back();
              showTransferSheet();
            },
            child: const Text('Transfer')),
        TextButton(
            onPressed: () => Get.back(), child: const Text('Ubah nominal')),
      ],
    ));
  }
}

class ExpensePage extends StatelessWidget {
  const ExpensePage({super.key});

  @override
  Widget build(BuildContext context) {
    final e = Get.find<ExpenseController>();
    final core = e.core;
    final c = AppColors.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
            icon: const Icon(Icons.close),
            tooltip: 'Tutup',
            onPressed: () => Get.back()),
        title:
            Text(e.editTxId != null ? 'Ubah Pengeluaran' : 'Catat Pengeluaran'),
        actions: [
          Obx(() => e.fromAi.value
              ? const Padding(
                  padding: EdgeInsets.only(right: 12),
                  child: TagBadge('dari AI'))
              : const SizedBox.shrink())
        ],
      ),
      body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          children: [
            AmountField(
                controller: e.amountCtrl, onChanged: (v) => e.amount.value = v),
            const SizedBox(height: 10),
            QuickChips(
                values: const [5000, 10000, 15000, 20000, 30000, 50000],
                onTap: e.setAmount),
            const SectionHeader('Sumber dana'),
            Obx(() => Wrap(spacing: 8, children: [
                  for (final s in const {
                    'auto': 'Auto',
                    'allowance': 'Jatah',
                    'savings': 'Tabungan',
                    'main': 'Utama'
                  }.entries)
                    ChoiceChip(
                        label: Text(s.value),
                        selected: e.source.value == s.key,
                        onSelected: (_) => e.source.value = s.key),
                ])),
            const SizedBox(height: 8),
            Obx(() {
              core.tick.value;
              e.amount.value;
              e.source.value;
              final p = e.preview;
              if (e.source.value == 'auto' && p == null) {
                return Text('Urutan: Jatah → Tabungan → Utama',
                    style: TextStyle(color: c.textMuted, fontSize: 13));
              }
              if (p == null) return const SizedBox.shrink();
              if (p.isShortage)
                return Text('Dana kurang ${Money.fmt(p.shortage)}',
                    style: TextStyle(
                        color: c.danger, fontWeight: FontWeight.w600));
              return AllocationBreakdown(
                  {for (final l in p.legs) l.walletCode: l.amount});
            }),
            const SectionHeader('Kategori'),
            Obx(() {
              final cats = core.categoriesFor('expense');
              return GridView.count(
                crossAxisCount: 4,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: .85,
                children: [
                  for (final cat in cats)
                    InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => e.categoryId.value = cat['id'] as String,
                      child: Container(
                        decoration: BoxDecoration(
                            color: e.categoryId.value == cat['id']
                                ? Color(cat['color'] as int)
                                    .withValues(alpha: .16)
                                : c.surface,
                            border: Border.all(
                                color: e.categoryId.value == cat['id']
                                    ? Color(cat['color'] as int)
                                    : c.border),
                            borderRadius: BorderRadius.circular(14)),
                        padding: const EdgeInsets.all(6),
                        child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(iconFor(cat['icon'] as String),
                                  color: Color(cat['color'] as int)),
                              const SizedBox(height: 4),
                              Text(cat['name'] as String,
                                  textAlign: TextAlign.center,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 11)),
                            ]),
                      ),
                    ),
                ],
              );
            }),
            const SectionHeader('Tanggal'),
            Obx(() {
              final d = e.date.value;
              final today = dOnly(DateTime.now());
              return Wrap(spacing: 8, children: [
                ChoiceChip(
                    label: const Text('Hari ini'),
                    selected: d == today,
                    onSelected: (_) => e.date.value = today),
                ChoiceChip(
                    label: const Text('Kemarin'),
                    selected: d == addDays(today, -1),
                    onSelected: (_) => e.date.value = addDays(today, -1)),
                ActionChip(
                    avatar: const Icon(Icons.calendar_today, size: 16),
                    label: Text(d == today || d == addDays(today, -1)
                        ? 'Pilih tanggal'
                        : fmtDate(d)),
                    onPressed: e.pickDate),
              ]);
            }),
            const SectionHeader('Catatan'),
            TextField(
                controller: e.noteCtrl,
                maxLength: 200,
                maxLines: 1,
                decoration: const InputDecoration(
                    hintText: 'Contoh: makan siang di warung',
                    counterText: '')),
          ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: Obx(() {
            core.tick.value;
            e.amount.value;
            e.source.value;
            final ok = e.valid && !e.saving.value;
            return Row(children: [
              if (e.editTxId == null)
                Expanded(
                    child: OutlinedButton(
                        onPressed: ok ? () => e.save(again: true) : null,
                        child: const Text('Simpan & lagi'))),
              if (e.editTxId == null) const SizedBox(width: 12),
              Expanded(
                  flex: 2,
                  child: ElevatedButton(
                      onPressed: ok ? () => e.save() : null,
                      child: Text(e.saving.value ? 'Menyimpan…' : 'Simpan'))),
            ]);
          }),
        ),
      ),
    );
  }
}
