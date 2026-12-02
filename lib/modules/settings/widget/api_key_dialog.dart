import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jatah/core/theme/app_theme.dart';
import 'package:jatah/data/remote/ai_config.dart';
import 'package:jatah/data/remote/gemini_client.dart';

enum _Status { idle, testing, ok, error }

/// Modal API key Gemini. Pop dengan `true/false` = key tersimpan/terhapus, null = batal.
class ApiKeyDialog extends StatefulWidget {
  const ApiKeyDialog({super.key});

  @override
  State<ApiKeyDialog> createState() => _ApiKeyDialogState();
}

class _ApiKeyDialogState extends State<ApiKeyDialog> {
  final _ctrl = TextEditingController();
  _Status _status = _Status.idle;
  String _message = '';
  bool _busy = false;
  bool _obscure = true;
  bool _hasSaved = false;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(() {
      if (_status != _Status.idle && _status != _Status.testing) {
        setState(() => _status = _Status.idle);
      } else {
        setState(() {});
      }
    });
    AiConfig.key().then((k) {
      if (mounted) setState(() => _hasSaved = (k ?? '').isNotEmpty);
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isNotEmpty) {
      _ctrl.text = text;
      _ctrl.selection = TextSelection.collapsed(offset: text.length);
    }
  }

  Future<void> _test() async {
    setState(() {
      _busy = true;
      _status = _Status.testing;
      _message = 'Menguji koneksi…';
    });
    _Status status;
    String message;
    try {
      final models = await GeminiClient().listModels(_ctrl.text.trim());
      status = _Status.ok;
      message = 'Tersambung · ${models.length} model tersedia';
    } on AiException catch (e) {
      status = _Status.error;
      message = e.message;
    } catch (_) {
      status = _Status.error;
      message = 'Gagal menguji koneksi.';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = status;
      _message = message;
    });
  }

  Future<void> _save({bool remove = false}) async {
    setState(() => _busy = true);
    try {
      await AiConfig.saveKey(remove ? '' : _ctrl.text);
      final exists = await AiConfig.key() != null;
      if (!mounted) return;
      FocusScope.of(context).unfocus();
      Navigator.of(context).pop(exists);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = _Status.error;
        _message = 'Gagal menyimpan API key.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final hasText = _ctrl.text.trim().isNotEmpty;
    const noBorder = OutlineInputBorder(
        borderSide: BorderSide.none,
        borderRadius: BorderRadius.all(Radius.circular(14)));

    final statusColor = switch (_status) {
      _Status.ok => c.success,
      _Status.error => c.danger,
      _ => c.textMuted,
    };

    return Dialog(
      backgroundColor: c.bg,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: const Color(0xFFF59E0B).withValues(alpha: .14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.key_rounded,
                    color: Color(0xFFF59E0B), size: 22),
              ),
              const Spacer(),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Tutup',
                onPressed: _busy ? null : () => Navigator.of(context).pop(),
                icon: Icon(Icons.close_rounded, color: c.textMuted),
              ),
            ]),
            const SizedBox(height: 14),
            Text('API key Gemini',
                style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    color: c.textPrimary)),
            const SizedBox(height: 4),
            Text(
                'Buat gratis di aistudio.google.com. Key disimpan terenkripsi di perangkat ini.',
                style: TextStyle(
                    fontSize: 13, height: 1.4, color: c.textSecondary)),
            const SizedBox(height: 16),
            TextField(
              controller: _ctrl,
              obscureText: _obscure,
              autocorrect: false,
              enableSuggestions: false,
              style: TextStyle(
                  fontSize: 15,
                  color: c.textPrimary,
                  fontFamily: _obscure ? null : 'monospace'),
              decoration: InputDecoration(
                hintText: _hasSaved ? 'Ganti key tersimpan…' : 'AIza…',
                hintStyle: TextStyle(color: c.textMuted),
                filled: true,
                fillColor: c.surfaceAlt,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                border: noBorder,
                enabledBorder: noBorder,
                focusedBorder: noBorder.copyWith(
                    borderSide: BorderSide(color: c.accent, width: 1.4)),
                suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (hasText)
                    IconButton(
                      tooltip: _obscure ? 'Tampilkan' : 'Sembunyikan',
                      onPressed: () => setState(() => _obscure = !_obscure),
                      icon: Icon(
                          _obscure
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          size: 20,
                          color: c.textMuted),
                    )
                  else
                    TextButton(
                      onPressed: _paste,
                      child: const Text('Tempel'),
                    ),
                  const SizedBox(width: 4),
                ]),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              child: _status == _Status.idle
                  ? const SizedBox(width: double.infinity, height: 8)
                  : Padding(
                      padding: const EdgeInsets.only(top: 10, bottom: 2),
                      child: Row(children: [
                        if (_status == _Status.testing)
                          SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: c.textMuted))
                        else
                          Icon(
                              _status == _Status.ok
                                  ? Icons.check_circle_rounded
                                  : Icons.error_rounded,
                              size: 16,
                              color: statusColor),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(_message,
                              style: TextStyle(
                                  fontSize: 12.5, color: statusColor)),
                        ),
                      ]),
                    ),
            ),
            const SizedBox(height: 16),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _busy || !hasText ? null : _test,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    side: BorderSide(color: c.border),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                  child: const Text('Tes koneksi'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed: _busy || !hasText ? null : _save,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    backgroundColor: c.accent,
                    foregroundColor:
                        dark ? const Color(0xFF0B0F14) : Colors.white,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                  child: const Text('Simpan',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                ),
              ),
            ]),
            if (_hasSaved)
              Center(
                child: TextButton(
                  onPressed: _busy ? null : () => _save(remove: true),
                  style: TextButton.styleFrom(foregroundColor: c.danger),
                  child: const Text('Hapus key tersimpan'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
