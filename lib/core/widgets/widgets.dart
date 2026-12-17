import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:jatah/app/core_controller.dart';
import 'package:jatah/core/theme/app_theme.dart';
import 'package:jatah/core/widgets/responsive.dart';
import 'package:jatah/core/utils/money.dart';

/// Nominal yang menghormati mode privasi (blur).
class MoneyText extends StatelessWidget {
  const MoneyText(this.value,
      {super.key,
      this.style,
      this.signed = false,
      this.color,
      this.short = false});
  final int value;
  final bool short;
  final TextStyle? style;
  final bool signed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final core = Get.find<CoreController>();
    final base =
        (style ?? const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))
            .copyWith(
                fontFeatures: const [ui.FontFeature.tabularFigures()],
                color: color ?? style?.color);
    final txt =
        '${signed && value > 0 ? '+' : ''}${short ? Money.short(value) : Money.fmt(value)}';
    return Obx(() {
      final t = Text(txt,
          style: base,
          semanticsLabel: core.privacy.value ? 'disembunyikan' : txt);
      if (!core.privacy.value) return t;
      return ImageFiltered(
          imageFilter: ui.ImageFilter.blur(sigmaX: 8, sigmaY: 8), child: t);
    });
  }
}

class ThousandsFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue old, TextEditingValue nw) {
    final v = Money.parseDigits(nw.text);
    if (v == null) return const TextEditingValue(text: '');
    final f = Money.fmt(v, symbol: false);
    return TextEditingValue(
        text: f, selection: TextSelection.collapsed(offset: f.length));
  }
}

class AmountField extends StatelessWidget {
  const AmountField(
      {super.key,
      required this.controller,
      required this.onChanged,
      this.autofocus = true,
      this.big = true});
  final TextEditingController controller;
  final ValueChanged<int> onChanged;
  final bool autofocus;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return TextField(
      controller: controller,
      autofocus: autofocus,
      keyboardType: TextInputType.number,
      inputFormatters: [ThousandsFormatter()],
      style: TextStyle(
          fontSize: big ? 32 : 20,
          fontWeight: FontWeight.w700,
          color: c.textPrimary,
          fontFeatures: const [ui.FontFeature.tabularFigures()]),
      decoration: InputDecoration(
        prefixText: 'Rp ',
        prefixStyle: TextStyle(
            fontSize: big ? 32 : 20,
            fontWeight: FontWeight.w700,
            color: c.textMuted),
        hintText: '0',
      ),
      onChanged: (s) => onChanged(Money.parseDigits(s) ?? 0),
    );
  }
}

class QuickChips extends StatelessWidget {
  const QuickChips({super.key, required this.values, required this.onTap});
  final List<int> values;
  final ValueChanged<int> onTap;
  @override
  Widget build(BuildContext context) => SizedBox(
        height: 40,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: values.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (_, i) => ActionChip(
              label: Text(Money.fmt(values[i], symbol: false)),
              onPressed: () => onTap(values[i])),
        ),
      );
}

class WalletBadge extends StatelessWidget {
  const WalletBadge(this.code, this.amount, {super.key});
  final String code;
  final int? amount;
  @override
  Widget build(BuildContext context) {
    final w = WalletMeta.of(code);
    return Container(
      margin: const EdgeInsets.only(right: 6, top: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
          color: w.color.withValues(alpha: .14),
          borderRadius: BorderRadius.circular(999)),
      child: Text(amount == null ? w.name : '${w.name} ${Money.fmt(amount!)}',
          style: TextStyle(
              fontSize: 11, fontWeight: FontWeight.w600, color: w.color)),
    );
  }
}

class TagBadge extends StatelessWidget {
  const TagBadge(this.text, {super.key, this.color});
  final String text;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final c = color ?? AppColors.of(context).textSecondary;
    return Container(
      margin: const EdgeInsets.only(right: 6, top: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
          border: Border.all(color: c.withValues(alpha: .5)),
          borderRadius: BorderRadius.circular(999)),
      child: Text(text,
          style:
              TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c)),
    );
  }
}

/// Breakdown "Jatah Rp30.000 + Tabungan Rp15.000" (§10.5).
class AllocationBreakdown extends StatelessWidget {
  const AllocationBreakdown(this.parts, {super.key});
  final Map<String, int> parts; // walletCode → nominal
  @override
  Widget build(BuildContext context) => Wrap(children: [
        for (final e in parts.entries.where((e) => e.value > 0))
          WalletBadge(e.key, e.value),
      ]);
}

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.action, this.onAction});
  final String title;
  final String? action;
  final VoidCallback? onAction;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 8),
        child: Row(children: [
          Expanded(
              child: Text(title,
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w600))),
          if (action != null)
            TextButton(onPressed: onAction, child: Text(action!)),
        ]),
      );
}

class EmptyState extends StatelessWidget {
  const EmptyState(this.title,
      {super.key, this.cta, this.onCta, this.icon = Icons.inbox_outlined});
  final String title;
  final String? cta;
  final VoidCallback? onCta;
  final IconData icon;
  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 48, color: c.textMuted),
          const SizedBox(height: 12),
          Text(title,
              textAlign: TextAlign.center,
              style: TextStyle(color: c.textSecondary)),
          if (cta != null) ...[
            const SizedBox(height: 12),
            OutlinedButton(onPressed: onCta, child: Text(cta!))
          ],
        ]),
      ),
    );
  }
}

class AppToast {
  static void info(String m) => _show(m, Icons.info_outline);
  static void error(String m) => _show(m, Icons.error_outline);
  static void success(String m,
          {String? actionLabel, VoidCallback? onAction}) =>
      _show(m, Icons.check_circle_outline,
          actionLabel: actionLabel, onAction: onAction);

  static void _show(String m, IconData icon,
      {String? actionLabel, VoidCallback? onAction}) {
    Get.closeAllSnackbars();
    // Permukaan terbalik dari palet aktif (gelap di tema terang & sebaliknya).
    final ctx = Get.context;
    final c = ctx == null ? AppColors.light : AppColors.of(ctx);
    final bg = c.textPrimary;
    final fg = c.bg;
    Get.rawSnackbar(
      messageText: Text(m,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: fg, fontSize: AppText.body)),
      icon: Icon(icon, color: fg),
      backgroundColor: bg,
      // Di atas: tidak menutupi tombol Simpan / navigasi bawah.
      snackPosition: SnackPosition.TOP,
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      borderRadius: AppRadius.md,
      duration: const Duration(seconds: 4),
      mainButton: actionLabel == null
          ? null
          : TextButton(
              onPressed: () {
                Get.closeCurrentSnackbar();
                onAction?.call();
              },
              child: Text(actionLabel,
                  style: TextStyle(color: fg, fontWeight: FontWeight.w700))),
    );
  }
}

Future<bool> confirmDialog(String title, String body,
    {String ok = 'Ya', String cancel = 'Batal', bool danger = false}) async {
  final r = await Get.dialog<bool>(AlertDialog(
    title: Text(title),
    content: Text(body),
    actions: [
      TextButton(onPressed: () => Get.back(result: false), child: Text(cancel)),
      TextButton(
          onPressed: () => Get.back(result: true),
          child: Text(ok,
              style: danger
                  ? TextStyle(
                      color: Get.context == null
                          ? AppColors.light.danger
                          : AppColors.of(Get.context!).danger)
                  : null)),
    ],
  ));
  return r ?? false;
}

/// Sheet generik dengan handle & padding keyboard.
Future<T?> showAppSheet<T>(Widget child) {
  // Toast lama di bawah layar bisa menutupi tombol sheet baru.
  Get.closeAllSnackbars();
  return _bottomSheet<T>(child);
}

Future<T?> _bottomSheet<T>(Widget child) => Get.bottomSheet<T>(
      Builder(builder: (ctx) {
        final c = AppColors.of(ctx);
        return SheetWidth(
            child: Container(
          padding: EdgeInsets.fromLTRB(
              20, 12, 20, 20 + MediaQuery.of(ctx).viewInsets.bottom),
          decoration: BoxDecoration(
              color: c.bg,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(24))),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                        child: Container(
                            width: 40,
                            height: 4,
                            decoration: BoxDecoration(
                                color: c.border,
                                borderRadius: BorderRadius.circular(2)))),
                    const SizedBox(height: 16),
                    child,
                  ]),
            ),
          ),
        ));
      }),
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
    );

String txTypeLabel(String t) {
  switch (t) {
    case 'expense':
      return 'Pengeluaran';
    case 'income':
      return 'Pemasukan';
    case 'transfer':
      return 'Transfer';
    case 'adjustment':
      return 'Koreksi saldo';
    case 'rollover_sweep':
      return 'Sisa jatah → Tabungan';
    case 'rollover_refill':
      return 'Isi jatah';
    case 'refund':
      return 'Pembatalan';
    default:
      return t;
  }
}
