import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:jatah/core/theme/app_theme.dart';
import 'package:jatah/core/widgets/settings_widgets.dart';
import 'package:jatah/core/widgets/responsive.dart';
import 'package:jatah/data/remote/ai_client.dart';
import 'package:jatah/data/remote/ai_config.dart';
import 'package:jatah/data/remote/ai_provider.dart';
import 'package:jatah/modules/ai_chat/ai_chat_page.dart';

enum _Status { idle, testing, ok, error }

/// Modal penyedia AI + API key. Pop `true/false` = penyedia aktif punya
/// key / tidak; null = batal.
class ApiKeyDialog extends StatefulWidget {
  const ApiKeyDialog({super.key});

  @override
  State<ApiKeyDialog> createState() => _ApiKeyDialogState();
}

class _ApiKeyDialogState extends State<ApiKeyDialog> {
  final _ctrl = TextEditingController();
  final _urlCtrl = TextEditingController();
  late final ChatController _chat;
  late AiProvider _provider;
  _Status _status = _Status.idle;
  String _message = '';
  bool _busy = false;
  bool _obscure = true;
  bool _hasSaved = false;

  @override
  void initState() {
    super.initState();
    _chat = ensureChat();
    _provider = _chat.provider.value;
    _urlCtrl.text = _chat.customBaseUrl.value;
    void reset() {
      if (_status != _Status.idle && _status != _Status.testing) {
        setState(() => _status = _Status.idle);
      } else {
        setState(() {});
      }
    }

    _ctrl.addListener(reset);
    _urlCtrl.addListener(reset);
    _loadSaved();
  }

  Future<void> _loadSaved() async {
    final k = await AiConfig.key(_provider.id);
    if (mounted) setState(() => _hasSaved = (k ?? '').isNotEmpty);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickProvider() async {
    final r = await showChoiceSheet<String>(
      title: 'Penyedia AI',
      selected: _provider.id,
      options: [
        for (final p in AiProvider.all)
          ChoiceOption(p.id, p.name,
              p.isCustom ? 'Ollama, Together, LM Studio, dll.' : p.keyUrl),
      ],
    );
    if (r == null || r == _provider.id) return;
    setState(() {
      _provider = AiProvider.byId(r);
      _ctrl.clear();
      _status = _Status.idle;
      _hasSaved = false;
    });
    _loadSaved();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isNotEmpty) {
      _ctrl.text = text;
      _ctrl.selection = TextSelection.collapsed(offset: text.length);
    }
  }

  /// Key yang dipakai: yang baru diketik, atau yang sudah tersimpan.
  Future<String> _effectiveKey() async {
    final typed = _ctrl.text.trim();
    if (typed.isNotEmpty) return typed;
    return (await AiConfig.key(_provider.id)) ?? '';
  }

  bool get _needsUrl => _provider.isCustom;
  bool get _urlOk =>
      !_needsUrl || _urlCtrl.text.trim().startsWith(RegExp(r'https?://'));

  /// Bisa disimpan: ada key (baru/tersimpan), atau 'Lainnya' dengan URL
  /// (server lokal boleh tanpa key).
  bool get _canSave =>
      _urlOk &&
      (_ctrl.text.trim().isNotEmpty || _hasSaved || _provider.isCustom);

  Future<void> _test() async {
    setState(() {
      _busy = true;
      _status = _Status.testing;
      _message = 'Menguji koneksi…';
    });
    _Status status;
    String message;
    try {
      final client = AiClient.of(_provider, baseUrl: _urlCtrl.text);
      final models = await client.listModels(await _effectiveKey());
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
      if (remove) {
        await AiConfig.saveKey('', _provider.id);
      } else {
        if (_ctrl.text.trim().isNotEmpty) {
          await AiConfig.saveKey(_ctrl.text, _provider.id);
        }
        await _chat.setProvider(_provider,
            baseUrl: _needsUrl ? _urlCtrl.text : null);
      }
      final active = _chat.provider.value;
      final exists = (await AiConfig.key(active.id)) != null ||
          (active.isCustom && _chat.customBaseUrl.value.isNotEmpty);
      if (!mounted) return;
      FocusScope.of(context).unfocus();
      Navigator.of(context).pop(exists);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = _Status.error;
        _message = 'Gagal menyimpan.';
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
    InputDecoration field(String hint, {Widget? suffix, Widget? prefix}) =>
        InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(color: c.textMuted),
          filled: true,
          fillColor: c.surfaceAlt,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          border: noBorder,
          enabledBorder: noBorder,
          focusedBorder: noBorder.copyWith(
              borderSide: BorderSide(color: c.accent, width: 1.4)),
          suffixIcon: suffix,
          prefixIcon: prefix,
        );

    final statusColor = switch (_status) {
      _Status.ok => c.success,
      _Status.error => c.danger,
      _ => c.textMuted,
    };
    final isActive = _provider.id == _chat.provider.value.id;

    return Dialog(
      backgroundColor: c.bg,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      constraints:
          const BoxConstraints(minWidth: 280, maxWidth: Breakpoints.dialog),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: SingleChildScrollView(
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
            Text('Penyedia & API key',
                style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    color: c.textPrimary)),
            const SizedBox(height: 4),
            Text(
                'Pakai key milikmu sendiri. Key disimpan terenkripsi di perangkat ini dan hanya dikirim ke penyedia yang dipilih.',
                style: TextStyle(
                    fontSize: 13, height: 1.4, color: c.textSecondary)),
            const SizedBox(height: 16),

            // ── Penyedia ──
            Material(
              color: c.surfaceAlt,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: _busy ? null : _pickProvider,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                  child: Row(children: [
                    Icon(Icons.hub_outlined, size: 20, color: c.accent),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(_provider.name,
                                style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: c.textPrimary)),
                            Text(
                                isActive
                                    ? 'Aktif${_hasSaved ? ' · key tersimpan' : ''}'
                                    : (_hasSaved
                                        ? 'Key tersimpan'
                                        : 'Buat key di ${_provider.keyUrl}'),
                                style: TextStyle(
                                    fontSize: 12, color: c.textMuted)),
                          ]),
                    ),
                    Icon(Icons.keyboard_arrow_down_rounded, color: c.textMuted),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: 10),

            // ── URL (hanya 'Lainnya') ──
            if (_needsUrl) ...[
              TextField(
                controller: _urlCtrl,
                keyboardType: TextInputType.url,
                autocorrect: false,
                style: TextStyle(fontSize: 14, color: c.textPrimary),
                decoration: field('https://…/v1',
                    prefix:
                        Icon(Icons.link_rounded, size: 20, color: c.textMuted)),
              ),
              const SizedBox(height: 10),
            ],

            // ── API key ──
            TextField(
              controller: _ctrl,
              obscureText: _obscure,
              autocorrect: false,
              enableSuggestions: false,
              style: TextStyle(
                  fontSize: 15,
                  color: c.textPrimary,
                  fontFamily: _obscure ? null : 'monospace'),
              decoration: field(
                _hasSaved
                    ? 'Ganti key tersimpan…'
                    : (_provider.isCustom
                        ? 'API key (opsional)'
                        : (_provider.keyHint.isEmpty
                            ? 'API key'
                            : _provider.keyHint)),
                suffix: Row(mainAxisSize: MainAxisSize.min, children: [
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
                    TextButton(onPressed: _paste, child: const Text('Tempel')),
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
                  onPressed: _busy || !_canSave ? null : _test,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    side: BorderSide(color: c.border),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                  child:
                      const Text('Tes koneksi', maxLines: 1, softWrap: false),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed: _busy || !_canSave ? null : _save,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    backgroundColor: c.accent,
                    foregroundColor:
                        dark ? const Color(0xFF0B0F14) : Colors.white,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                  child: Text(isActive || hasText ? 'Simpan' : 'Pakai ini',
                      maxLines: 1,
                      softWrap: false,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
              ),
            ]),
            if (_hasSaved)
              Center(
                child: TextButton(
                  onPressed: _busy ? null : () => _save(remove: true),
                  style: TextButton.styleFrom(foregroundColor: c.danger),
                  child: Text('Hapus key ${_provider.name}'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
