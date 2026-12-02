/// Semua uang = integer Rupiah. Tidak ada double.
class Money {
  static const int max = 999999999999;

  static String fmt(int v, {bool symbol = true}) {
    final neg = v < 0;
    final s = v.abs().toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write('.');
      b.write(s[i]);
    }
    return '${neg ? '-' : ''}${symbol ? 'Rp' : ''}$b';
  }

  /// Format ringkas: 45000 → Rp45rb, 1500000 → Rp1,5jt, 2000000000 → Rp2M.
  static String short(int v) {
    final neg = v < 0;
    final a = v.abs();
    String unit(double x, String u) {
      final s = x >= 100 ? x.round().toString() : x.toStringAsFixed(1);
      return '${s.endsWith('.0') ? s.substring(0, s.length - 2) : s.replaceAll('.', ',')}$u';
    }

    final body = a < 1000
        ? '$a'
        : a < 1000000
            ? unit(a / 1000, 'rb')
            : a < 1000000000
                ? unit(a / 1000000, 'jt')
                : unit(a / 1000000000, 'M');
    return '${neg ? '-' : ''}Rp$body';
  }

  /// Ambil digit saja dari input teks. Null jika kosong.
  static int? parseDigits(String raw) {
    final d = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (d.isEmpty) return null;
    final clipped = d.length > 12 ? d.substring(0, 12) : d;
    return int.parse(clipped);
  }
}
