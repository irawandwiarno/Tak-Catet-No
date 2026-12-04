import 'package:flutter_test/flutter_test.dart';
import 'package:jatah/data/local_parser.dart';

void main() {
  final today = DateTime(2026, 12, 3);

  test('Beberapa pengeluaran dalam satu kalimat', () {
    final r = LocalParser.parseMany(
        'saya beli makan 15k dan beli galon 22k sama beli batagor 10k', today)!;
    expect(r.map((d) => d.amount), [15000, 22000, 10000]);
    expect(r.map((d) => d.note), ['makan', 'galon', 'batagor']);
    expect(r.map((d) => d.categoryId), ['c_food', 'c_grocery', 'c_food']);
    expect(r.every((d) => d.kind == 'expense'), isTrue);
  });

  test('Pemisah koma, tanggal & dompet berlaku untuk semua item', () {
    final r = LocalParser.parseMany(
        'kemarin kopi 18k, parkir 5rb, bensin 20rb dari tabungan', today)!;
    expect(r.map((d) => d.amount), [18000, 5000, 20000]);
    expect(r.every((d) => d.date == DateTime(2026, 12, 2)), isTrue);
    expect(r.every((d) => d.wallet == 'savings'), isTrue);
  });

  test('Satu item tetap jalan; "makan sama teman" tidak dipecah', () {
    expect(LocalParser.parseMany('makan 15k', today)!.single.amount, 15000);
    final r =
        LocalParser.parseMany('makan sama teman 50k dan kopi 20k', today)!;
    expect(r.map((d) => d.amount), [50000, 20000]);
    expect(r.first.note, 'makan teman');
  });

  test('Pertanyaan / pengandaian bukan pengeluaran', () {
    for (final s in [
      'jika saya beli aquarium 600k uangku masih cukup sampe kapan',
      'kalau beli hp 3jt boleh?',
      'mau beli sepatu 500k, gimana?',
      'berapa sisa kalau makan 30k per hari',
      'beli tv 2jt cukup ga',
    ]) {
      expect(LocalParser.isQuestionOrHypothetical(s), isTrue, reason: s);
      expect(LocalParser.parse(s, today), isNull, reason: s);
      expect(LocalParser.parseMany(s, today), isNull, reason: s);
    }
  });

  test('Rujukan ke transaksi sebelumnya diserahkan ke AI', () {
    for (final s in [
      'yang tadi jadi 20k',
      'salah, harusnya 25rb',
      'hapus kopi 18k'
    ]) {
      expect(LocalParser.parseMany(s, today), isNull, reason: s);
    }
  });

  test('Perintah eksplisit tetap dicatat', () {
    final r = LocalParser.parseMany('catat makan siang 25k', today)!;
    expect(r.single.amount, 25000);
  });

  test('Kalimat ambigu dengan banyak angka → AI', () {
    expect(LocalParser.parseMany('makan 15k 20k', today), isNull);
    expect(LocalParser.parse('makan 15k 20k', today), isNull);
  });

  test('Uang masuk bukan pengeluaran walau ada nominal', () {
    final a = LocalParser.parseMany(
        'aku menemukan uang di saku celana 50k tambahkan ke wallet utama',
        today)!;
    expect(a.single.kind, 'income');
    expect(a.single.amount, 50000);
    expect(a.single.wallet, 'main');
    final b = LocalParser.parseMany('refund shopee 20rb ke tabungan', today)!;
    expect((b.single.kind, b.single.wallet), ('income', 'savings'));
    expect(LocalParser.parseMany('dikasih ibu 100k', today)!.single.kind,
        'income');
    // "terima kasih" bukan pemasukan.
    expect(LocalParser.isIncome('terima kasih, makan 10k'), isFalse);
  });

  test('Transfer tanpa asal/tujuan lengkap tidak ditebak', () {
    expect(LocalParser.parseMany('trasfer wallet utama 50k', today), isNull);
    final t = LocalParser.parseMany(
        'transfer 50k dari wallet utama ke tabungan', today)!;
    expect((t.single.kind, t.single.from, t.single.to),
        ('transfer', 'main', 'savings'));
  });

  test('Akhiran nominal typo tetap terbaca', () {
    expect(LocalParser.parseAmount('kasih tabungan uang 40rbu'), 40000);
    expect(LocalParser.parseAmount('15rebu'), 15000);
    expect(LocalParser.parseAmount('2jta'), 2000000);
    expect(LocalParser.parseAmount('kode 40rbx'), isNull);
  });
}
