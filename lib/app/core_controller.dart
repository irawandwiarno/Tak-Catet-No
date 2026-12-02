import 'dart:async';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jatah/data/query_repo.dart';
import 'package:jatah/domain/engine/jatah_engine.dart';
import 'package:jatah/domain/models.dart';

/// State global reaktif: saldo, plan, periode, tema, privasi. Memicu rollover saat resume/tiap 60 dtk.
class CoreController extends GetxController with WidgetsBindingObserver {
  CoreController(this.engine) : repo = QueryRepo(engine.db);
  final JatahEngine engine;
  final QueryRepo repo;

  final main = 0.obs;
  final allowance = 0.obs;
  final savings = 0.obs;
  final plan = Rxn<BudgetPlan>();
  final period = Rxn<Period>();
  final pendingReport = Rxn<RolloverReport>();
  final clockBlocked = false.obs;
  final themeMode = ThemeMode.system.obs;
  final privacy = false.obs;
  final categories = <Map<String, Object?>>[].obs;
  final tick = 0.obs;
  final nowTick = DateTime.now().obs;
  final hasPending = false.obs;
  Timer? _timer;
  bool _busy = false;

  int get total => main.value + allowance.value + savings.value;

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
        final rep = await engine.ensureUpToNow();
        clockBlocked.value = rep.blocked;
        if (rep.steps.length > 1 || rep.skipped > 0) pendingReport.value = rep;
      }
      final b = await engine.balances();
      main.value = b['main'] ?? 0;
      allowance.value = b['allowance'] ?? 0;
      savings.value = b['savings'] ?? 0;
      plan.value = await engine.activePlan();
      period.value =
          plan.value == null ? null : await engine.openPeriod(plan.value!.id);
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
