import 'dart:ui' as ui;
import 'package:flutter/material.dart';

/// Palet warna yang bisa dipilih di Pengaturan (masing-masing punya versi
/// terang & gelap). Disimpan di setting [AppPalette.settingKey].
enum AppPalette {
  classic('Klasik'),
  sakura('Pink lembut'),
  alam('Alam');

  const AppPalette(this.label);
  final String label;

  static const settingKey = 'color_palette';

  static AppPalette parse(String? v) =>
      values.firstWhere((p) => p.name == v, orElse: () => classic);

  /// Warna contoh untuk pemilih palet (aksen versi terang).
  Color get swatch => AppColors.resolve(this, Brightness.light).accent;
}

/// Token warna (kontras AA). Dipasang sebagai ThemeExtension, sehingga
/// [AppColors.of] selalu mengikuti palet & mode terang/gelap yang aktif.
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.bg,
    required this.surface,
    required this.surfaceAlt,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.accent,
    required this.success,
    required this.warning,
    required this.danger,
    required this.mainWallet,
    this.palette = AppPalette.classic,
  });
  final Color bg,
      surface,
      surfaceAlt,
      border,
      textPrimary,
      textSecondary,
      textMuted,
      accent,
      success,
      warning,
      danger;

  /// Warna dompet Utama (menyatu dengan palet).
  final Color mainWallet;

  /// Palet asal token ini (menentukan [tint]).
  final AppPalette palette;

  /// Token aktif (diset GetMaterialApp.builder). Dipakai [tinted] untuk warna
  /// yang tidak punya BuildContext (warna dompet & kategori dari DB).
  static AppColors current = light;

  /// Petakan warna dekoratif (kategori, dompet, ikon) ke keluarga warna palet.
  /// Klasik & Alam: apa adanya. Pink lembut: rona asli dipetakan ke rose,
  /// berry, lavender, lilac, peach, orchid... sehingga tetap bisa dibedakan.
  /// Idempoten: warna yang sudah termasuk keluarga palet tidak diubah.
  Color tint(Color base) {
    if (palette != AppPalette.sakura) return base;
    final dk = bg.computeLuminance() < .2;
    final set = dk ? _sakuraTintsDark : _sakuraTints;
    if (set.contains(base) ||
        base == accent ||
        base == success ||
        base == warning ||
        base == danger ||
        base == mainWallet) {
      return base;
    }
    final h = HSLColor.fromColor(base);
    if (h.saturation < .18) return set[8]; // abu-abu → mauve
    final hue = h.hue;
    final i = hue < 20 || hue >= 345
        ? 0 // merah → rose coral
        : hue < 48
            ? 1 // oranye/amber → peach
            : hue < 70
                ? 2 // kuning → apricot
                : hue < 165
                    ? 3 // hijau → pink
                    : hue < 200
                        ? 4 // teal/cyan → orchid
                        : hue < 235
                            ? 5 // biru → periwinkle-lavender
                            : hue < 290
                                ? 6 // indigo/ungu → lilac
                                : 7; // magenta/pink → hot pink
    return set[i];
  }

  static const _sakuraTints = [
    Color(0xFFE0607A), // rose coral
    Color(0xFFE68A5C), // peach
    Color(0xFFD99A52), // apricot
    Color(0xFFD9578F), // pink
    Color(0xFFC06CB8), // orchid
    Color(0xFF8C7BE0), // periwinkle
    Color(0xFFA978DC), // lilac
    Color(0xFFCC3D7A), // hot pink
    Color(0xFFA0798E), // mauve
  ];
  static const _sakuraTintsDark = [
    Color(0xFFF28FA2),
    Color(0xFFF5AE88),
    Color(0xFFEFC08A),
    Color(0xFFF58FB8),
    Color(0xFFDDA0D6),
    Color(0xFFB3A8F2),
    Color(0xFFC9A6F0),
    Color(0xFFF5A3C2),
    Color(0xFFC6A6B6),
  ];

  // ── Klasik: indigo ──
  static const light = AppColors(
    bg: Color(0xFFFFFFFF),
    surface: Color(0xFFF7F8FA),
    surfaceAlt: Color(0xFFEFF1F5),
    border: Color(0xFFE6E8EC),
    textPrimary: Color(0xFF0F172A),
    textSecondary: Color(0xFF475569),
    textMuted: Color(0xFF64748B),
    accent: Color(0xFF4F46E5),
    success: Color(0xFF16A34A),
    warning: Color(0xFFD97706),
    danger: Color(0xFFDC2626),
    mainWallet: Color(0xFF6366F1),
  );
  static const dark = AppColors(
    bg: Color(0xFF0B0F14),
    surface: Color(0xFF121821),
    surfaceAlt: Color(0xFF18202B),
    border: Color(0xFF1F2733),
    textPrimary: Color(0xFFF2F5F8),
    textSecondary: Color(0xFFB6C2CF),
    textMuted: Color(0xFF94A3B8),
    accent: Color(0xFF818CF8),
    success: Color(0xFF22C55E),
    warning: Color(0xFFF59E0B),
    danger: Color(0xFFF87171),
    mainWallet: Color(0xFF818CF8),
  );

  // ── Pink lembut ──
  static const sakuraLight = AppColors(
    bg: Color(0xFFFFF7FA),
    surface: Color(0xFFFDEFF4),
    surfaceAlt: Color(0xFFFAE3EC),
    border: Color(0xFFF4D3E0),
    textPrimary: Color(0xFF3D2030),
    textSecondary: Color(0xFF6E4A5C),
    textMuted: Color(0xFF85606F),
    accent: Color(0xFFC2477A),
    // "Aman" & pemasukan = pink; hemat = peach; kritis/jebol = merah tua.
    success: Color(0xFFCC3D7A),
    warning: Color(0xFFD9733F),
    danger: Color(0xFFB91C3C),
    mainWallet: Color(0xFFA978DC),
    palette: AppPalette.sakura,
  );
  static const sakuraDark = AppColors(
    bg: Color(0xFF1C1217),
    surface: Color(0xFF241920),
    surfaceAlt: Color(0xFF2E2028),
    border: Color(0xFF3B2A33),
    textPrimary: Color(0xFFFBEFF4),
    textSecondary: Color(0xFFE2C5D2),
    textMuted: Color(0xFFBC97A8),
    accent: Color(0xFFF5A3C2),
    success: Color(0xFFF5A3C2),
    warning: Color(0xFFF5AE88),
    danger: Color(0xFFFF6B7A),
    mainWallet: Color(0xFFC9A6F0),
    palette: AppPalette.sakura,
  );

  // ── Alam: lumut & krem ──
  static const alamLight = AppColors(
    bg: Color(0xFFFAF8F2),
    surface: Color(0xFFF3EFE4),
    surfaceAlt: Color(0xFFEAE4D5),
    border: Color(0xFFE0D8C5),
    textPrimary: Color(0xFF232B20),
    textSecondary: Color(0xFF4D5745),
    textMuted: Color(0xFF676E5C),
    accent: Color(0xFF4E7A45),
    success: Color(0xFF3F7D2C),
    warning: Color(0xFFB45309),
    danger: Color(0xFFB91C1C),
    mainWallet: Color(0xFF5B7A99),
    palette: AppPalette.alam,
  );
  static const alamDark = AppColors(
    bg: Color(0xFF131611),
    surface: Color(0xFF1B1F18),
    surfaceAlt: Color(0xFF232820),
    border: Color(0xFF2F352A),
    textPrimary: Color(0xFFEEF1E8),
    textSecondary: Color(0xFFC6CDB9),
    textMuted: Color(0xFF9DA68F),
    accent: Color(0xFFA9C98F),
    success: Color(0xFF86C26B),
    warning: Color(0xFFF2B35B),
    danger: Color(0xFFF08A7E),
    mainWallet: Color(0xFF93AECB),
    palette: AppPalette.alam,
  );

  static AppColors resolve(AppPalette p, Brightness b) {
    final dk = b == Brightness.dark;
    return switch (p) {
      AppPalette.classic => dk ? dark : light,
      AppPalette.sakura => dk ? sakuraDark : sakuraLight,
      AppPalette.alam => dk ? alamDark : alamLight,
    };
  }

  static AppColors of(BuildContext c) {
    final t = Theme.of(c);
    return t.extension<AppColors>() ??
        (t.brightness == Brightness.dark ? dark : light);
  }

  /// Warna teks di atas [accent] (tombol utama, FAB).
  Color get onAccent =>
      accent.computeLuminance() > .4 ? const Color(0xFF111318) : Colors.white;

  @override
  AppColors copyWith({Color? accent}) => AppColors(
      bg: bg,
      surface: surface,
      surfaceAlt: surfaceAlt,
      border: border,
      textPrimary: textPrimary,
      textSecondary: textSecondary,
      textMuted: textMuted,
      accent: accent ?? this.accent,
      success: success,
      warning: warning,
      danger: danger,
      mainWallet: mainWallet,
      palette: palette);

  @override
  AppColors lerp(AppColors? o, double t) {
    if (o == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppColors(
        bg: l(bg, o.bg),
        surface: l(surface, o.surface),
        surfaceAlt: l(surfaceAlt, o.surfaceAlt),
        border: l(border, o.border),
        textPrimary: l(textPrimary, o.textPrimary),
        textSecondary: l(textSecondary, o.textSecondary),
        textMuted: l(textMuted, o.textMuted),
        accent: l(accent, o.accent),
        success: l(success, o.success),
        warning: l(warning, o.warning),
        danger: l(danger, o.danger),
        mainWallet: l(mainWallet, o.mainWallet),
        palette: t < .5 ? palette : o.palette);
  }
}

/// Skala tipografi tunggal. Pakai ini, jangan angka fontSize lepas.
abstract final class AppText {
  static const caption = 12.0; // label kecil, keterangan, badge
  static const small = 13.0; // teks sekunder
  static const body = 15.0; // teks utama
  static const title = 17.0; // judul kartu / baris
  static const heading = 22.0; // judul bagian
  static const page = 28.0; // judul halaman
  static const hero = 40.0; // angka utama (sisa jatah, nominal)
}

/// Skala radius sudut.
abstract final class AppRadius {
  static const sm = 10.0; // chip kecil, ikon
  static const md = 14.0; // input, tombol, baris
  static const lg = 20.0; // kartu
}

/// Warna dekoratif (kategori/dompet/ikon) mengikuti palet aktif.
Color tinted(Color c) => AppColors.current.tint(c);

class WalletMeta {
  const WalletMeta(this.code, this.name, this.rawColor, this.icon);
  final String code;
  final String name;

  /// Warna tersimpan (DB / bawaan). Tampilkan lewat [color].
  final Color rawColor;
  final IconData icon;

  /// Warna tampil, mengikuti palet aktif.
  Color get color => tinted(rawColor);

  /// Utama mengikuti palet aktif (lihat [AppColors.mainWallet]).
  static WalletMeta get main => WalletMeta(
      'main', 'Utama', mainColor, Icons.account_balance_wallet_outlined);
  static Color mainColor = AppColors.light.mainWallet;

  /// Jatah pertama (default bila daftar jatah belum dimuat).
  static const allowance = WalletMeta(
      'allowance', 'Jatah', Color(0xFF10B981), Icons.event_available_outlined);
  static const savings = WalletMeta(
      'savings', 'Tabungan', Color(0xFFF59E0B), Icons.savings_outlined);

  static List<WalletMeta> _pockets = const [allowance];
  static Map<String, WalletMeta> _archived = const {};

  /// Daftarkan jatah aktif (urut tampil) dan jatah yang sudah dihapus
  /// (agar riwayat lama tetap bernama). Dipanggil CoreController.
  static void register(
      List<WalletMeta> active, Map<String, WalletMeta> archived) {
    _pockets = active.isEmpty ? const [allowance] : List.unmodifiable(active);
    _archived = Map.unmodifiable(archived);
  }

  /// Jatah aktif.
  static List<WalletMeta> get pockets => _pockets;

  /// Semua dompet aktif: Utama, jatah-jatah, Tabungan.
  static List<WalletMeta> get all => [main, ..._pockets, savings];

  static WalletMeta of(String code) {
    for (final w in all) {
      if (w.code == code) return w;
    }
    return _archived[code] ?? main;
  }

  /// Ikon sesuai tipe periode jatah.
  static IconData iconForPlanType(String type) => switch (type) {
        'weekly' => Icons.date_range_rounded,
        'monthly' => Icons.calendar_month_rounded,
        'custom_days' => Icons.event_repeat_rounded,
        _ => Icons.today_rounded,
      };
}

IconData iconFor(String? name) {
  switch (name) {
    case 'utensils':
      return Icons.restaurant;
    case 'bus':
      return Icons.directions_bus_outlined;
    case 'shopping-cart':
      return Icons.shopping_cart_outlined;
    case 'coffee':
      return Icons.local_cafe_outlined;
    case 'wifi':
      return Icons.wifi;
    case 'heart-pulse':
      return Icons.favorite_border;
    case 'home':
      return Icons.home_outlined;
    case 'book':
      return Icons.menu_book_outlined;
    case 'film':
      return Icons.movie_outlined;
    case 'gift':
      return Icons.card_giftcard;
    case 'credit-card':
      return Icons.credit_card;
    case 'salary':
      return Icons.payments_outlined;
    case 'star':
      return Icons.star_border;
    case 'wallet':
      return Icons.account_balance_wallet_outlined;
    case 'calendar-check':
      return Icons.event_available_outlined;
    case 'piggy-bank':
      return Icons.savings_outlined;
    default:
      return Icons.more_horiz;
  }
}

ThemeData buildTheme(Brightness b, [AppPalette p = AppPalette.classic]) {
  final c = AppColors.resolve(p, b);
  final base = ThemeData(brightness: b, useMaterial3: true);
  const tab = [ui.FontFeature.tabularFigures()];
  final rMd = BorderRadius.circular(AppRadius.md);
  return base.copyWith(
    extensions: [c],
    scaffoldBackgroundColor: c.bg,
    canvasColor: c.bg,
    colorScheme: ColorScheme.fromSeed(seedColor: c.accent, brightness: b)
        .copyWith(
            primary: c.accent,
            onPrimary: c.onAccent,
            surface: c.surface,
            error: c.danger,
            onSurface: c.textPrimary),
    dividerColor: c.border,
    dividerTheme: DividerThemeData(color: c.border, thickness: 1, space: 1),
    appBarTheme: AppBarTheme(
        backgroundColor: c.bg,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: c.textPrimary,
        titleTextStyle: TextStyle(
            color: c.textPrimary,
            fontSize: AppText.title,
            fontWeight: FontWeight.w600)),
    textTheme: base.textTheme
        .apply(bodyColor: c.textPrimary, displayColor: c.textPrimary)
        .copyWith(
            bodyMedium: TextStyle(
                fontSize: AppText.body,
                height: 1.5,
                color: c.textPrimary,
                fontFeatures: tab)),
    inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.surfaceAlt,
        hintStyle: TextStyle(color: c.textMuted),
        border:
            OutlineInputBorder(borderRadius: rMd, borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
            borderRadius: rMd,
            borderSide: BorderSide(color: c.accent.withValues(alpha: .6))),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14)),
    elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
            backgroundColor: c.accent,
            foregroundColor: c.onAccent,
            minimumSize: const Size.fromHeight(52),
            elevation: 0,
            shape: RoundedRectangleBorder(borderRadius: rMd),
            textStyle:
                const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
    filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
            backgroundColor: c.accent,
            foregroundColor: c.onAccent,
            shape: RoundedRectangleBorder(borderRadius: rMd))),
    outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
            foregroundColor: c.textPrimary,
            minimumSize: const Size.fromHeight(48),
            side: BorderSide(color: c.border),
            shape: RoundedRectangleBorder(borderRadius: rMd))),
    textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: c.accent)),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: c.accent, foregroundColor: c.onAccent),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: c.accent),
    switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected) ? Colors.white : c.textMuted),
        trackColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? c.accent : c.surfaceAlt),
        trackOutlineColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? c.accent : c.border)),
    chipTheme: base.chipTheme.copyWith(
        backgroundColor: c.surfaceAlt,
        selectedColor: c.accent.withValues(alpha: .16),
        side: BorderSide.none,
        shape: const StadiumBorder(),
        labelStyle: TextStyle(
            color: c.textPrimary,
            fontSize: AppText.small,
            fontWeight: FontWeight.w500)),
    dialogTheme: DialogThemeData(
        backgroundColor: c.bg,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.lg))),
    bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.bg,
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)))),
  );
}
