import 'dart:async';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jatah/core/theme/app_theme.dart';
import 'package:jatah/data/local_parser.dart';
import 'package:jatah/data/query_repo.dart';
import 'package:jatah/domain/engine/jatah_engine.dart';
import 'package:jatah/domain/models.dart';

/// Satu jatah aktif: plan, periode berjalan, saldo, dan tampilannya.
class Pocket {
  Pocket(
      {required this.plan,
      required this.period,
      required this.balance,
      required this.meta});
  final BudgetPlan plan;
  final Period? period;
  final int balance;
  final WalletMeta meta;

  String get code => plan.walletCode;
  String get name => plan.displayName;

  /// Anggaran periode berjalan (isi + top-up).
  int get budget => (period?.budgetAmount ?? 0) + (period?.topupAmount ?? 0);
}

/// State global reaktif: saldo, plan, periode, tema, privasi. Memicu rollover saat resume/tiap 60 dtk.
class CoreController extends GetxController with WidgetsBindingObserver {
  CoreController(this.engine) : repo = QueryRepo(engine.db);
  final JatahEngine engine;
  final QueryRepo repo;

  final main = 0.obs;

  /// Total saldo SEMUA jatah. Untuk per jatah lihat [pockets].
  final allowance = 0.obs;
  final savings = 0.obs;

  /// Jatah aktif, urut tampil. [plan]/[period] = jatah pertama.
  final pockets = <Pocket>[].obs;
  final plan = Rxn<BudgetPlan>();
  final period = Rxn<Period>();
  final pendingReport = Rxn<RolloverReport>();
  final clockBlocked = false.obs;
  final themeMode = ThemeMode.system.obs;
  final palette = AppPalette.classic.obs;
  final privacy = false.obs;
  final categories = <Map<String, Object?>>[].obs;
  final tick = 0.obs;
  final nowTick = DateTime.now().obs;
  final hasPending = false.obs;
  Timer? _timer;
  bool _busy = false;

  int get total => main.value + allowance.value + savings.value;

  Pocket? pocketOf(String? code) {
    for (final p in pockets) {
      if (p.code == code) return p;
    }
    return null;
  }

  /// Saldo dompet apa pun (Utama, Tabungan, atau jatah).
  int balanceOf(String code) => switch (code) {
        'main' => main.value,
        'savings' => savings.value,
        _ => pocketOf(code)?.balance ?? 0,
      };

  Future<void> _loadPockets(Map<String, int> balances) async {
    final plans = await engine.activePlans();
    final wallets = await engine.db.query('wallets');
    final colorOf = {
      for (final w in wallets) w['code'] as String: Color(w['color'] as int)
    };
    final list = <Pocket>[];
    for (final p in plans) {
      list.add(Pocket(
        plan: p,
        period: await engine.openPeriod(p.id),
        balance: balances[p.walletCode] ?? 0,
        meta: WalletMeta(
            p.walletCode,
            p.displayName,
            colorOf[p.walletCode] ?? WalletMeta.allowance.color,
            WalletMeta.iconForPlanType(p.type)),
      ));
    }
    final active = {for (final p in list) p.code};
    WalletMeta.register([
      for (final p in list) p.meta
    ], {
      for (final w in wallets)
        if (isPocket(w['code'] as String) && !active.contains(w['code']))
          w['code'] as String: WalletMeta(w['code'] as String,
              w['name'] as String, Color(w['color'] as int), Icons.event_busy),
    });
    pockets.assignAll(list);
    // Hanya bila >1 jatah: dengan satu jatah, "dari jatah" sudah cukup.
    LocalParser.pocketNames = list.length < 2
        ? const {}
        : {for (final p in list) p.name.toLowerCase(): p.code};
    allowance.value = list.fold(0, (a, p) => a + p.balance);
    plan.value = list.isEmpty ? null : list.first.plan;
    period.value = list.isEmpty ? null : list.first.period;
  }

  @override
  void onInit() {
    super.onInit();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(seconds: 60), (_) => refresh());
  }

  @override
  void onClose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.onClose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refresh();
  }

  Future<void> loadSettings() async {
    final t = await engine.getSetting('theme_mode');
    themeMode.value = t == 'light'
        ? ThemeMode.light
        : (t == 'dark' ? ThemeMode.dark : ThemeMode.system);
    privacy.value = (await engine.getSetting('privacy_blur')) == 'true';
    palette.value =
        AppPalette.parse(await engine.getSetting(AppPalette.settingKey));
    savingsMinus.value = (await engine.getSetting(JatahEngine.shortfallKey)) ==
        JatahEngine.shortfallSavingsMinus;
  }

  /// Skema bila jatah & Tabungan habis: false = ambil dari Utama (default),
  /// true = Tabungan boleh minus (Utama tidak disentuh).
  final savingsMinus = false.obs;

  Future<void> setSavingsMinus(bool v) async {
    savingsMinus.value = v;
    await engine.setSetting(JatahEngine.shortfallKey,
        v ? JatahEngine.shortfallSavingsMinus : 'main');
  }

  Future<void> setTheme(ThemeMode m) async {
    themeMode.value = m;
    Get.changeThemeMode(m);
    await engine.setSetting(
        'theme_mode',
        m == ThemeMode.light
            ? 'light'
            : (m == ThemeMode.dark ? 'dark' : 'system'));
  }

  Future<void> setPalette(AppPalette p) async {
    palette.value = p;
    await engine.setSetting(AppPalette.settingKey, p.name);
  }

  Future<void> setPrivacy(bool v) async {
    privacy.value = v;
    await engine.setSetting('privacy_blur', v.toString());
  }

  /// [roll]=true menjalankan ensureUpToNow (rollover/catch-up) sebelum memuat saldo.
  Future<void> refresh({bool roll = true}) async {
    if (roll) {
      if (_busy) return;
      _busy = true;
    }
    try {
      if (roll) {
        // Rollover gagal tidak boleh menghalangi tampilan saldo.
        try {
          final rep = await engine.ensureUpToNow();
          clockBlocked.value = rep.blocked;
          if (rep.steps.length > 1 || rep.skipped > 0) {
            pendingReport.value = rep;
          }
        } catch (e) {
          debugPrint('rollover error: $e');
        }
      }
      final b = await engine.balances();
      main.value = b['main'] ?? 0;
      savings.value = b['savings'] ?? 0;
      await _loadPockets(b);
      categories.assignAll(await repo.categories());
      hasPending.value = await engine.hasPendingPlan();
      nowTick.value = DateTime.now();
      tick.value++;
    } catch (e) {
      debugPrint('refresh error: $e');
    } finally {
      if (roll) _busy = false;
    }
  }

  List<Map<String, Object?>> categoriesFor(String kind) => categories
      .where((c) => c['kind'] == kind || c['kind'] == 'both')
      .toList();

  Map<String, Object?>? categoryById(String? id) {
    for (final c in categories) {
      if (c['id'] == id) return c;
    }
    return null;
  }
}
