import 'package:jatah/app/imports.dart';

/// Label tanggal ramah: "Hari ini", "Kemarin", atau "Sen, 1 Des 2026".
String friendlyDate(String localDate) {
  final core = Get.find<CoreController>();
  final today =
      effectiveDate(DateTime.now(), core.plan.value?.boundaryHour ?? 0);
  final d = parseYmd(localDate);
  final diff = diffDays(today, d);
  if (diff == 0) return 'Hari ini';
  if (diff == 1) return 'Kemarin';
  return fmtDate(d);
}

/// Hasil pilihan rentang: [all] = semua waktu, selain itu [start]..[end].
class RangeChoice {
  const RangeChoice.all()
      : all = true,
        start = null,
        end = null,
        label = null;
  const RangeChoice(this.start, this.end, this.label) : all = false;
  final bool all;
  final DateTime? start;
  final DateTime? end;

  /// Label preset (mis. "7 hari terakhir"); null untuk rentang kustom.
  final String? label;
}

const rangePresets = {
  'today': 'Hari ini',
  'yesterday': 'Kemarin',
  '7d': '7 hari terakhir',
  '30d': '30 hari terakhir',
  'month': 'Bulan ini',
  'lastmonth': 'Bulan lalu',
};

/// Rentang untuk sebuah preset, relatif ke [today].
RangeChoice presetRange(String key, DateTime today) {
  final label = rangePresets[key];
  return switch (key) {
    'today' => RangeChoice(today, today, label),
    'yesterday' => RangeChoice(addDays(today, -1), addDays(today, -1), label),
    '7d' => RangeChoice(addDays(today, -6), today, label),
    '30d' => RangeChoice(addDays(today, -29), today, label),
    'month' => RangeChoice(DateTime(today.year, today.month, 1), today, label),
    'lastmonth' => RangeChoice(DateTime(today.year, today.month - 1, 1),
        DateTime(today.year, today.month, 0), label),
    _ => const RangeChoice.all(),
  };
}

/// Teks pill rentang dari state filter.
String rangeTextOf(String? from, String? to, String? label) {
  if (from == null || to == null) return 'Semua waktu';
  if (label != null) return label;
  final a = parseYmd(from), b = parseYmd(to);
  return a == b ? fmtShort(a) : '${fmtShort(a)} – ${fmtShort(b)}';
}

/// Sheet pilihan rentang: semua waktu, preset, atau tanggal kustom.
/// Null bila dibatalkan.
Future<RangeChoice?> showRangeSheet(
    {String? from, String? to, String? label}) async {
  final core = Get.find<CoreController>();
  var current = 'all';
  if (from != null) {
    current = 'custom';
    for (final e in rangePresets.entries) {
      if (e.value == label) current = e.key;
    }
  }
  final r = await showChoiceSheet<String>(
    title: 'Rentang waktu',
    selected: current,
    options: [
      const ChoiceOption('all', 'Semua waktu'),
      for (final p in rangePresets.entries) ChoiceOption(p.key, p.value),
      ChoiceOption('custom', 'Pilih tanggal…',
          current == 'custom' ? rangeTextOf(from, to, null) : null),
    ],
  );
  if (r == null) return null;
  if (r == 'all') return const RangeChoice.all();
  if (r == 'custom') {
    final picked = await showDateRangePicker(
        context: Get.context!,
        firstDate: DateTime(2020),
        lastDate: DateTime.now());
    if (picked == null) return null;
    if (picked.end.difference(picked.start).inDays > 366) {
      AppToast.error('Rentang maksimal 366 hari.');
      return null;
    }
    return RangeChoice(picked.start, picked.end, null);
  }
  final today =
      effectiveDate(DateTime.now(), core.plan.value?.boundaryHour ?? 0);
  return presetRange(r, today);
}

/// Kartu ringkasan: jumlah catatan + pill rentang, lalu total Keluar & Masuk.
class SummaryCard extends StatelessWidget {
  const SummaryCard({
    super.key,
    required this.countText,
    required this.rangeText,
    required this.rangeActive,
    required this.onRange,
    required this.totalOut,
    required this.totalIn,
  });
  final String countText;
  final String rangeText;
  final bool rangeActive;
  final VoidCallback onRange;
  final int totalOut;
  final int totalIn;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final fg = rangeActive ? c.accent : c.textSecondary;
    Widget stat(String label, int value, IconData icon, Color color) =>
        Row(children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
                color: color.withValues(alpha: .12),
                borderRadius: BorderRadius.circular(9)),
            child: Icon(icon, size: 16, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: TextStyle(fontSize: 12, color: c.textMuted)),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: MoneyText(value,
                    style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary)),
              ),
            ]),
          ),
        ]);

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 14),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.border),
      ),
      child: Column(children: [
        Row(children: [
          Expanded(
            child: Text(countText,
                style: TextStyle(fontSize: 13, color: c.textMuted)),
          ),
          Material(
            color: rangeActive ? c.accent.withValues(alpha: .12) : c.surfaceAlt,
            borderRadius: BorderRadius.circular(20),
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: onRange,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.calendar_today_rounded, size: 14, color: fg),
                  const SizedBox(width: 6),
                  Text(rangeText,
                      style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: fg)),
                  Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: fg),
                ]),
              ),
            ),
          ),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
              child:
                  stat('Keluar', totalOut, Icons.north_east_rounded, c.danger)),
          Container(width: 1, height: 36, color: c.border),
          const SizedBox(width: 14),
          Expanded(
              child:
                  stat('Masuk', totalIn, Icons.south_west_rounded, c.success)),
        ]),
      ]),
    );
  }
}

/// Kelompokkan baris per tanggal: header (label + total keluar hari itu) + kartu.
/// [outOf] mengembalikan nominal keluar sebuah baris (0 bila bukan pengeluaran).
List<Widget> groupedByDate(BuildContext context, List<DbRow> rows,
    {required String dateKey,
    required Widget Function(DbRow) tile,
    int Function(DbRow)? outOf}) {
  final c = AppColors.of(context);
  final groups = <String, List<DbRow>>{};
  for (final r in rows) {
    groups.putIfAbsent(r[dateKey] as String, () => []).add(r);
  }
  final out = <Widget>[];
  for (final g in groups.entries) {
    final total =
        outOf == null ? 0 : g.value.fold<int>(0, (a, r) => a + outOf(r));
    out.add(Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
      child: Row(children: [
        Expanded(
          child: Text(friendlyDate(g.key),
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: c.textSecondary)),
        ),
        if (total > 0)
          MoneyText(-total,
              style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: c.textMuted)),
      ]),
    ));
    out.add(Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.border),
      ),
      child: Column(children: [
        for (var i = 0; i < g.value.length; i++) ...[
          if (i > 0)
            Divider(height: 1, thickness: 1, indent: 66, color: c.border),
          tile(g.value[i]),
        ],
      ]),
    ));
  }
  return out;
}

String _title(DbRow r) {
  final n = (r['tnote'] ?? r['note']) as String?;
  if (n != null && n.trim().isNotEmpty) return n;
  final cn = r['cname'] as String?;
  return cn ?? txTypeLabel(r['type'] as String);
}

/// Kategori hanya ditampilkan sebagai subjudul bila judul memakai catatan.
String? _categoryIfNoted(DbRow r) {
  final n = (r['tnote'] ?? r['note']) as String?;
  if (n == null || n.trim().isEmpty) return null;
  return r['cname'] as String?;
}

String _time(DbRow r) {
  final ms = r['occurred_at'];
  return ms is int ? fmtTime(DateTime.fromMillisecondsSinceEpoch(ms)) : '';
}

Widget _leading(DbRow r, AppColors c) {
  final type = r['type'] as String;
  IconData icon;
  Color col;
  if (type.startsWith('rollover')) {
    icon = Icons.autorenew_rounded;
    col = WalletMeta.allowance.color;
  } else if (type == 'transfer') {
    icon = Icons.swap_horiz_rounded;
    col = WalletMeta.main.color;
  } else if (type == 'income') {
    icon = Icons.south_west_rounded;
    col = c.success;
  } else if (r['cicon'] != null) {
    icon = iconFor(r['cicon'] as String);
    col = Color(r['ccolor'] as int);
  } else {
    icon = Icons.tune_rounded;
    col = c.textSecondary;
  }
  return Container(
    width: 40,
    height: 40,
    decoration: BoxDecoration(
        color: col.withValues(alpha: .14),
        borderRadius: BorderRadius.circular(12)),
    child: Icon(icon, size: 20, color: col),
  );
}

/// Tag kecil berwarna lembut untuk status (AUTO, AI, KOREKSI, ...).
class _Tag extends StatelessWidget {
  const _Tag(this.text, {this.color});
  final String text;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final col = color ?? c.textMuted;
    return Container(
      margin: const EdgeInsets.only(right: 6, top: 4),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
          color: col.withValues(alpha: .12),
          borderRadius: BorderRadius.circular(6)),
      child: Text(text,
          style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              letterSpacing: .3,
              color: col)),
    );
  }
}

/// Kerangka baris: ikon, judul, subjudul, tag, nominal di kanan.
class _Row extends StatelessWidget {
  const _Row({
    required this.r,
    required this.onTap,
    required this.subtitle,
    required this.tags,
    required this.trailing,
  });
  final DbRow r;
  final VoidCallback onTap;
  final String subtitle;
  final List<Widget> tags;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final voided = r['status'] == 'voided';
    return InkWell(
      onTap: onTap,
      child: Opacity(
        opacity: voided ? .55 : 1,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Row(children: [
            _leading(r, c),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_title(r),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: c.textPrimary,
                            decoration:
                                voided ? TextDecoration.lineThrough : null)),
                    if (subtitle.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                TextStyle(fontSize: 12.5, color: c.textMuted)),
                      ),
                    if (tags.isNotEmpty) Wrap(children: tags),
                  ]),
            ),
            const SizedBox(width: 10),
            trailing,
          ]),
        ),
      ),
    );
  }
}

String _join(List<String?> parts) =>
    parts.where((p) => p != null && p.isNotEmpty).join(' · ');

List<Widget> _statusTags(DbRow r, AppColors c) => [
      if (r['source'] == 'auto') const _Tag('AUTO'),
      if (r['source'] == 'ai') _Tag('AI', color: c.accent),
      if (r['is_correction'] == 1) _Tag('KOREKSI', color: c.warning),
      if (r['status'] == 'voided') _Tag('DIBATALKAN', color: c.danger),
    ];

/// Baris log per dompet: menampilkan BAGIAN dompet itu (FR-M04-01).
class EntryTile extends StatelessWidget {
  const EntryTile(this.r, {super.key, this.showBalance = true});
  final DbRow r;
  final bool showBalance;

  /// Nominal keluar baris ini (untuk total harian).
  static int outOf(DbRow r) => r['direction'] == 'out' &&
          r['type'] == 'expense' &&
          r['status'] != 'voided'
      ? r['eamount'] as int
      : 0;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final isIn = r['direction'] == 'in';
    final role = r['role'] as String;
    final eAmt = r['eamount'] as int;
    final tAmt = r['tamount'] as int;
    String? note;
    if (role == 'sweep_out' || role == 'sweep_in') {
      note = 'Jatah → Tabungan';
    } else if (role.startsWith('refill')) {
      note = 'Modal → Jatah';
    } else if (role.startsWith('overflow') ||
        (tAmt != eAmt && r['type'] == 'expense')) {
      note = 'Bagian dari ${Money.fmt(tAmt)}';
    }
    return _Row(
      r: r,
      onTap: () => showTxDetail(r['tx_id'] as String),
      subtitle: _join([_time(r), _categoryIfNoted(r), note]),
      tags: _statusTags(r, c),
      trailing: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
        MoneyText(isIn ? eAmt : -eAmt,
            signed: true,
            style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: isIn ? c.success : c.textPrimary)),
        if (showBalance)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text('saldo ${Money.fmt(r['balance_after'] as int)}',
                style: TextStyle(fontSize: 11, color: c.textMuted)),
          ),
      ]),
    );
  }
}

/// Baris log global: nominal penuh transaksi + info dompet.
class TxTile extends StatelessWidget {
  const TxTile(this.r, {super.key});
  final DbRow r;

  /// Nominal keluar baris ini (untuk total harian).
  static int outOf(DbRow r) => r['type'] == 'expense' && r['status'] != 'voided'
      ? r['amount'] as int
      : 0;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final type = r['type'] as String;
    final amt = r['amount'] as int;
    final entries = (r['entries'] as List).cast<DbRow>();
    int signed;
    Color col = c.textPrimary;
    if (type == 'income' ||
        (type == 'adjustment' &&
            entries.isNotEmpty &&
            entries.first['direction'] == 'in')) {
      signed = amt;
      col = c.success;
    } else if (type == 'expense' || type == 'adjustment') {
      signed = -amt;
    } else {
      signed = amt;
      col = c.textMuted;
    }

    String? wallets;
    final tags = _statusTags(r, c);
    if (type == 'expense') {
      if (entries.length == 1) {
        wallets = WalletMeta.of(entries.first['wallet_id'] as String).name;
      } else {
        // Dana dari beberapa dompet: tampilkan rinciannya sebagai badge.
        for (final e in entries) {
          tags.add(WalletBadge(e['wallet_id'] as String, e['amount'] as int));
        }
      }
    } else if (entries.length == 2) {
      final from = entries.firstWhere((e) => e['direction'] == 'out',
          orElse: () => entries.first);
      final to = entries.firstWhere((e) => e['direction'] == 'in',
          orElse: () => entries.last);
      wallets =
          '${WalletMeta.of(from['wallet_id'] as String).name} → ${WalletMeta.of(to['wallet_id'] as String).name}';
    } else if (entries.length == 1) {
      wallets = WalletMeta.of(entries.first['wallet_id'] as String).name;
    }

    return _Row(
      r: r,
      onTap: () => showTxDetail(r['id'] as String),
      subtitle: _join([_time(r), _categoryIfNoted(r), wallets]),
      tags: tags,
      trailing: MoneyText(signed,
          signed: true,
          style:
              TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: col)),
    );
  }
}

Future<void> showTxDetail(String id) async {
  final core = Get.find<CoreController>();
  final d = await core.repo.txDetail(id);
  if (d == null) return;
  final c = AppColors.of(Get.context!);
  final type = d['type'] as String;
  final status = d['status'] as String;
  final entries = (d['entries'] as List).cast<DbRow>();
  final locked = type.startsWith('rollover');
  final canVoid = status == 'posted' && !locked && type != 'refund';
  final amt = d['amount'] as int;
  final at = DateTime.fromMillisecondsSinceEpoch(d['occurred_at'] as int);
  final period = d['period'] as DbRow?;
  final single = d['funding_mode'] == 'single';
  final note = (d['note'] as String?)?.trim() ?? '';

  Future<void> doVoid() async {
    final ok = await confirmDialog('Batalkan transaksi?',
        'Dana akan dikembalikan ke dompet asal. Riwayat tetap tersimpan.',
        ok: 'Batalkan', danger: true);
    if (!ok) return;
    try {
      await core.engine.voidTx(id);
      await core.refresh(roll: false);
      Get.back();
      AppToast.info('Transaksi dibatalkan');
    } catch (e) {
      AppToast.error('$e');
    }
  }

  Map<String, Object?> prefill({bool edit = false}) => {
        if (edit) 'editTxId': id,
        'amount': amt,
        'categoryId': d['category_id'],
        'note': d['note'],
        'source': single ? (d['target_wallet'] ?? 'auto') : 'auto',
        if (period?['wallet_code'] != null) 'pocket': period!['wallet_code'],
        'date': at,
      };

  Widget infoRow(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 90,
            child: Text(label,
                style: TextStyle(fontSize: 13.5, color: c.textMuted)),
          ),
          Expanded(
            child: Text(value,
                textAlign: TextAlign.right,
                style: TextStyle(fontSize: 13.5, color: c.textPrimary)),
          ),
        ]),
      );

  Widget card(List<Widget> children) => Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: c.border),
        ),
        child: Column(children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Divider(height: 1, thickness: 1, color: c.border),
            children[i],
          ],
        ]),
      );

  ButtonStyle btn({Color? fg}) => OutlinedButton.styleFrom(
        foregroundColor: fg,
        minimumSize: const Size.fromHeight(46),
        side: BorderSide(color: c.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      );

  await showAppSheet(
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    const SizedBox(height: 4),
    Center(
      child: Text(txTypeLabel(type),
          style: TextStyle(color: c.textMuted, fontSize: 13)),
    ),
    const SizedBox(height: 4),
    Center(
      child: MoneyText(amt,
          style: TextStyle(
              fontSize: 34,
              fontWeight: FontWeight.w700,
              letterSpacing: -.5,
              color: status == 'voided' ? c.textMuted : c.textPrimary)),
    ),
    Center(
      child: Wrap(alignment: WrapAlignment.center, children: [
        if (d['cname'] != null) _Tag(d['cname'] as String, color: c.accent),
        ..._statusTags(d, c),
      ]),
    ),
    const SizedBox(height: 18),
    card([
      infoRow('Waktu', '${fmtDate(at)} · ${fmtTime(at)}'),
      if (note.isNotEmpty) infoRow('Catatan', note),
      if (type == 'expense' && period?['wallet_code'] != null)
        infoRow('Jatah', WalletMeta.of(period!['wallet_code'] as String).name),
      if (period != null) infoRow('Periode', '${period['key']}'),
      if (d['reverses_tx_id'] != null)
        infoRow('Keterangan', 'Mengoreksi transaksi sebelumnya'),
    ]),
    const SizedBox(height: 12),
    card([
      for (final e in entries)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: WalletMeta.of(e['wallet_id'] as String).color),
            ),
            const SizedBox(width: 10),
            Text(WalletMeta.of(e['wallet_id'] as String).name,
                style: TextStyle(fontSize: 14, color: c.textPrimary)),
            const Spacer(),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              MoneyText(
                  e['direction'] == 'in'
                      ? e['amount'] as int
                      : -(e['amount'] as int),
                  signed: true,
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color:
                          e['direction'] == 'in' ? c.success : c.textPrimary)),
              Text('saldo ${Money.fmt(e['balance_after'] as int)}',
                  style: TextStyle(fontSize: 11, color: c.textMuted)),
            ]),
          ]),
        ),
    ]),
    const SizedBox(height: 16),
    if (locked)
      Text('Transaksi otomatis sistem. Koreksi lewat Transfer atau Saldo.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12.5, color: c.textMuted))
    else
      Row(children: [
        if (type == 'expense' && status == 'posted') ...[
          Expanded(
              child: OutlinedButton.icon(
                  onPressed: () {
                    Get.back();
                    Get.toNamed('/expense', arguments: prefill(edit: true));
                  },
                  style: btn(),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: const Text('Ubah'))),
          const SizedBox(width: 8),
        ],
        if (type == 'expense') ...[
          Expanded(
              child: OutlinedButton.icon(
                  onPressed: () {
                    Get.back();
                    Get.toNamed('/expense', arguments: prefill());
                  },
                  style: btn(),
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: const Text('Duplikat'))),
          if (canVoid) const SizedBox(width: 8),
        ],
        if (canVoid)
          Expanded(
              child: OutlinedButton.icon(
                  onPressed: doVoid,
                  style: btn(fg: c.danger),
                  icon: const Icon(Icons.undo_rounded, size: 18),
                  label: const Text('Batalkan'))),
      ]),
  ]));
}
