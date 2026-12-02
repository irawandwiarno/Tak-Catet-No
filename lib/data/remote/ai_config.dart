import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class AiConfig {
  static const _storage = FlutterSecureStorage();
  static const _k = 'gemini_api_key';
  static const _buildKey = String.fromEnvironment('GEMINI_KEY');

  static Future<String?> key() async {
    try {
      final v = await _storage.read(key: _k);
      if (v != null && v.isNotEmpty) return v;
    } catch (_) {}
    return _buildKey.isEmpty ? null : _buildKey;
  }

  static Future<void> saveKey(String v) async {
    final value = v.trim();
    if (value.isEmpty) {
      await _storage.delete(key: _k);
    } else {
      await _storage.write(key: _k, value: value);
    }
  }
}
