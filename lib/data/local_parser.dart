import 'package:jatah/core/utils/date_util.dart';

class ParsedDraft {
  ParsedDraft({
    required this.kind,
    required this.amount,
    this.categoryId,
    this.wallet,
    this.from,
    this.to,
    required this.date,
    this.note = '',
    this.confidence = 0.9,
  });
  final String kind; // expense | income | transfer
  final int amount;
  final String? categoryId;
  final String? wallet; // sumber single (expense) / tujuan (income)
  final String? from;
  final String? to;
  final DateTime date;
  final String note;
  final double confidence;
}

/// Parser offline (§13.5): regex + keyword map, tanpa API.
class LocalParser {
  static final _amtRe = RegExp(
      // Akhiran juga menerima variasi/typo umum: rbu, rebu, jta.
      r'(\d{1,3}(?:\.\d{3})+|\d+(?:[.,]\d+)?)\s*(k|rb|rbu|rebu|ribu|jt|jta|juta)?(?![a-z0-9])',
      caseSensitive: false);
  static const _spokenNumberWord =
      r'(?:nol|se|satu|dua|tiga|empat|lima|enam|tujuh|delapan|sembilan|sepuluh|sebelas|belas|puluh|ratus|seratus|ribu|seribu|juta|sejuta)';
  static final _spokenAmtRe = RegExp(
      '\\b((?:$_spokenNumberWord\\s+)*(?:ribu|seribu|juta|sejuta))\\b',
      caseSensitive: false);
  static const _spokenDigit = {
    'nol': 0,
    'se': 1,
    'satu': 1,
    'dua': 2,
    'tiga': 3,
    'empat': 4,
    'lima': 5,
    'enam': 6,
    'tujuh': 7,
    'delapan': 8,
    'sembilan': 9,
    'sepuluh': 10,
    'sebelas': 11,
    'seratus': 100,
  };

  static int? _toInt(RegExpMatch m) {
    var n = m.group(1)!;
    final suf = (m.group(2) ?? '').toLowerCase();
    if (suf.isEmpty)
      return int.tryParse(n.replaceAll('.', '').replaceAll(',', ''));
    final v = double.tryParse(n.replaceAll(',', '.'));
    if (v == null) return null;
    final mult = suf.startsWith('j') ? 1000000 : 1000; // k/rb… vs jt/juta
    return (v * mult).round();
  }

  /// "15k", "15.000", or "dua puluh ribu" → 15000/20000. Null if unrecognized.
  static int? parseAmount(String s) {
    final text = s.toLowerCase();
    final numeric = _amtRe.firstMatch(text);
    if (numeric != null) return _toInt(numeric);
    final spoken = _spokenAmtRe.firstMatch(text);
    return spoken == null ? null : _spokenToInt(spoken.group(1)!);
  }

  static int? _spokenToInt(String phrase) {
    var total = 0;
    var current = 0;
    for (final word in phrase.split(RegExp(r'\s+'))) {
      final digit = _spokenDigit[word];
      if (digit != null) {
        current += digit;
      } else if (word == 'belas') {
        current = (current == 0 ? 1 : current) + 10;
      } else if (word == 'puluh') {
        current = (current == 0 ? 1 : current) * 10;
      } else if (word == 'ratus') {
        current = (current == 0 ? 1 : current) * 100;
      } else if (word == 'seribu' || word == 'ribu') {
        total += (current == 0 ? 1 : current) * 1000;
        current = 0;
      } else if (word == 'sejuta' || word == 'juta') {
        total += (current == 0 ? 1 : current) * 1000000;
        current = 0;
      } else {
        return null;
      }
    }
    final amount = total + current;
    return amount > 0 ? amount : null;
  }

  static const _walletAlias = {
    'utama': 'main',
    'modal': 'main',
    'tabungan': 'savings',
    'jatah': 'allowance',
    'jatah harian': 'allowance',
  };
  static const _transferWallet =
      r'(?:(?:rekening|dompet|wallet)\s+)?(utama|modal|tabungan|jatah(?:\s+harian)?)';

  static String? _transferWalletCode(String? value) {
    final name = (value ?? '')
        .replaceFirst(RegExp(r'^(rekening|dompet|wallet)\s+'), '')
        .trim();
    return _walletAlias[name];
  }

  /// Nama jatah (huruf kecil) → kode dompet. Diisi CoreController saat refresh
  /// agar "dari jatah bensin" / "pakai kos" menunjuk jatah yang tepat.
  static Map<String, String> pocketNames = const {};

  /// Jatah yang disebut namanya, mis. "dari jatah bensin", "pakai makan".
  static String? explicitPocket(String text) {
    if (pocketNames.isEmpty) return null;
    final names = pocketNames.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length)); // nama terpanjang dulu
    final alt = names.map(RegExp.escape).join('|');
    final m = RegExp(
            r'\b(?:dari|pakai|gunakan|ke|di)\s+(?:jatah\s+)?(' + alt + r')\b')
        .firstMatch(text.toLowerCase());
    return m == null ? null : pocketNames[m.group(1)];
  }

  static String? explicitWallet(String text) {
    final pocket = explicitPocket(text);
    if (pocket != null) return pocket;
    final pattern = RegExp(
        r'\b(?:dari|pakai|gunakan|di|ke)\s+(?:(?:rekening|dompet|wallet)\s+)?(utama|modal|tabungan|jatah(?:\s+harian)?)\b');
    String? wallet;
    for (final match in pattern.allMatches(text.toLowerCase())) {
      wallet = _transferWalletCode(match.group(1));
    }
    return wallet;
  }

  static String resolveExpenseWallet(String text, Object? aiChoice) {
    final explicit = explicitWallet(text);
    if (explicit != null) return explicit;
    if (aiChoice is String &&
        (const {'auto', 'allowance', 'savings', 'main'}.contains(aiChoice) ||
            pocketNames.containsValue(aiChoice))) {
      return aiChoice;
    }
    return 'auto';
  }

  static bool _hasUnresolvedWalletIntent(String text) {
    if (explicitWallet(text) != null) return false;
    return RegExp(
            r'\b(?:dari|pakai|gunakan|ke)\s+(?:(?:rekening|dompet)\s+)?[a-z]+')
        .hasMatch(text.toLowerCase());
  }

  static const _keywords = <String, String>{
    'makan': 'c_food',
    'nasi': 'c_food',
    'batagor': 'c_food',
    'siomay': 'c_food',
    'gorengan': 'c_food',
    'martabak': 'c_food',
    'sate': 'c_food',
    'soto': 'c_food',
    'bubur': 'c_food',
    'pecel': 'c_food',
    'roti': 'c_food',
    'galon': 'c_grocery',
    'beras': 'c_grocery',
    'gas': 'c_grocery',
    'elpiji': 'c_grocery',
    'telur': 'c_grocery',
    'sayur': 'c_grocery',
    'minyak': 'c_grocery',
    'warteg': 'c_food',
    'ayam': 'c_food',
    'mie': 'c_food',
    'bakso': 'c_food',
    'bensin': 'c_transport',
    'gojek': 'c_transport',
    'grab': 'c_transport',
    'ojek': 'c_transport',
    'parkir': 'c_transport',
    'bus': 'c_transport',
    'angkot': 'c_transport',
    'kopi': 'c_coffee',
    'coffee': 'c_coffee',
    'jajan': 'c_coffee',
    'snack': 'c_coffee',
    'boba': 'c_coffee',
    'pulsa': 'c_phone',
    'kuota': 'c_phone',
    'internet': 'c_phone',
    'wifi': 'c_phone',
    'obat': 'c_health',
    'dokter': 'c_health',
    'apotek': 'c_health',
    'kos': 'c_home',
    'kontrakan': 'c_home',
    'listrik': 'c_home',
    'air': 'c_home',
    'laundry': 'c_home',
    'sabun': 'c_grocery',
    'shampo': 'c_grocery',
    'indomaret': 'c_grocery',
    'alfamart': 'c_grocery',
    'grocery': 'c_grocery',
    'buku': 'c_edu',
    'kursus': 'c_edu',
    'spp': 'c_edu',
    'fotokopi': 'c_edu',
    'nonton': 'c_fun',
    'game': 'c_fun',
    'bioskop': 'c_fun',
    'netflix': 'c_fun',
    'spotify': 'c_fun',
    'sedekah': 'c_social',
    'donasi': 'c_social',
    'kado': 'c_social',
    'nikahan': 'c_social',
    'cicilan': 'c_loan',
    'angsuran': 'c_loan',
    'paylater': 'c_loan',
  };

  static String categoryFor(String text) {
    for (final w in text.toLowerCase().split(RegExp(r'[^a-z]+'))) {
      final c = _keywords[w];
      if (c != null) return c;
    }
    return 'c_other';
  }

  // ───────────── Saring maksud: bukan setiap angka = pengeluaran ─────────────

  static final _explicitRecord =
      RegExp(r'^\s*(tolong\s+)?(catat|catatkan|simpan|input)\b');

  /// Pertanyaan, pengandaian, atau rencana — mis. "jika beli aquarium 600k
  /// cukup sampai kapan?", "mau beli hp 3jt, boleh?". Tidak boleh dicatat.
  static bool isQuestionOrHypothetical(String text) {
    final t = text.toLowerCase();
    if (_explicitRecord.hasMatch(t)) return false;
    if (t.contains('?')) return true;
    return RegExp(
            r'\b(jika|jikalau|kalau|kalo|klo|seandainya|andai(kan)?|misal(nya)?|'
            r'apakah|apa|berapa|brp|kapan|gimana|gmn|bagaimana|bisa(kah)?|'
            r'cukup|sampai|sampe|bertahan|boleh(kah)?|sebaiknya|mending|'
            r'rencana|mau|pengen|pingin|ingin|niat|hitung(in|kan)?|'
            r'estimasi|perkiraan|kira[- ]kira|simulasi(kan)?)\b')
        .hasMatch(t);
  }

  /// Merujuk transaksi sebelumnya ("yang tadi jadi 20k", "salah, harusnya
  /// 25rb") — perlu konteks percakapan, jadi serahkan ke AI.
  static bool isFollowUp(String text) {
    final t = text.toLowerCase();
    return RegExp(r'\b(yang|yg)\s+(tadi|barusan|itu|kemarin)\b|'
            r'\b(jadi|harusnya|seharusnya|bukan|salah|ubah|ganti|koreksi|'
            r'edit|hapus|batal(kan)?|revisi)\b')
        .hasMatch(t);
  }

  /// Uang MASUK — bukan pengeluaran walau ada nominal: "nemu uang 50k di
  /// saku", "dikasih ibu 100k", "refund 20k", "tambahkan 50k ke utama".
  static final _incomeCue = RegExp(
      r'\b(nemu|menemukan|ketemu|temukan|dapat|dapet|mendapat(kan)?|dikasih|'
      r'dikasi|diberi|dikirim(in)?|hadiah|bonus|thr|gaji|gajian|pemasukan|'
      r'pendapatan|refund|cashback|kembalian|uang masuk|terima(?!\s+kasih)|'
      r'menerima|top ?up|isi saldo|setor(an)?|tambah(?:kan|in)?\s+(?:saldo|ke)\b)');

  static bool isIncome(String text) =>
      text.trimLeft().startsWith('+') ||
      _incomeCue.hasMatch(text.toLowerCase());

  /// Jumlah nominal yang disebut ("makan 15k dan galon 22k" → 2).
  static int amountCount(String text) {
    final t = text.toLowerCase();
    return _amtRe.allMatches(t).length + _spokenAmtRe.allMatches(t).length;
  }

  static final _filler =
      RegExp(r'\b(saya|aku|gue|gw|ane|tadi|barusan|habis|abis|udah|sudah|beli|'
          r'membeli|bayar|membayar|buat|untuk|harga(nya)?|seharga|total|catat|'
          r'catatkan|tolong|dong|ya|yg|yang|nih|deh)\b');

  /// Rapikan catatan: buang kata pengisi ("saya beli makan" → "makan").
  static String _cleanNote(String note) => note
      .replaceAll(_filler, ' ')
      .replaceAll(RegExp(r'[,.;:!]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// Ambil penanda tanggal ("tgl 5", "kemarin") → (tanggal, teks sisa).
  static (DateTime, String) _extractDate(String t, DateTime today) {
    var date = dOnly(today);
    final tgl = RegExp(r'\btgl\s?(\d{1,2})\b').firstMatch(t);
    if (tgl != null) {
      final n = int.parse(tgl.group(1)!);
      var d = DateTime(today.year, today.month, n);
      if (d.month != today.month || d.isAfter(today)) {
        d = DateTime(today.year, today.month - 1, n);
      }
      date = d;
      t = t.replaceFirst(tgl.group(0)!, ' ');
    }
    final kmrn = RegExp(r'\b(kemarin|kmrn)\b').firstMatch(t);
    if (kmrn != null) {
      date = addDays(dOnly(today), -1);
      t = t.replaceFirst(kmrn.group(0)!, ' ');
    }
    return (date, t);
  }

  /// Beberapa pengeluaran sekaligus: "makan 15k dan galon 22k sama batagor
  /// 10k" → 3 draft. Satu nominal → sama seperti [parse]. Null bila maksudnya
  /// pertanyaan/rujukan atau kalimatnya tidak bisa dipecah dengan yakin
  /// (biar AI yang menangani).
  static List<ParsedDraft>? parseMany(String input, DateTime today) {
    final raw = input.toLowerCase().trim();
    if (raw.isEmpty) return null;
    if (isQuestionOrHypothetical(raw) || isFollowUp(raw)) return null;
    var (date, t) = _extractDate(raw, today);
    if (amountCount(t) <= 1) {
      final one = parse(input, today);
      return one == null || one.confidence < 0.8 ? null : [one];
    }
    // Multi hanya untuk pengeluaran.
    if (isIncome(t) || RegExp(r'\b(transfer|trasfer|pindah)\b').hasMatch(t)) {
      return null;
    }
    // Dompet yang disebut sekali berlaku untuk semua item.
    final walletRe = RegExp(
        r'\b(?:dari|pakai|gunakan)\s+(?:(?:rekening|dompet|wallet)\s+)?(?:jatah\s+)?([a-z]+(?:\s+harian)?)\b');
    final wm = walletRe.allMatches(t).toList();
    String? wallet;
    if (wm.length == 1) {
      wallet = explicitWallet(wm.first.group(0)!);
      if (wallet == null) return null; // dompet tak dikenal → AI
      t = t.replaceFirst(wm.first.group(0)!, ' ');
    } else if (wm.length > 1) {
      return null;
    }
    final pieces = t
        .split(RegExp(
            r'\s*(?:,|;|\n|&|\b(?:dan|sama|terus|trus|lalu|plus|serta|juga|sm|dn)\b)\s*'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    // Potongan tanpa nominal digabung ke potongan berikutnya
    // ("makan sama teman 50k" tetap satu item).
    final chunks = <String>[];
    var carry = '';
    for (final p in pieces) {
      final s = '$carry $p'.trim();
      if (amountCount(p) == 0) {
        carry = s;
      } else {
        chunks.add(s);
        carry = '';
      }
    }
    if (carry.isNotEmpty) {
      if (chunks.isEmpty) return null;
      chunks[chunks.length - 1] = '${chunks.last} $carry';
    }
    if (chunks.length < 2) return null;
    final out = <ParsedDraft>[];
    for (final c in chunks) {
      if (amountCount(c) != 1) return null;
      final p = parse(c, date);
      if (p == null || p.kind != 'expense' || p.confidence < 0.8) return null;
      out.add(ParsedDraft(
          kind: 'expense',
          amount: p.amount,
          categoryId: p.categoryId,
          wallet: p.wallet ?? wallet,
          date: date,
          note: p.note,
          confidence: p.confidence));
    }
    return out;
  }

  static ParsedDraft? parse(String input, DateTime today) {
    var t = input.toLowerCase().trim();
    if (t.isEmpty) return null;
    if (isQuestionOrHypothetical(t) || isFollowUp(t)) return null;
    final DateTime date;
    (date, t) = _extractDate(t, today);

    // Transfer intent must be checked before the general amount/expense parser.
    final isTransfer = RegExp(r'\b(transfer|trasfer|pindah)\b').hasMatch(t);
    final tr = RegExp('\\b(?:transfer|trasfer|pindah)\\b\\s+(?:uang\\s+)?'
            '(?:.+?\\s+)?dari\\s+$_transferWallet\\s+ke\\s+$_transferWallet\\b')
        .firstMatch(t);
    if (tr != null) {
      final a = parseAmount(t);
      final from = _transferWalletCode(tr.group(1));
      final to = _transferWalletCode(tr.group(2));
      if (a != null && a > 0 && from != null && to != null && from != to) {
        return ParsedDraft(
            kind: 'transfer',
            amount: a,
            from: from,
            to: to,
            date: date,
            note: 'Transfer',
            confidence: 0.95);
      }
      return null;
    }
    if (isTransfer) return null;

    // income: "+500k ke utama"
    final inc = RegExp(
            r'^\+\s*(.+?)(?:\s+ke\s+(utama|modal|tabungan|jatah))?(?:\s+(.*))?$')
        .firstMatch(t);
    if (inc != null) {
      final a = parseAmount(inc.group(1)!);
      if (a != null && a > 0) {
        final note = (inc.group(3) ?? 'Pemasukan').trim();
        return ParsedDraft(
            kind: 'income',
            amount: a,
            wallet: _walletAlias[inc.group(2) ?? 'utama'],
            date: date,
            note: note.isEmpty ? 'Pemasukan' : note,
            confidence: 0.9);
      }
    }

    // income: kalimat uang masuk ("nemu uang 50k di saku, tambahkan ke
    // utama"). Dompet tujuan = yang disebut, default Utama.
    if (_incomeCue.hasMatch(t)) {
      if (amountCount(t) != 1) return null;
      final a = parseAmount(t);
      if (a == null || a <= 0) return null;
      final dest = explicitWallet(t) ?? 'main';
      var note = t
          .replaceAll(
              RegExp(r'\b(?:ke|di)\s+(?:(?:rekening|dompet|wallet)\s+)?'
                  r'(?:utama|modal|tabungan|jatah(?:\s+harian)?)\b'),
              ' ')
          .replaceAll(_amtRe, ' ')
          .replaceAll(_spokenAmtRe, ' ')
          .replaceAll(
              RegExp(r'\b(tambah(kan|in)?|masukkan|masukin|ke|uang)\b'), ' ');
      note = _cleanNote(note);
      return ParsedDraft(
          kind: 'income',
          amount: a,
          wallet: dest,
          date: date,
          note: note.isEmpty ? 'Pemasukan' : note,
          confidence: 0.85);
    }

    // expense
    String? wallet;
    final dari = RegExp(
            r'\b(?:dari|pakai|gunakan|di|ke)\s+(?:(?:rekening|dompet|wallet)\s+)?(utama|modal|tabungan|jatah(?:\s+harian)?)\b')
        .firstMatch(t);
    if (dari != null) {
      wallet = _transferWalletCode(dari.group(1));
      t = t.replaceFirst(dari.group(0)!, ' ');
    }
    if (_hasUnresolvedWalletIntent(t)) return null;
    // Lebih dari satu nominal → bukan satu pengeluaran (lihat [parseMany]).
    if (amountCount(t) > 1) return null;
    final numeric = _amtRe.firstMatch(t);
    final spoken = numeric == null ? _spokenAmtRe.firstMatch(t) : null;
    final m = numeric ?? spoken;
    if (m == null) return null;
    final a =
        numeric != null ? _toInt(numeric) : _spokenToInt(spoken!.group(1)!);
    if (a == null || a <= 0) return null;
    var note = _cleanNote('${t.substring(0, m.start)} ${t.substring(m.end)}');
    final cat = categoryFor(note);
    final conf = (cat != 'c_other' || note.isNotEmpty) ? 0.9 : 0.6;
    if (note.isEmpty) note = 'Pengeluaran';
    return ParsedDraft(
        kind: 'expense',
        amount: a,
        categoryId: cat,
        wallet: wallet,
        date: date,
        note: note,
        confidence: conf);
  }
}
