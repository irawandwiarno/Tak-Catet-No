import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';

enum ReceiptSource { camera, gallery }

/// Ambil foto struk lalu baca teksnya (OCR) di perangkat.
///
/// OCR memakai ML Kit Text Recognition (skrip Latin) dengan model yang SUDAH
/// ikut terpasang di aplikasi (varian "bundled", bukan Play Services), jadi
/// tidak ada unduhan model saat pertama dipakai dan OCR jalan offline.
/// Hanya teks hasil OCR yang dikirim ke AI; gambarnya tidak disimpan/dikirim.
class ReceiptScanner {
  const ReceiptScanner();

  /// ML Kit hanya ada di Android & iOS.
  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// Fitur tersedia di perangkat ini (bisa di-override di test).
  bool get available => supported;

  /// Buka kamera/galeri. Null bila pengguna membatalkan.
  Future<String?> pick(ReceiptSource source) async {
    final f = await ImagePicker().pickImage(
      source: source == ReceiptSource.camera
          ? ImageSource.camera
          : ImageSource.gallery,
      // Cukup tajam untuk teks struk, tidak memboroskan memori.
      maxWidth: 2200,
      imageQuality: 92,
    );
    return f?.path;
  }

  /// Teks mentah hasil OCR (baris demi baris). Kosong bila tak terbaca.
  Future<String> recognize(String path) async {
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final r = await recognizer.processImage(InputImage.fromFilePath(path));
      return r.text.trim();
    } finally {
      await recognizer.close();
    }
  }
}
