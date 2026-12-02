const _hari = ['Sen', 'Sel', 'Rab', 'Kam', 'Jum', 'Sab', 'Min'];
const _bulan = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'Mei',
  'Jun',
  'Jul',
  'Agu',
  'Sep',
  'Okt',
  'Nov',
  'Des'
];

String two(int n) => n.toString().padLeft(2, '0');
DateTime dOnly(DateTime d) => DateTime(d.year, d.month, d.day);
DateTime addDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);

/// a - b dalam hari kalender (aman DST).
int diffDays(DateTime a, DateTime b) => DateTime.utc(a.year, a.month, a.day)
    .difference(DateTime.utc(b.year, b.month, b.day))
    .inDays;

String ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${two(d.month)}-${two(d.day)}';

DateTime parseYmd(String s) {
  final p = s.split('-');
  return DateTime(int.parse(p[0]), int.parse(p[1]), int.parse(p[2]));
}

int daysInMonth(int y, int m) => DateTime(y, m + 1, 0).day;

/// Tanggal efektif memakai batas hari (BR-08).
DateTime effectiveDate(DateTime now, int boundaryHour) =>
    dOnly(now.subtract(Duration(hours: boundaryHour)));

String fmtDate(DateTime d) =>
    '${_hari[d.weekday - 1]}, ${d.day} ${_bulan[d.month - 1]} ${d.year}';
String fmtShort(DateTime d) => '${d.day} ${_bulan[d.month - 1]}';
String fmtLocalDate(String s) => fmtDate(parseYmd(s));
String fmtTime(DateTime d) => '${two(d.hour)}:${two(d.minute)}';
