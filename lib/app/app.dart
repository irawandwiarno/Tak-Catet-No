import 'dart:ui' show PointerDeviceKind;

import 'package:jatah/app/imports.dart';
import 'package:jatah/modules/ai_chat/ai_chat_page.dart';
import 'package:jatah/modules/expense/expense_page.dart';
import 'package:jatah/modules/history/history_page.dart';
import 'package:jatah/modules/home/home_page.dart';
import 'package:jatah/modules/onboarding/onboarding_page.dart';
import 'package:jatah/modules/plan/plan_page.dart';
import 'package:jatah/modules/settings/settings_page.dart';
import 'package:jatah/modules/stats/stats_page.dart';
import 'package:jatah/modules/wallets/wallets_page.dart';

class AppRoutes {
  static const home = '/';
  static const onboarding = '/onboarding';
  static const expense = '/expense';
  static const walletDetail = '/wallets/detail';
  static const stats = '/stats';
  static const plan = '/settings/plan';
  static const planEdit = '/settings/plan/edit';
  static const ai = '/ai';
}

class ShellBinding extends Bindings {
  @override
  void dependencies() {
    Get.lazyPut(() => ShellController());
    Get.lazyPut(() => HomeController());
    Get.lazyPut(() => HistoryController());
    Get.lazyPut(() => WalletsController());
    Get.lazyPut(() => SettingsController());
  }
}

class JatahApp extends StatelessWidget {
  const JatahApp({super.key, required this.initialRoute});
  final String initialRoute;

  @override
  Widget build(BuildContext context) {
    final core = Get.find<CoreController>();
    return Obx(() => _app(core, core.palette.value));
  }

  Widget _app(CoreController core, AppPalette palette) {
    return GetMaterialApp(
      title: 'Jatah',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light, palette),
      darkTheme: buildTheme(Brightness.dark, palette),
      themeMode: core.themeMode.value,
      // Warna dompet Utama mengikuti palet & mode terang/gelap aktif.
      builder: (ctx, child) {
        AppColors.current = AppColors.of(ctx);
        WalletMeta.mainColor = AppColors.current.mainWallet;
        return child ?? const SizedBox.shrink();
      },
      initialRoute: initialRoute,
      defaultTransition: Transition.cupertino,
      transitionDuration: const Duration(milliseconds: 220),
      // Desktop: daftar horizontal & gestur geser juga bisa digeser mouse.
      scrollBehavior: const MaterialScrollBehavior().copyWith(dragDevices: {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
      }),
      getPages: [
        GetPage(
            name: AppRoutes.home,
            page: () => const ShellPage(),
            binding: ShellBinding()),
        GetPage(
            name: AppRoutes.onboarding,
            page: () => const MaxWidth(divider: true, child: OnboardingPage()),
            binding: BindingsBuilder(
                () => Get.lazyPut(() => OnboardingController()))),
        GetPage(
            name: AppRoutes.expense,
            page: () => const MaxWidth(divider: true, child: ExpensePage()),
            fullscreenDialog: true,
            binding:
                BindingsBuilder(() => Get.lazyPut(() => ExpenseController()))),
        GetPage(
            name: AppRoutes.walletDetail,
            page: () =>
                const MaxWidth(divider: true, child: WalletDetailPage()),
            binding: BindingsBuilder(() => Get.lazyPut(() =>
                WalletDetailController(Get.arguments['code'] as String)))),
        GetPage(
            name: AppRoutes.stats,
            page: () => const MaxWidth(divider: true, child: StatsPage()),
            binding:
                BindingsBuilder(() => Get.lazyPut(() => StatsController()))),
        GetPage(
            name: AppRoutes.plan,
            page: () => const MaxWidth(divider: true, child: PlanPage()),
            binding:
                BindingsBuilder(() => Get.lazyPut(() => PlanController()))),
        GetPage(
            name: AppRoutes.planEdit,
            page: () => const MaxWidth(divider: true, child: PocketEditPage()),
            binding: BindingsBuilder(() => Get.lazyPut(() =>
                PocketEditController(
                    (Get.arguments as Map?)?['code'] as String?)))),
        GetPage(
            name: AppRoutes.ai,
            page: () => const MaxWidth(divider: true, child: AiChatPage())),
      ],
    );
  }
}

class ShellController extends GetxController {
  final tab = 0.obs;
  final core = Get.find<CoreController>();

  @override
  void onReady() {
    super.onReady();
    ever(core.pendingReport, (_) => _maybeShowReport());
    _maybeShowReport();
  }

  void _maybeShowReport() {
    final r = core.pendingReport.value;
    if (r == null) return;
    core.pendingReport.value = null;
    showAppSheet(CatchUpSheet(r));
  }
}

class ShellPage extends StatelessWidget {
  const ShellPage({super.key});

  void _showQuickActions() {
    showAppSheet(
      Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: const Icon(Icons.remove_circle_outline),
          title: const Text('Pengeluaran'),
          onTap: () {
            Get.back();
            Get.toNamed(AppRoutes.expense);
          },
        ),
        ListTile(
          leading: const Icon(Icons.add_circle_outline),
          title: const Text('Tambah Saldo'),
          onTap: () {
            Get.back();
            showAdjustSheet(direction: 'in');
          },
        ),
        ListTile(
          leading: const Icon(Icons.swap_horiz),
          title: const Text('Transfer'),
          onTap: () {
            Get.back();
            showTransferSheet();
          },
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = Get.find<ShellController>();
    final c = AppColors.of(context);

    Widget navItem(int i, IconData icon, String label) => Expanded(
          child: InkWell(
            onTap: () => s.tab.value = i,
            child: Obx(() {
              final on = s.tab.value == i;
              final color = on ? c.accent : c.textMuted;
              return Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 24, color: color, semanticLabel: label),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: color,
                    ),
                  ),
                ],
              );
            }),
          ),
        );

    Widget addButton() => Expanded(
          child: Center(
            child: Semantics(
              button: true,
              label: 'Catat pengeluaran',
              child: Material(
                color: c.accent,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => Get.toNamed(AppRoutes.expense),
                  onLongPress: _showQuickActions,
                  onSecondaryTap: _showQuickActions,
                  child: SizedBox.square(
                    dimension: 48,
                    child: Icon(Icons.add, size: 28, color: c.bg),
                  ),
                ),
              ),
            ),
          ),
        );

    final pages = Obx(() => IndexedStack(
          index: s.tab.value,
          children: const [
            HomePage(),
            HistoryPage(),
            WalletsPage(),
            SettingsPage(),
          ],
        ));

    // Layar lebar (desktop/tablet landscape): navigasi samping + kolom konten.
    if (Breakpoints.isWide(context)) {
      Widget railItem(
              int i, IconData icon, IconData activeIcon, String label) =>
          Obx(() {
            final on = s.tab.value == i;
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
              child: Material(
                color:
                    on ? c.accent.withValues(alpha: .12) : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => s.tab.value = i,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 12),
                    child: Row(children: [
                      Icon(on ? activeIcon : icon,
                          size: 22, color: on ? c.accent : c.textMuted),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: on ? c.accent : c.textSecondary)),
                      ),
                    ]),
                  ),
                ),
              ),
            );
          });

      return Scaffold(
        backgroundColor: c.bg,
        body: SafeArea(
          child: Row(children: [
            SizedBox(
              width: 220,
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(26, 20, 16, 20),
                      child: Text('Jatah',
                          style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: c.textPrimary)),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                      child: GestureDetector(
                        onSecondaryTap: _showQuickActions,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                              backgroundColor: c.accent,
                              foregroundColor: c.bg,
                              minimumSize: const Size.fromHeight(46),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12))),
                          onPressed: () => Get.toNamed(AppRoutes.expense),
                          onLongPress: _showQuickActions,
                          icon: const Icon(Icons.add),
                          label: const Text('Catat pengeluaran',
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                      ),
                    ),
                    railItem(0, Icons.home_outlined, Icons.home, 'Beranda'),
                    railItem(1, Icons.receipt_long_outlined, Icons.receipt_long,
                        'Riwayat'),
                    railItem(2, Icons.account_balance_wallet_outlined,
                        Icons.account_balance_wallet, 'Dompet'),
                    railItem(3, Icons.settings_outlined, Icons.settings,
                        'Pengaturan'),
                    const Spacer(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                            alignment: Alignment.centerLeft,
                            foregroundColor: c.textSecondary),
                        onPressed: _showQuickActions,
                        icon: const Icon(Icons.more_horiz),
                        label: const Text('Aksi lain',
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                    ),
                  ]),
            ),
            VerticalDivider(width: 1, thickness: 1, color: c.border),
            Expanded(child: MaxWidth(child: pages)),
          ]),
        ),
      );
    }

    return Scaffold(
      body: pages,
      // Mode chat di Beranda: sembunyikan nav agar chat lebih lega.
      bottomNavigationBar: Obx(() => AnimatedSize(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            child: s.tab.value == 0 && Get.find<HomeController>().chatOpen.value
                ? const SizedBox.shrink()
                : BottomAppBar(
                    height: 64,
                    padding: EdgeInsets.zero,
                    color: c.bg,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        navItem(0, Icons.home_outlined, 'Beranda'),
                        navItem(1, Icons.receipt_long_outlined, 'Riwayat'),
                        addButton(),
                        navItem(
                            2, Icons.account_balance_wallet_outlined, 'Dompet'),
                        navItem(3, Icons.settings_outlined, 'Pengaturan'),
                      ],
                    ),
                  ),
          )),
    );
  }
}

/// M11 — ringkasan catch-up bila > 1 periode diproses.
class CatchUpSheet extends StatelessWidget {
  const CatchUpSheet(this.r, {super.key});
  final RolloverReport r;
  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Kamu tidak membuka Jatah ${r.steps.length + r.skipped} hari',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      const SizedBox(height: 4),
      Text(
          r.skipped > 0
              ? '${r.skipped} periode dilewati, modal tidak dipotong.'
              : 'Kami sudah merapikan periode untukmu:',
          style: TextStyle(color: c.textSecondary)),
      const SizedBox(height: 12),
      ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 280),
        child: ListView(shrinkWrap: true, children: [
          for (final s in r.steps)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                SizedBox(
                    width: 56,
                    child: Text(fmtShort(s.closed.startDate),
                        style: const TextStyle(fontWeight: FontWeight.w600))),
                Expanded(
                    child: Text(
                        'Sisa ${Money.fmt(s.swept)} → Tabungan · Refill ${Money.fmt(s.refilled)}',
                        style:
                            TextStyle(color: c.textSecondary, fontSize: 13))),
              ]),
            ),
        ]),
      ),
      const Divider(),
      Text(
          'Total ke Tabungan ${Money.fmt(r.totalSwept)} · Utama −${Money.fmt(r.totalRefilled)}',
          style: const TextStyle(fontWeight: FontWeight.w600)),
      const SizedBox(height: 16),
      Row(children: [
        Expanded(
            child: OutlinedButton(
                onPressed: () {
                  Get.back();
                  Get.find<ShellController>().tab.value = 1;
                },
                child: const Text('Lihat log'))),
        const SizedBox(width: 12),
        Expanded(
            child: ElevatedButton(
                onPressed: () => Get.back(),
                child: const Text('Oke, mengerti'))),
      ]),
    ]);
  }
}
