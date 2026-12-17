import 'dart:math' as math;
import 'package:jatah/app/imports.dart';
import 'package:jatah/modules/ai_chat/ai_chat_page.dart';
import 'package:jatah/modules/wallets/wallets_page.dart';

class HomeController extends GetxController {
  final core = Get.find<CoreController>();

  /// true = mode chat: dashboard diringkas jadi strip saldo, chat layar penuh.
  final chatOpen = false.obs;

  void openChat() => chatOpen.value = true;

  void closeChat() {
    FocusManager.instance.primaryFocus?.unfocus();
    chatOpen.value = false;
  }

  final todayTx = <Map<String, Object?>>[].obs;

  @override
  void onInit() {
    super.onInit();
    ever(core.tick, (_) => loadToday());
    loadToday();
  }

  Future<void> loadToday() async {
    final today =
        ymd(effectiveDate(DateTime.now(), core.plan.value?.boundaryHour ?? 0));
    final rows = await core.repo
        .transactions(QueryFilter(from: today, to: today), limit: 5);
    todayTx.assignAll(rows);
  }
}

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final core = Get.find<CoreController>();
    final h = Get.find<HomeController>();
    final c = AppColors.of(context);

    return Obx(() {
      final open = h.chatOpen.value;
      return PopScope(
        canPop: !open,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) h.closeChat();
        },
        child: SafeArea(
          bottom: false,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
              child: Row(children: [
                Expanded(child: Obx(() {
                  core.nowTick.value;
                  return Text(fmtDate(DateTime.now()),
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: c.textSecondary));
                })),
                IconButton(
                    tooltip: 'Segarkan',
                    icon: const Icon(Icons.refresh, size: 22),
                    onPressed: () => core.refresh()),
                Obx(() => IconButton(
                    tooltip: 'Mode privasi',
                    icon: Icon(
                        core.privacy.value
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                        size: 22),
                    onPressed: () => core.setPrivacy(!core.privacy.value))),
              ]),
            ),
            // Dashboard & ruang chat berbagi satu area; transisi dianimasikan di ChatPanel.
            Expanded(
              child: ChatPanel(
                compact: !open,
                onActivate: h.openChat,
                collapsedChild: const _Dashboard(),
                header: _BalanceStrip(onClose: h.closeChat),
              ),
            ),
          ]),
        ),
      );
    });
  }
}

class _Dashboard extends StatelessWidget {
  const _Dashboard();

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(children: [
        const _Banner(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(children: [
            const AllowanceHero(),
            const SizedBox(height: 12),
            const Row(children: [
              Expanded(child: _WalletMini('main')),
              SizedBox(width: 12),
              Expanded(child: _WalletMini('savings')),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                  child: _QuickAction(Icons.remove_circle_outline,
                      'Pengeluaran', () => Get.toNamed('/expense'))),
              const SizedBox(width: 8),
              Expanded(
                  child: _QuickAction(
                      Icons.swap_horiz, 'Transfer', () => showTransferSheet())),
              const SizedBox(width: 8),
              Expanded(
                  child: _QuickAction(Icons.add_circle_outline, 'Saldo',
                      () => showAdjustSheet())),
            ]),
          ]),
        ),
      ]),
    );
  }
}

/// Ringkasan saldo yang tetap terlihat saat mode chat. Tap/geser ke bawah untuk kembali.
class _BalanceStrip extends StatelessWidget {
  const _BalanceStrip({required this.onClose});
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final core = Get.find<CoreController>();
    final c = AppColors.of(context);
    Widget item(WalletMeta w, int v) => Expanded(
          child: Row(children: [
            Container(
                width: 8,
                height: 8,
                decoration:
                    BoxDecoration(color: w.color, shape: BoxShape.circle)),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(w.name,
                        style: TextStyle(fontSize: 11, color: c.textMuted)),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      // Nominal lengkap: format ringkas (Rp4,9jt) menyembunyikan
                      // perubahan kecil sehingga saldo tampak tidak ter-update.
                      child: MoneyText(v,
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: v < 0 ? c.danger : c.textPrimary)),
                    ),
                  ]),
            ),
          ]),
        );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onClose,
      onVerticalDragEnd: (d) {
        if ((d.primaryVelocity ?? 0) > 150) onClose();
      },
      child: Semantics(
        button: true,
        label: 'Tampilkan dashboard saldo',
        child: Container(
          margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          decoration: BoxDecoration(
              color: c.surface,
              border: Border.all(color: c.border),
              borderRadius: BorderRadius.circular(16)),
          child: Obx(() => Row(children: [
                // Total semua jatah; jumlah jatah ditampilkan bila lebih dari satu.
                item(
                    WalletMeta(
                        'allowance',
                        core.pockets.length > 1
                            ? 'Jatah (${core.pockets.length})'
                            : 'Jatah',
                        WalletMeta.allowance.color,
                        WalletMeta.allowance.icon),
                    core.allowance.value),
                item(WalletMeta.main, core.main.value),
                item(WalletMeta.savings, core.savings.value),
                Icon(Icons.keyboard_arrow_down_rounded, color: c.textMuted),
              ])),
        ),
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner();
  @override
  Widget build(BuildContext context) {
    final core = Get.find<CoreController>();
    final c = AppColors.of(context);
    Widget box(String text, {String? action, VoidCallback? onTap}) => Container(
          margin: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
              color: c.warning.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(14)),
          child: Row(children: [
            Icon(Icons.info_outline, size: 18, color: c.warning),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
            if (action != null)
              TextButton(onPressed: onTap, child: Text(action)),
          ]),
        );
    return Obx(() {
      core.tick.value;
      final plan = core.plan.value;
      if (core.clockBlocked.value) {
        return box(
            'Waktu perangkat berubah. Rollover dikunci sampai kamu konfirmasi.',
            action: 'Konfirmasi', onTap: () async {
          await core.engine.confirmClockChange();
          await core.refresh();
        });
      }
      if (core.total == 0 && plan != null) {
        return box('Modal kosong, tambah dulu.',
            action: 'Tambah',
            onTap: () => showAdjustSheet(wallet: 'main', direction: 'in'));
      }
      // Jatah mana pun yang tidak terisi penuh di periode berjalan.
      var short = 0;
      final names = <String>[];
      for (final pk in core.pockets) {
        final per = pk.period;
        if (per != null &&
            per.status == 'open' &&
            per.refilledAmount < pk.plan.amount) {
          short += pk.plan.amount - per.refilledAmount;
          names.add(pk.name);
        }
      }
      if (short > 0) {
        final which = core.pockets.length > 1 ? ' (${names.join(', ')})' : '';
        return box(
            'Modal kurang ${Money.fmt(short)} untuk mengisi jatah penuh$which.',
            action: 'Tambah',
            onTap: () => showAdjustSheet(wallet: 'main', direction: 'in'));
      }
      return const SizedBox.shrink();
    });
  }
}

class _QuickAction extends StatelessWidget {
  const _QuickAction(this.icon, this.label, this.onTap);
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: 18),
        // Huruf besar (aksesibilitas): perkecil label agar tetap utuh,
        // bukan terpotong "Pengelua…".
        // (OutlinedButton.icon sudah membungkus label dengan Flexible.)
        label: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(label,
              style: const TextStyle(fontSize: AppText.caption), maxLines: 1),
        ),
        style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: 8)),
      );
}

class _WalletMini extends StatelessWidget {
  const _WalletMini(this.code);
  final String code;
  @override
  Widget build(BuildContext context) {
    final core = Get.find<CoreController>();
    final c = AppColors.of(context);
    final w = WalletMeta.of(code);
    return InkWell(
      onTap: () => Get.toNamed('/wallets/detail', arguments: {'code': code}),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            color: c.surface,
            border: Border.all(color: c.border),
            borderRadius: BorderRadius.circular(16)),
        child: Row(children: [
          Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                  color: w.color.withValues(alpha: .14),
                  borderRadius: BorderRadius.circular(10)),
              child: Icon(w.icon, size: 18, color: w.color)),
          const SizedBox(width: 10),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(w.name,
                  style: TextStyle(fontSize: 12, color: c.textSecondary)),
              Obx(() {
                final v = code == 'main' ? core.main.value : core.savings.value;
                return FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: MoneyText(v,
                        style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: v < 0 ? c.danger : c.textPrimary)));
              }),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Kartu jatah di Beranda: satu jatah = satu kartu; lebih dari satu =
/// kartu bisa digeser + indikator titik.
class AllowanceHero extends StatefulWidget {
  const AllowanceHero({super.key});

  @override
  State<AllowanceHero> createState() => _AllowanceHeroState();
}

class _AllowanceHeroState extends State<AllowanceHero> {
  final _page = PageController();
  int _index = 0;

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final core = Get.find<CoreController>();
    final c = AppColors.of(context);
    return Obx(() {
      core.tick.value;
      core.nowTick.value;
      final pockets = core.pockets.toList();
      if (pockets.isEmpty) return const SizedBox.shrink();
      if (pockets.length == 1) return _PocketCard(pockets.first);
      final i = _index.clamp(0, pockets.length - 1);
      return Column(children: [
        SizedBox(
          height: 214,
          child: PageView.builder(
            controller: _page,
            itemCount: pockets.length,
            onPageChanged: (v) => setState(() => _index = v),
            itemBuilder: (_, k) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: _PocketCard(pockets[k]),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (var k = 0; k < pockets.length; k++)
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              margin: const EdgeInsets.symmetric(horizontal: 3),
              width: k == i ? 18 : 6,
              height: 6,
              decoration: BoxDecoration(
                color: k == i ? pockets[k].meta.color : c.border,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
        ]),
      ]);
    });
  }
}

class _PocketCard extends StatelessWidget {
  const _PocketCard(this.pocket);
  final Pocket pocket;

  @override
  Widget build(BuildContext context) {
    final core = Get.find<CoreController>();
    final c = AppColors.of(context);
    {
      final p = pocket.period;
      final plan = pocket.plan;
      final bal = pocket.balance;
      final budget = pocket.budget;
      final double pct =
          budget <= 0 ? 0.0 : (bal / budget).clamp(0.0, 1.0).toDouble();
      String status;
      Color col;
      if (p?.hasOverflow ?? false) {
        status = 'Jebol Jatah';
        col = c.danger;
      } else if (pct > 0.5) {
        status = 'Aman';
        col = c.success;
      } else if (pct >= 0.2) {
        status = 'Mulai hemat';
        col = c.warning;
      } else {
        status = 'Kritis';
        col = c.danger;
      }
      var sub = '';
      String? perDay;
      if (p != null) {
        final end = DateTime(
            p.endDate.year, p.endDate.month, p.endDate.day, plan.boundaryHour);
        final diff = end.difference(core.nowTick.value);
        if (diff.isNegative) {
          sub = 'segera reset';
        } else if (diff.inDays > 0) {
          sub = 'reset ${diff.inDays}h ${diff.inHours % 24}j';
        } else {
          sub = 'reset ${diff.inHours}j ${diff.inMinutes % 60}m';
        }
        if (plan.type != 'daily') {
          final rem = math.max(
              1,
              diffDays(
                  p.endDate, effectiveDate(DateTime.now(), plan.boundaryHour)));
          perDay =
              '≈ ${Money.fmt((bal ~/ rem) ~/ 100 * 100)}/hari untuk $rem hari tersisa';
        }
      }
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
            color: c.surface,
            border: Border.all(color: c.border),
            borderRadius: BorderRadius.circular(20)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(pocket.meta.icon, size: 16, color: pocket.meta.color),
            const SizedBox(width: 6),
            Expanded(
                // "MAKAN · HARIAN" bila bernama, selain itu "JATAH HARIAN".
                child: Text(
                    ((plan.name?.trim().isNotEmpty ?? false)
                            ? '${pocket.name} · ${plan.label.replaceFirst('Jatah ', '')}'
                            : plan.label)
                        .toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: .8,
                        color: c.textSecondary))),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                  color: col.withValues(alpha: .14),
                  borderRadius: BorderRadius.circular(999)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.circle, size: 8, color: col),
                const SizedBox(width: 6),
                Text(status,
                    style: TextStyle(
                        fontSize: 11, fontWeight: FontWeight.w700, color: col)),
              ]),
            ),
          ]),
          const SizedBox(height: 8),
          FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: MoneyText(bal,
                  style: const TextStyle(
                      fontSize: 40, fontWeight: FontWeight.w700, height: 1.1))),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
                value: pct,
                minHeight: 8,
                backgroundColor: c.surfaceAlt,
                color: col),
          ),
          const SizedBox(height: 8),
          Text('dari ${Money.fmt(budget)} · $sub',
              style: TextStyle(fontSize: 13, color: c.textSecondary)),
          if (p != null && p.topupAmount > 0)
            Text('Top-up +${Money.fmt(p.topupAmount)}',
                style: TextStyle(fontSize: 12, color: c.textMuted)),
          if (perDay != null)
            Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(perDay,
                    style: TextStyle(fontSize: 13, color: c.textSecondary))),
        ]),
      );
    }
  }
}
