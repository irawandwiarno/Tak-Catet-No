import 'package:jatah/app/imports.dart';

class OnboardingController extends GetxController {
  final core = Get.find<CoreController>();
  final page = PageController();
  final step = 0.obs;
  final capitalCtrl = TextEditingController();
  final amountCtrl = TextEditingController(text: '30.000');
  final capital = 0.obs;
  final type = 'daily'.obs;
  final amount = 30000.obs;
  final customDays = 7.obs;
  final saving = false.obs;
  final error = RxnString();

  static const defaults = {
    'daily': 30000,
    'weekly': 200000,
    'monthly': 800000,
    'custom_days': 200000
  };

  void setType(String t) {
    type.value = t;
    amount.value = defaults[t]!;
    amountCtrl.text = Money.fmt(amount.value, symbol: false);
  }

  void setAmount(int v) {
    amount.value = v;
    amountCtrl.text = Money.fmt(v, symbol: false);
  }

  void setCapital(int v) {
    capital.value = v;
    capitalCtrl.text = v == 0 ? '' : Money.fmt(v, symbol: false);
  }

  void next() {
    if (step.value < 2) {
      step.value++;
      page.animateToPage(step.value,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic);
    } else {
      finish();
    }
  }

  void back() {
    if (step.value == 0) return;
    step.value--;
    page.animateToPage(step.value,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic);
  }

  Future<void> finish() async {
    if (amount.value < 1) {
      error.value = 'Nominal jatah minimal Rp1.';
      return;
    }
    saving.value = true;
    error.value = null;
    try {
      await core.engine.completeOnboarding(
        capital: capital.value,
        plan: PlanInput(
            type: type.value,
            amount: amount.value,
            customDays: type.value == 'custom_days' ? customDays.value : null),
      );
      await core.refresh(roll: false);
      Get.offAllNamed('/');
    } catch (e) {
      error.value = 'Gagal menyimpan: $e';
    } finally {
      saving.value = false;
    }
  }

  @override
  void onClose() {
    page.dispose();
    capitalCtrl.dispose();
    amountCtrl.dispose();
    super.onClose();
  }
}

class OnboardingPage extends StatelessWidget {
  const OnboardingPage({super.key});

  @override
  Widget build(BuildContext context) {
    final o = Get.find<OnboardingController>();
    final c = AppColors.of(context);
    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Obx(() =>
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  for (var i = 0; i < 3; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      width: o.step.value == i ? 24 : 8,
                      height: 8,
                      decoration: BoxDecoration(
                          color: o.step.value == i ? c.accent : c.border,
                          borderRadius: BorderRadius.circular(4)),
                    ),
                ])),
          ),
          Expanded(
            child: PageView(
                controller: o.page,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  _welcome(c),
                  _capital(o, c),
                  _plan(o, c),
                ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Obx(() => Column(mainAxisSize: MainAxisSize.min, children: [
                  if (o.error.value != null)
                    Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(o.error.value!,
                            style: TextStyle(color: c.danger))),
                  Row(children: [
                    if (o.step.value > 0)
                      Expanded(
                          child: OutlinedButton(
                              onPressed: o.back, child: const Text('Kembali'))),
                    if (o.step.value > 0) const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: ElevatedButton(
                        onPressed: o.saving.value ? null : o.next,
                        child: Text(o.step.value == 0
                            ? 'Mulai'
                            : (o.step.value == 2 ? 'Selesai' : 'Lanjut')),
                      ),
                    ),
                  ]),
                ])),
          ),
        ]),
      ),
    );
  }

  Widget _welcome(AppColors c) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.event_available_outlined, size: 56, color: c.accent),
              const SizedBox(height: 24),
              const Text('Jatah',
                  style: TextStyle(fontSize: 40, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Text(
                  'Cukup lihat satu angka: sisa jatah hari ini. Sisanya aplikasi yang urus.',
                  style: TextStyle(fontSize: 16, color: c.textSecondary)),
              const SizedBox(height: 24),
              for (final t in [
                'Jatah terisi otomatis dari modal tiap periode',
                'Sisa jatah jadi tabungan, bukan hangus',
                'Catat secepat ngomong: "makan 15k"'
              ])
                Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(children: [
                      Icon(Icons.check, size: 18, color: c.success),
                      const SizedBox(width: 8),
                      Expanded(child: Text(t))
                    ])),
            ]),
      );

  Widget _capital(OnboardingController o, AppColors c) =>
      ListView(padding: const EdgeInsets.all(24), children: [
        const Text('Uang yang kamu punya sekarang',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text('Boleh 0, isi nanti.', style: TextStyle(color: c.textSecondary)),
        const SizedBox(height: 20),
        AmountField(
            controller: o.capitalCtrl, onChanged: (v) => o.capital.value = v),
        const SizedBox(height: 12),
        QuickChips(
            values: const [100000, 300000, 500000, 1000000],
            onTap: o.setCapital),
      ]);

  Widget _plan(OnboardingController o, AppColors c) =>
      ListView(padding: const EdgeInsets.all(24), children: [
        const Text('Atur jatahmu',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
        const SizedBox(height: 16),
        Obx(() => Wrap(spacing: 8, children: [
              for (final t in const {
                'daily': 'Harian',
                'weekly': 'Mingguan',
                'monthly': 'Bulanan',
                'custom_days': 'Custom'
              }.entries)
                ChoiceChip(
                    label: Text(t.value),
                    selected: o.type.value == t.key,
                    onSelected: (_) => o.setType(t.key)),
            ])),
        const SizedBox(height: 16),
        Obx(() => o.type.value != 'custom_days'
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Row(children: [
                  const Text('Setiap'),
                  IconButton(
                      onPressed: () => o.customDays.value =
                          (o.customDays.value - 1).clamp(2, 90).toInt(),
                      icon: const Icon(Icons.remove_circle_outline)),
                  Text('${o.customDays.value}',
                      style: const TextStyle(
                          fontSize: 20, fontWeight: FontWeight.w700)),
                  IconButton(
                      onPressed: () => o.customDays.value =
                          (o.customDays.value + 1).clamp(2, 90).toInt(),
                      icon: const Icon(Icons.add_circle_outline)),
                  const Text('hari'),
                ]))),
        AmountField(
            controller: o.amountCtrl,
            autofocus: false,
            onChanged: (v) => o.amount.value = v),
        const SizedBox(height: 12),
        Obx(() => QuickChips(
            values: o.type.value == 'weekly'
                ? const [150000, 200000, 300000]
                : (o.type.value == 'monthly'
                    ? const [500000, 800000, 1500000]
                    : const [20000, 30000, 50000]),
            onTap: o.setAmount)),
        const SizedBox(height: 16),
        Text(
            'Sisa jatah otomatis jadi tabungan. Kalau jatah habis, pengeluaran diambil dari Tabungan lalu Utama.',
            style: TextStyle(color: c.textSecondary)),
      ]);
}
