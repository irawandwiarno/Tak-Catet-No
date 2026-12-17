import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:jatah/core/theme/app_theme.dart';
import 'package:jatah/core/widgets/responsive.dart';

/// Kartu berkelompok bergaya "inset grouped" dengan label kecil di atasnya.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup(
      {super.key, this.label, this.footer, required this.children});
  final String? label;
  final String? footer;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (label != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text(label!.toUpperCase(),
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    letterSpacing: .8,
                    color: c.textMuted)),
          ),
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: c.border),
          ),
          child: Column(children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0)
                Divider(height: 1, thickness: 1, indent: 60, color: c.border),
              children[i],
            ],
          ]),
        ),
        if (footer != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
            child: Text(footer!,
                style:
                    TextStyle(fontSize: 12, height: 1.4, color: c.textMuted)),
          ),
      ]),
    );
  }
}

/// Baris pengaturan: ikon bertint, judul, subjudul opsional, trailing.
class SettingsTile extends StatelessWidget {
  const SettingsTile({
    super.key,
    required this.icon,
    required this.tint,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.danger = false,
    this.enabled = true,
  });
  final IconData icon;
  final Color tint;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool danger;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final tint = tinted(this.tint);
    return Opacity(
      opacity: enabled ? 1 : .45,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: tint.withValues(alpha: .14),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 19, color: tint),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: danger ? c.danger : c.textPrimary)),
                    if (subtitle != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(subtitle!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: c.textMuted)),
                      ),
                  ]),
            ),
            const SizedBox(width: 8),
            trailing ??
                (onTap == null || danger
                    ? const SizedBox.shrink()
                    : Icon(Icons.chevron_right_rounded,
                        size: 20, color: c.textMuted)),
          ]),
        ),
      ),
    );
  }
}

/// Kontrol segmen ringkas. Isi [icons] untuk segmen ikon, atau [labels] untuk teks.
/// [expand] = lebar penuh dengan segmen sama rata.
class SegmentedPicker<T> extends StatelessWidget {
  const SegmentedPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.labels,
    this.icons,
    this.expand = false,
  }) : assert(labels != null || icons != null);
  final T value;
  final ValueChanged<T> onChanged;
  final Map<T, String>? labels;
  final Map<T, IconData>? icons;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final keys = (labels ?? icons!).keys.toList();
    Widget seg(T k) {
      final on = k == value;
      final child = icons != null
          ? Icon(icons![k], size: 18, color: on ? c.textPrimary : c.textMuted)
          : Text(labels![k]!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                  color: on ? c.textPrimary : c.textMuted));
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onChanged(k),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          alignment: Alignment.center,
          padding: EdgeInsets.symmetric(
              horizontal: icons != null ? 10 : 12, vertical: 7),
          decoration: BoxDecoration(
            color: on ? c.bg : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            boxShadow: on
                ? [
                    BoxShadow(
                        color: Colors.black.withValues(alpha: .08),
                        blurRadius: 4,
                        offset: const Offset(0, 1))
                  ]
                : null,
          ),
          child: child,
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
          color: c.surfaceAlt, borderRadius: BorderRadius.circular(12)),
      child: Row(
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          children: [
            for (final k in keys) expand ? Expanded(child: seg(k)) : seg(k),
          ]),
    );
  }
}

/// Kontrol − nilai + yang ringkas untuk trailing [SettingsTile].
class StepperPill extends StatelessWidget {
  const StepperPill({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.format,
  });
  final int value;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;
  final String Function(int)? format;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    Widget btn(IconData i, int next, bool enabled) => SizedBox(
          width: 32,
          height: 32,
          child: IconButton(
            padding: EdgeInsets.zero,
            iconSize: 18,
            onPressed: enabled ? () => onChanged(next) : null,
            icon: Icon(i, color: enabled ? c.textPrimary : c.border),
          ),
        );
    return Container(
      decoration: BoxDecoration(
          color: c.surfaceAlt, borderRadius: BorderRadius.circular(12)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        btn(Icons.remove_rounded, value - 1, value > min),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 40),
          child: Text(format?.call(value) ?? '$value',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: c.textPrimary)),
        ),
        btn(Icons.add_rounded, value + 1, value < max),
      ]),
    );
  }
}

class ChoiceOption<T> {
  const ChoiceOption(this.value, this.label, [this.description]);
  final T value;
  final String label;
  final String? description;
}

/// Bottom sheet pilihan tunggal dengan deskripsi tiap opsi.
Future<T?> showChoiceSheet<T>({
  required String title,
  required T selected,
  required List<ChoiceOption<T>> options,
}) {
  return Get.bottomSheet<T>(
    Builder(builder: (context) {
      final c = AppColors.of(context);
      return SheetWidth(
          child: Container(
        decoration: BoxDecoration(
          color: c.bg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          top: false,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const SizedBox(height: 10),
            Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                    color: c.border, borderRadius: BorderRadius.circular(2))),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(title,
                    style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary)),
              ),
            ),
            for (final o in options)
              InkWell(
                onTap: () => Get.back(result: o.value),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  child: Row(children: [
                    Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(o.label,
                                style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: o.value == selected
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    color: c.textPrimary)),
                            if (o.description != null)
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(o.description!,
                                    style: TextStyle(
                                        fontSize: 13, color: c.textMuted)),
                              ),
                          ]),
                    ),
                    const SizedBox(width: 12),
                    Icon(
                        o.value == selected
                            ? Icons.radio_button_checked_rounded
                            : Icons.radio_button_off_rounded,
                        color: o.value == selected ? c.accent : c.border),
                  ]),
                ),
              ),
            const SizedBox(height: 12),
          ]),
        ),
      ));
    }),
    isScrollControlled: true,
  );
}

/// Pemilih palet warna: tiga bulatan contoh, yang aktif diberi centang.
class PaletteSwatches extends StatelessWidget {
  const PaletteSwatches(
      {super.key, required this.value, required this.onChanged});
  final AppPalette value;
  final ValueChanged<AppPalette> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      for (final p in AppPalette.values)
        Semantics(
          button: true,
          selected: p == value,
          label: 'Warna ${p.label}',
          child: InkResponse(
            onTap: () => onChanged(p),
            radius: 22,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: p.swatch,
                    shape: BoxShape.circle,
                    border: Border.all(
                        color: p == value ? c.textPrimary : Colors.transparent,
                        width: 2),
                  ),
                  child: p == value
                      ? const Icon(Icons.check_rounded,
                          size: 16, color: Colors.white)
                      : null,
                ),
              ),
            ),
          ),
        ),
    ]);
  }
}
