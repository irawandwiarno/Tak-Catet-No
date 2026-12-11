# Jatah — Dompet Harian

Aplikasi pencatat keuangan pribadi berbasis **jatah**. Kamu menentukan uang yang boleh dipakai per periode (misalnya Rp100.000 per hari), dan Jatah menjaga agar pengeluaranmu tidak melewatinya. Sisa yang tidak terpakai otomatis ditabung.

Semua data tersimpan **di perangkatmu**, tanpa akun dan tanpa server.

## Kenapa jatah?

Mencatat setiap pengeluaran itu melelahkan, dan angka total bulanan sulit dipakai untuk mengambil keputusan hari ini. Dengan jatah, pertanyaannya jadi sederhana: *"hari ini masih boleh jajan berapa?"*

## Cara kerjanya

Uangmu dibagi ke tiga dompet:

| Dompet | Fungsi |
|---|---|
| **Jatah** | Uang yang boleh dipakai pada periode ini. Pengeluaran biasa mengurangi dompet ini. |
| **Utama** | Modal / saldo induk. Jatah periode berikutnya diisi ulang dari sini. |
| **Tabungan** | Tempat sisa jatah terkumpul. |

Di akhir setiap periode:

1. **Sisa jatah** dipindahkan ke **Tabungan**.
2. Jatah periode berikutnya **diisi ulang dari Utama**.

Kalau pengeluaran melebihi jatah, kekurangannya diambil dari Tabungan, lalu Utama. Rinciannya ditampilkan sebelum kamu menyimpan.

Kalau beberapa hari tidak membuka aplikasi, Jatah menyusul semua periode yang terlewat dan menampilkan ringkasannya.

## Fitur

- **Jatah fleksibel:** periode harian, mingguan, bulanan, atau tiap N hari. Bisa punya beberapa jatah sekaligus (misalnya *Makan* dan *Bensin*), masing-masing dengan aturan sendiri.
- **Catat cepat:** pengeluaran, pemasukan, dan transfer antar dompet, dengan kategori dan tanggal. Transaksi yang salah bisa dibatalkan dan dananya dikembalikan ke dompet asal.
- **Riwayat dan statistik:** cari dan filter transaksi, lihat pengeluaran per hari dan per kategori.
- **Asisten AI (opsional):** catat dan tanya lewat chat biasa.
  - "makan 15k dan galon 22k" → dua draf pengeluaran.
  - "nemu uang 50k, tambahkan ke utama" → draf pemasukan.
  - "sisa jatah berapa?" → jawaban dari datamu.
  - Setiap transaksi dari AI muncul sebagai **kartu yang harus kamu konfirmasi** dulu. AI tidak menyimpan apa pun sendiri.
  - Kartu berlabel **AI** atau **Lokal** agar jelas asalnya.
- **Backup dan pemulihan:** ekspor ke Excel atau JSON, pulihkan dari file.
- **Mode privasi:** samarkan nominal di layar.
- **Tema** terang dan gelap, dengan tata letak yang menyesuaikan layar lebar.

## Asisten AI

Fitur AI bersifat opsional dan memakai **API key milikmu sendiri**. Didukung: Gemini, Claude, OpenAI, DeepSeek, Qwen, OpenRouter, Groq, Mistral, serta API lain yang kompatibel dengan OpenAI (isi URL sendiri).

Isi key lewat **Pengaturan → Asisten AI → Penyedia & API key**, lalu pilih model dari daftar. Jika AI gagal, tersedia tombol **Coba lagi**, **Ganti model**, dan **Catat lokal**.

Tanpa AI, parser bawaan di perangkat tetap bisa mencatat kalimat sederhana seperti `makan 15k`, `+500k ke utama`, atau `transfer 50rb dari utama ke tabungan`.

## Unduh dan pasang

### Android

1. Buka halaman **[Releases](../../releases)** dan unduh berkas `.apk` terbaru.
2. Buka berkas di HP dan izinkan pemasangan dari sumber ini bila diminta.
3. Buka Jatah, isi modal awal dan aturan jatahmu.

Syarat: Android 7.0 (API 24) atau lebih baru.

### Windows

Kode sumbernya sudah mendukung Windows, tetapi **belum ada berkas rilisnya**, dan versi Windows belum diuji di perangkat sungguhan. Lihat [Membangun dari sumber](#membangun-dari-sumber).

## Privasi

- Data keuangan disimpan lokal di database SQLite di perangkatmu.
- API key disimpan di penyimpanan aman perangkat (Keystore Android / Credential Locker Windows).
- Isi chat hanya dikirim ke penyedia AI yang kamu pilih, dan hanya bila asisten AI aktif. Yang ikut terkirim: pesanmu, riwayat percakapan, serta ringkasan saldo, jatah, dan total pengeluaran agar AI bisa menjawab. Daftar transaksi hanya ikut terkirim bila kamu meminta AI mencari, mengubah, atau membatalkan transaksi tertentu.
- Aplikasi tidak memiliki akun, analitik, atau pelacak.

## Membangun dari sumber

Dibuat dengan [Flutter](https://flutter.dev) (Dart ≥ 3.3) dan GetX.

```bash
git clone https://github.com/irawandwiarno/Tak-Catet-No.git
cd Tak-Catet-No
flutter pub get
flutter run                  # jalankan di perangkat / emulator
flutter test                 # jalankan test
```

**APK rilis** memerlukan keystore sendiri. Buat `android/key.properties` (berisi `storeFile`, `storePassword`, `keyAlias`, `keyPassword`), lalu:

```bash
flutter build apk --release
```

**Windows** (di mesin Windows 10/11 dengan Visual Studio 2022, workload *Desktop development with C++*):

```bash
flutter config --enable-windows-desktop
flutter build windows --release
```

Hasilnya di `build/windows/x64/runner/Release/`. Bagikan seluruh isi folder itu, bukan hanya `.exe`. Di Windows dan Linux, database memakai SQLite lewat FFI (`sqflite_common_ffi`) dan disimpan di folder data aplikasi.

## Struktur kode

| Lokasi | Isi |
|---|---|
| `lib/domain/engine/` | Seluruh logika uang: alokasi dana, rollover, pembatalan, perhitungan periode. |
| `lib/data/` | Akses database, parser lokal, backup, dan klien AI per penyedia. |
| `lib/modules/` | Satu folder per fitur (beranda, riwayat, dompet, statistik, chat AI, pengaturan). |
| `lib/core/` | Tema, widget bersama, dan utilitas. |
| `test/` | Test engine (termasuk simulasi 5 hari), parser, dan UI. |

Semua nominal berupa bilangan bulat Rupiah (tanpa desimal), dan saldo hanya berubah lewat catatan transaksi di dalam satu transaksi database.

## Kontribusi

Laporan masalah dan saran sangat diterima lewat [Issues](../../issues).
