/// Evaluator aritmetika aman (tanpa eval): + - * / % ( ) dan angka desimal.
/// Dipakai asisten AI agar hitungan tidak dikarang model.
class Calc {
  Calc._(this._s);
  final String _s;
  int _i = 0;

  /// Mengembalikan null bila ekspresi tidak valid atau hasilnya tak hingga.
  static double? eval(String expr) {
    final cleaned = expr
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll('x', '*')
        .replaceAll('×', '*')
        .replaceAll(':', '/')
        .replaceAll('÷', '/');
    if (cleaned.isEmpty || cleaned.length > 200) return null;
    if (!RegExp(r'^[0-9.+\-*/%()]+$').hasMatch(cleaned)) return null;
    try {
      final p = Calc._(cleaned);
      final v = p._expr();
      if (p._i != cleaned.length || v.isNaN || v.isInfinite) return null;
      return v;
    } catch (_) {
      return null;
    }
  }

  String? get _peek => _i < _s.length ? _s[_i] : null;

  double _expr() {
    var v = _term();
    while (_peek == '+' || _peek == '-') {
      final op = _s[_i++];
      final r = _term();
      v = op == '+' ? v + r : v - r;
    }
    return v;
  }

  double _term() {
    var v = _factor();
    while (_peek == '*' || _peek == '/' || _peek == '%') {
      final op = _s[_i++];
      final r = _factor();
      if (op == '*') {
        v *= r;
      } else if (op == '/') {
        if (r == 0) throw const FormatException('div0');
        v /= r;
      } else {
        if (r == 0) throw const FormatException('mod0');
        v %= r;
      }
    }
    return v;
  }

  double _factor() {
    if (_peek == '-') {
      _i++;
      return -_factor();
    }
    if (_peek == '+') {
      _i++;
      return _factor();
    }
    if (_peek == '(') {
      _i++;
      final v = _expr();
      if (_peek != ')') throw const FormatException('paren');
      _i++;
      return v;
    }
    final start = _i;
    while (_peek != null && RegExp(r'[0-9.]').hasMatch(_peek!)) {
      _i++;
    }
    if (start == _i) throw const FormatException('num');
    return double.parse(_s.substring(start, _i));
  }
}
