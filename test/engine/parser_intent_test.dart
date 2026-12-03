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
}
