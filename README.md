# Jatah — Dompet Harian (Flutter · GetX · sqflite · Gemini)

Implementasi PRD v1.0. Lihat tabel status di bawah untuk apa yang sudah/belum ada.

## Setup (sekali)
Folder ini hanya berisi `lib/`, `test/`, `pubspec.yaml`. Scaffold Android dibuat Flutter:

```bash
flutter create --org com.jatah --project-name jatah --platforms android ../jatah_scaffold
cp -r ../jatah_scaffold/android ./android     # lalu hapus ../jatah_scaffold
flutter pub get
flutter test                 # golden test §19.1 + kasus T-01..T-14
flutter run
```

Pengaturan Android (`android/app/build.gradle`):
- `applicationId "com.jatah.app"`, `minSdkVersion 21`, `targetSdkVersion 35`
- `AndroidManifest.xml`: `<uses-permission android:name="android.permission.INTERNET"/>` dan `android:usesCleartextTraffic="false"`
- Audit minSdk 21 terhadap `flutter_secure_storage` (lihat `docs/adr/0001-minsdk.md`); bila gagal, naikkan ke 23 dan catat di ADR.

### Windows (desktop)
Butuh mesin Windows 10/11 + Visual Studio 2022 (workload **Desktop development with C++**).

```bash
flutter config --enable-windows-desktop
flutter doctor               # pastikan baris "Visual Studio" ✓
flutter pub get
flutter run -d windows       # debug
flutter build windows        # rilis → build/windows/x64/runner/Release/
```

- Database memakai SQLite via FFI (`sqflite_common_ffi`, library SQLite ikut terbundel otomatis)
  dan disimpan di `%APPDATA%\com.example\Jatah\jatah.db`.
- API key disimpan lewat `flutter_secure_storage` (Windows Credential Locker).
- Bagikan seluruh isi folder `Release/` (exe + dll + `data/`), bukan hanya `.exe`.

Tata letak responsif: lebar ≥ 840 px → navigasi samping + konten dipusatkan (maks 720 px);
sheet/dialog dibatasi lebarnya; klik kanan = tekan lama. Jendela minimum 360×600.

AI (opsional): isi API key di Pengaturan → Asisten AI, atau build pribadi:
`flutter run --dart-define=GEMINI_KEY=xxxx`

## Arsitektur
- `domain/engine/jatah_engine.dart` — SELURUH logika uang: waterfall, refill/sweep, catch-up, void/refund, ganti plan, rekonsiliasi, export/restore. Semua tulis dalam 1 `db.transaction`; saldo hanya berubah lewat `wallet_entries`.
- `domain/engine/allocation_policy.dart` — waterfall murni; dipakai engine **dan** preview UI.
- `domain/engine/period_calc.dart` — periode harian/mingguan/bulanan(clamp)/custom N hari.
- `data/query_repo.dart` — semua SQL baca (log, filter tanggal, statistik). Controller tidak menulis SQL.
- `data/local_parser.dart` — parser offline `makan 15k`, `+500k ke utama`, `transfer 50rb dari utama ke tabungan`.
- `modules/*` — satu folder per fitur (controller + page).

## Status vs PRD
| Modul | Status |
|---|---|
| Engine, DB, golden test §19.1, T-01..T-14 | ✅ ditulis |
| M01 Onboarding (3 langkah) | ✅ |
| M02 Beranda: hero, mini wallet, banner, chat inline, mode privasi | ✅ |
| M03 Input pengeluaran + preview alokasi + Undo + ubah/duplikat | ✅ |
| M04 Dompet + detail + log per dompet (search, tanggal, filter) | ✅ |
| M05 Tambah/Kurang/Koreksi + Transfer + preset | ✅ |
| M06 Riwayat global + detail + void | ✅ (swipe & filter lanjutan belum) |
| M07 Kalender heatmap, stat, bar harian, kategori, insight | ◐ (tanpa donut/line chart/forecast tanggal) |
| M08 Pengaturan jatah (semua tipe, preview, mulai sekarang/berikutnya) | ✅ |
| M10 AI: parser lokal + Gemini (JSON schema), draft + konfirmasi wajib | ◐ lihat deviasi |
| M11 Catch-up sheet + clock guard BR-37 | ✅ |
| M14 Tema, privasi, rekonsiliasi, reset | ◐ |
| M13 Backup | ◐ export/restore JSON via clipboard saja |
| **Belum:** M09 CRUD kategori (kategori seed sudah ada), M12 notifikasi/workmanager, Drive backup, CSV/SAF, app lock PIN/biometrik, l10n `.arb`, font Plus Jakarta/JetBrains Mono, streaming SSE, riwayat sesi AI, varian `list_default`, aksen Emerald |

## Deviasi sadar dari PRD
1. **AI tanpa function-calling**: angka dikirim sebagai ringkasan konteks JSON (agregat, tanpa catatan bebas) di system prompt. Parser lokal dipakai lebih dulu bila confidence ≥ 0.8 (hemat token, offline).
2. **Backdate expense** memakai waterfall dengan saldo saat ini, hanya `period_id`/`local_date` yang mengikuti tanggal.
3. Heatmap kalender memakai grid sendiri (bukan `table_calendar`) untuk mengurangi dependensi.

## Catatan penting
Kode ini **belum pernah dikompilasi atau dijalankan** (tidak ada Flutter SDK di lingkungan pembuatnya). Angka test dihitung manual dari PRD. Langkah pertama: `flutter pub get && flutter analyze && flutter test`, lalu perbaiki error kecil yang muncul — kemungkinan besar API deprecated (`DropdownButtonFormField.value`, `withValues`) tergantung versi Flutter.
