import 'package:flutter/services.dart';
import 'package:jatah/app/imports.dart';
import 'package:jatah/modules/history/tx_widgets.dart';

class HistoryController extends GetxController {
  final core = Get.find<CoreController>();
  final tab = 'all'.obs; // all | allowance | savings | main
  final q = ''.obs;
  final from = RxnString();
  final to = RxnString();

  /// Label preset aktif (mis. "7 hari"); null = rentang kustom / semua waktu.
  final rangeLabel = RxnString();
  final items = <DbRow>[].obs;
  final loading = false.obs;
  final hasMore = true.obs;
  final summary = <String, int>{'n': 0, 'in': 0, 'out': 0}.obs;
  final scroll = ScrollController();
  final searchCtrl = TextEditingController();
  static const _page = 30;

  final itemsAreTx = true.obs;
  int _requestId = 0;

  QueryFilter get _f => QueryFilter(
      wallet: tab.value == 'all' ? null : tab.value,
      from: from.value,
      to: to.value,
      q: q.value);

  @override
  void onInit() {
    super.onInit();
    debounce(q, (_) => load(reset: true),
        time: const Duration(milliseconds: 300));
    ever(tab, (_) => load(reset: true));
    ever(core.tick, (_) => load(reset: true));
    scroll.addListener(() {
      if (scroll.hasClients &&
          scroll.position.pixels > scroll.position.maxScrollExtent - 300) {
        load();
      }
    });
    load(reset: true);
  }

  Future<void> load({bool reset = false}) async {
    // load-more menunggu, tetapi reset selalu jalan
    if (!reset && (loading.value || !hasMore.value)) return;

    final id = reset ? ++_requestId : _requestId;
    final isAll = tab.value == 'all';
    final filter = _f;
    final offset = reset ? 0 : items.length;
    loading.value = true;

    try {
      final rows = isAll
          ? await core.repo.transactions(filter, limit: _page, offset: offset)
          : await core.repo.walletEntries(filter, limit: _page, offset: offset);
      if (id != _requestId) return; // hasil sudah usang

      if (reset) {
        final s = isAll
            ? await core.repo.transactionSummary(filter)
            : await core.repo.walletEntrySummary(filter);
        if (id != _requestId) return;

        itemsAreTx.value = isAll;
        items.assignAll(rows);
        summary.value = {
          'n': s['n'] as int,
          'in': s['tin'] as int,
          'out': s['tout'] as int,
        };
      } else {
        items.addAll(rows);
      }
      hasMore.value = rows.length == _page;
    } finally {
      if (id == _requestId) loading.value = false;
    }
  }

  void setRange(DateTime a, DateTime b, {String? wallet, String? label}) {
    from.value = ymd(a.isBefore(b) ? a : b);
    to.value = ymd(a.isBefore(b) ? b : a);
    rangeLabel.value = label;
    if (wallet != null) tab.value = wallet;
    load(reset: true);
  }

  void clearRange() {
    from.value = null;
    to.value = null;
    rangeLabel.value = null;
    load(reset: true);
  }

  /// Filter ke satu jatah. Satu jatah → langsung; lebih → pilih dulu.
  Future<void> pickPocketTab() async {
    final pockets = core.pockets;
    if (pockets.isEmpty) return;
    if (pockets.length == 1) {
      tab.value = pockets.first.code;
      return;
    }
    final r = await showChoiceSheet<String>(
      title: 'Riwayat jatah',
      selected: isPocket(tab.value) ? tab.value : '',
      options: [
        for (final p in pockets)
          ChoiceOption(p.code, p.name, 'Sisa ${Money.fmt(p.balance)}'),
      ],
    );
    if (r != null) tab.value = r;
  }

  void setQuery(String v) {
    if (searchCtrl.text != v) searchCtrl.text = v;
    q.value = v;
  }

  void reset() {
    from.value = null;
    to.value = null;
    rangeLabel.value = null;
    setQuery('');
    load(reset: true);
  }

  /// Teks pill rentang tanggal.
  String get rangeText => rangeTextOf(from.value, to.value, rangeLabel.value);

  /// Sheet pilihan rentang: preset, rentang kustom, atau semua waktu.
  Future<void> pickRangeSheet() async {
    final r = await showRangeSheet(
        from: from.value, to: to.value, label: rangeLabel.value);
    if (r == null) return;
    if (r.all) return clearRange();
    setRange(r.start!, r.end!, label: r.label);
  }

  /// Salin hasil terfilter sebagai CSV (maks 10.000 baris, FR-M06-09).
  Future<void> copyCsv() async {
    final rows = await core.repo.transactions(_f, limit: 10000);
    String esc(Object? v) => '"${(v ?? '').toString().replaceAll('"', '""')}"';
    final b = StringBuffer('﻿tanggal,tipe,kategori,catatan,nominal,sumber\n');
    for (final r in rows) {
      b.writeln([
        esc(r['local_date']),
        esc(r['type']),
        esc(r['cname']),
        esc(r['note']),
        r['amount'],
        esc(r['source'])
      ].join(','));
    }
    await Clipboard.setData(ClipboardData(text: b.toString()));
    AppToast.success('${rows.length} baris disalin sebagai CSV');
  }

  @override
  void onClose() {
    scroll.dispose();
    searchCtrl.dispose();
    super.onClose();
  }
}

class HistoryPage extends StatelessWidget {
  const HistoryPage({super.key});

  @override
  Widget build(BuildContext context) {
    final h = Get.find<HistoryController>();
    final c = AppColors.of(context);

    Widget headerButton(IconData icon, String tip, VoidCallback onTap) =>
        Padding(
          padding: const EdgeInsets.only(left: 8),
          child: Material(
            color: c.surfaceAlt,
            shape: const CircleBorder(),
            child: IconButton(
              tooltip: tip,
              onPressed: onTap,
              icon: Icon(icon, size: 20, color: c.textSecondary),
            ),
          ),
        );

    const noBorder = OutlineInputBorder(
        borderSide: BorderSide.none,
        borderRadius: BorderRadius.all(Radius.circular(14)));

    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        onRefresh: () => h.core.refresh(),
        child: Obx(() {
          final s = h.summary;
          final filtered = h.from.value != null || h.q.value.isNotEmpty;
          final isTx = h.itemsAreTx.value;
          return ListView(
              controller: h.scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
              children: [
                // ── Judul + aksi ──
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 0, 12),
                  child: Row(children: [
                    Expanded(
                      child: Text('Riwayat',
                          style: TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -.5,
                              color: c.textPrimary)),
                    ),
                    headerButton(Icons.bar_chart_rounded, 'Statistik',
                        () => Get.toNamed('/stats')),
                    headerButton(
                        Icons.ios_share_rounded, 'Salin CSV', h.copyCsv),
                  ]),
                ),

                // ── Pencarian ──
                TextField(
                  controller: h.searchCtrl,
                  onChanged: (v) => h.q.value = v,
                  textInputAction: TextInputAction.search,
                  style: TextStyle(fontSize: 15, color: c.textPrimary),
                  decoration: InputDecoration(
                    hintText: 'Cari catatan, kategori, nominal…',
                    hintStyle: TextStyle(color: c.textMuted),
                    prefixIcon: Icon(Icons.search_rounded, color: c.textMuted),
                    suffixIcon: h.q.value.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Hapus',
                            onPressed: () => h.setQuery(''),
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

                // ── Filter dompet ──
                // Segmen "Jatah" = jatah terpilih; bila >1 jatah, tap → pilih jatahnya.
                SegmentedPicker<String>(
                  value: isPocket(h.tab.value) ? 'pocket' : h.tab.value,
                  onChanged: (v) =>
                      v == 'pocket' ? h.pickPocketTab() : h.tab.value = v,
                  labels: {
                    'all': 'Semua',
                    'pocket': isPocket(h.tab.value) && h.core.pockets.length > 1
                        ? WalletMeta.of(h.tab.value).name
                        : 'Jatah',
                    'savings': 'Tabungan',
                    'main': 'Utama',
                  },
                  expand: true,
                ),
                const SizedBox(height: 12),

                // ── Ringkasan + rentang ──
                SummaryCard(
                  countText:
                      '${s['n']} ${h.tab.value == 'all' ? 'transaksi' : 'catatan'}',
                  rangeText: h.rangeText,
                  rangeActive: h.from.value != null,
                  onRange: h.pickRangeSheet,
                  totalOut: s['out'] ?? 0,
                  totalIn: s['in'] ?? 0,
                ),

                // ── Daftar ──
                if (h.items.isEmpty && !h.loading.value)
                  SizedBox(
                      height: 280,
                      child: EmptyState(
                          h.q.value.isNotEmpty
                              ? 'Tidak ada hasil untuk “${h.q.value}”'
                              : (filtered
                                  ? 'Tidak ada catatan di rentang ini'
                                  : 'Belum ada catatan'),
                          icon: Icons.receipt_long_outlined,
                          cta: filtered ? 'Reset filter' : null,
                          onCta: h.reset))
                else
                  ...groupedByDate(context, h.items,
                      dateKey: 'local_date',
                      outOf: isTx ? TxTile.outOf : EntryTile.outOf,
                      tile: (r) => isTx ? TxTile(r) : EntryTile(r)),
                if (h.loading.value)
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
