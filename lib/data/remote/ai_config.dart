import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// API key per penyedia, disimpan terenkripsi di perangkat.
/// (Pilihan penyedia/model/URL disimpan di app_settings, bukan di sini.)
class AiConfig {
  static const _storage = FlutterSecureStorage();
  static const _buildKey = String.fromEnvironment('GEMINI_KEY');

  /// Gemini memakai nama lama agar key yang sudah tersimpan tetap terbaca.
  static String _name(String provider) =>
      provider == 'gemini' ? 'gemini_api_key' : 'ai_key_$provider';

  static Future<String?> key([String provider = 'gemini']) async {
    try {
      final v = await _storage.read(key: _name(provider));
      if (v != null && v.isNotEmpty) return v;
    } catch (_) {}
    if (provider == 'gemini' && _buildKey.isNotEmpty) return _buildKey;
    return null;
  }

  static Future<void> saveKey(String v, [String provider = 'gemini']) async {
    final value = v.trim();
    if (value.isEmpty) {
      await _storage.delete(key: _name(provider));
    } else {
      await _storage.write(key: _name(provider), value: value);
    }
  }
}
