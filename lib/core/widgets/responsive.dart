import 'package:flutter/material.dart';
import 'package:jatah/core/theme/app_theme.dart';

/// Breakpoint & lebar maksimum konten. Aplikasi ini mobile-first: di layar
/// lebar (desktop/tablet) konten dipusatkan agar tidak melar.
class Breakpoints {
  /// Lebar minimum untuk navigasi samping (rail) menggantikan bottom bar.
  static const wide = 840.0;

  /// Lebar maksimum kolom konten utama.
  static const content = 720.0;

  /// Lebar maksimum bottom sheet & dialog.
  static const sheet = 560.0;
  static const dialog = 520.0;

  static bool isWide(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= wide;
}

/// Memusatkan [child] dengan lebar maksimum [maxWidth]; sisi kiri/kanan diisi
/// warna latar agar terlihat menyatu. Di layar sempit tidak mengubah apa pun.
class MaxWidth extends StatelessWidget {
  const MaxWidth({
    super.key,
    required this.child,
    this.maxWidth = Breakpoints.content,
    this.divider = false,
  });

  final Widget child;
  final double maxWidth;

  /// Garis tipis di sisi kiri/kanan kolom saat dipusatkan.
  final bool divider;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      if (box.maxWidth <= maxWidth) return child;
      final c = AppColors.of(context);
      final side = BorderSide(color: c.border);
      return ColoredBox(
        color: c.bg,
        child: Center(
          child: Container(
            constraints: BoxConstraints(maxWidth: maxWidth),
            decoration: divider
                ? BoxDecoration(border: Border(left: side, right: side))
                : null,
            // Media query lebar disesuaikan agar perhitungan berbasis
            // MediaQuery.size (mis. lebar gelembung chat) ikut kolom.
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(
                size: Size(maxWidth, MediaQuery.sizeOf(context).height),
              ),
              child: child,
            ),
          ),
        ),
      );
    });
  }
}

/// Bungkus isi bottom sheet: GetX memaksa sheet selebar layar, jadi di layar
/// lebar isinya dipusatkan dengan lebar [Breakpoints.sheet].
class SheetWidth extends StatelessWidget {
  const SheetWidth({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.bottomCenter,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: Breakpoints.sheet),
          child: child,
        ),
      );
}
