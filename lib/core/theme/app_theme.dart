import 'dart:ui' as ui;
import 'package:flutter/material.dart';

/// Token warna sesuai PRD §10.2 (light + dark, kontras AA).
class AppColors {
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
  );

  static AppColors of(BuildContext c) =>
      Theme.of(c).brightness == Brightness.dark ? dark : light;
}

class WalletMeta {
  const WalletMeta(this.code, this.name, this.color, this.icon);
  final String code;
  final String name;
  final Color color;
  final IconData icon;

  static const main = WalletMeta('main', 'Utama', Color(0xFF6366F1),
      Icons.account_balance_wallet_outlined);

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

ThemeData buildTheme(Brightness b) {
  final c = b == Brightness.dark ? AppColors.dark : AppColors.light;
  final base = ThemeData(brightness: b, useMaterial3: true);
  const tab = [ui.FontFeature.tabularFigures()];
  return base.copyWith(
    scaffoldBackgroundColor: c.bg,
    colorScheme: ColorScheme.fromSeed(seedColor: c.accent, brightness: b)
        .copyWith(
            primary: c.accent,
            surface: c.surface,
            error: c.danger,
            onSurface: c.textPrimary),
    dividerColor: c.border,
    appBarTheme: AppBarTheme(
        backgroundColor: c.bg,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: c.textPrimary,
        titleTextStyle: TextStyle(
            color: c.textPrimary, fontSize: 18, fontWeight: FontWeight.w600)),
    textTheme: base.textTheme
        .apply(bodyColor: c.textPrimary, displayColor: c.textPrimary)
        .copyWith(
            bodyMedium: TextStyle(
                fontSize: 15,
                height: 1.5,
                color: c.textPrimary,
                fontFeatures: tab)),
    inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.surfaceAlt,
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide.none),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14)),
    elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
            backgroundColor: c.accent,
            foregroundColor:
                b == Brightness.dark ? const Color(0xFF0B0F14) : Colors.white,
            minimumSize: const Size.fromHeight(52),
            elevation: 0,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            textStyle:
                const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
    outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
            foregroundColor: c.textPrimary,
            minimumSize: const Size.fromHeight(48),
            side: BorderSide(color: c.border),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14)))),
    chipTheme: base.chipTheme.copyWith(
        backgroundColor: c.surfaceAlt,
        side: BorderSide.none,
        shape: const StadiumBorder(),
        labelStyle: TextStyle(
            color: c.textPrimary, fontSize: 13, fontWeight: FontWeight.w500)),
    bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.bg,
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)))),
  );
}
