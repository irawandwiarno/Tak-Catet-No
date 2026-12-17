import 'package:jatah/app/imports.dart';
import 'package:jatah/data/backup_service.dart';
import 'package:jatah/data/remote/ai_config.dart';
import 'package:jatah/data/remote/ai_provider.dart';
import 'package:jatah/modules/ai_chat/ai_chat_page.dart';
import 'package:jatah/modules/settings/widget/api_key_dialog.dart';

class SettingsController extends GetxController {
  final core = Get.find<CoreController>();
  final aiEnabled = true.obs;
  final hasKey = false.obs;

  @override
  void onInit() {
    super.onInit();
    load();
  }

  Future<void> load() async {
    aiEnabled.value = (await core.engine.getSetting('ai_enabled')) != 'false';
    localFirst.value =
        (await core.engine.getSetting(ChatController.localFirstKey)) == 'true';
    final p = AiProvider.byId(await core.engine.getSetting('ai_provider'));
    providerName.value = p.name;
    hasKey.value = ((await AiConfig.key(p.id)) ?? '').isNotEmpty ||
        (p.isCustom &&
            ((await core.engine.getSetting('ai_base_url:custom')) ?? '')
                .isNotEmpty);
  }

  /// Nama penyedia AI aktif (untuk subjudul di Pengaturan).
  final providerName = AiProvider.gemini.name.obs;

  /// Parser lokal dijalankan sebelum AI (default mati: semua lewat AI).
  final localFirst = false.obs;

  Future<void> setLocalFirst(bool v) async {
    localFirst.value = v;
    await core.engine.setSetting(ChatController.localFirstKey, v.toString());
  }

  Future<void> setAiEnabled(bool v) async {
    aiEnabled.value = v;
    await core.engine.setSetting('ai_enabled', v.toString());
    if (Get.isRegistered<ChatController>()) {
      await Get.find<ChatController>().refreshAiReady();
    }
  }

  Future<void> pickShortfall() async {
    final r = await showChoiceSheet<String>(
      title: 'Jika jatah & tabungan habis',
      selected: core.savingsMinus.value ? 'savings_minus' : 'main',
      options: const [
        ChoiceOption(
            'main', 'Ambil dari Utama', 'Jatah → Tabungan → Utama (bawaan)'),
        ChoiceOption('savings_minus', 'Tabungan boleh minus',
            'Sisa dibebankan ke Tabungan; Utama tidak disentuh'),
      ],
    );
    if (r != null) await core.setSavingsMinus(r == 'savings_minus');
  }

  Future<void> editKey() async {
    final result = await Get.dialog<bool>(
      const ApiKeyDialog(),
      barrierDismissible: false,
    );
    if (result != null) await load();
    if (Get.isRegistered<ChatController>()) {
      await Get.find<ChatController>().refreshAiReady();
    }
  }

  Future<void> reconcile() async {
    final issues = await core.engine.reconcile();
    if (issues.isEmpty) {
      AppToast.success('Saldo konsisten dengan ledger (INV OK)');
      return;
    }
    final fix = await confirmDialog('Ditemukan selisih', issues.join('\n'),
        ok: 'Perbaiki cache');
    if (fix) {
      await core.engine.reconcile(fix: true);
      await core.refresh(roll: false);
      AppToast.success('Cache saldo diperbaiki');
    }
  }

  late final _backup = BackupService(core.engine);

  Future<void> exportBackup() async {
    final choice =
        await showAppSheet<(BackupFormat, bool)>(const _ExportSheet());
    if (choice == null) return;
    final (format, includeChat) = choice;
    try {
      final name = await _backup.export(format, includeChat: includeChat);
      if (name != null) AppToast.success('Backup tersimpan: $name');
    } catch (e) {
      AppToast.error('Gagal menyimpan backup: $e');
    }
  }

  Future<void> restoreBackup() async {
    final Map<String, dynamic>? data;
    try {
      data = await _backup.pick();
    } catch (e) {
      AppToast.error('$e');
      return;
    }
    if (data == null) return;
    final txCount = (data['transactions'] as List?)?.length ?? 0;
    final chatCount = (data['ai_messages'] as List?)?.length ?? 0;
    final at = DateTime.tryParse('${data['exported_at']}');
    final ok = await confirmDialog(
        'Pulihkan backup?',
        'Backup${at == null ? '' : ' ${fmtDate(at)}'} berisi $txCount transaksi'
            '${chatCount > 0 ? ' dan $chatCount pesan chat' : ' (tanpa riwayat chat)'}. '
            'Semua data saat ini akan DIGANTI. Pastikan kamu sudah export backup terbaru.',
        ok: 'Pulihkan',
        danger: true);
    if (!ok) return;
    try {
      await core.engine.restoreData(data);
      await core.loadSettings();
      await core.refresh();
      if (Get.isRegistered<ChatController>()) {
        await Get.find<ChatController>().reload();
      }
      AppToast.success('Backup dipulihkan');
    } catch (e) {
      AppToast.error('$e');
    }
  }

  Future<void> resetApp() async {
    // Controller teks dimiliki dialog (StatefulWidget) dan baru di-dispose
    // setelah animasi tutup selesai — mencegah "used after being disposed".
    final ok = await Get.dialog<bool>(const _ResetDialog());
    if (ok != true) return;
    await core.engine.resetAll();
    await core.refresh(roll: false);
    if (Get.isRegistered<ChatController>()) {
      await Get.find<ChatController>().reload();
    }
    Get.offAllNamed('/onboarding');
  }

  Future<void> clearChat() async {
    if (await confirmDialog('Hapus riwayat chat?',
        'Semua percakapan dengan asisten dihapus permanen.',
        ok: 'Hapus', danger: true)) {
      await core.repo.clearChat();
      AppToast.info('Riwayat chat dihapus');
    }
  }
}

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = Get.find<SettingsController>();
    final core = s.core;
    final c = AppColors.of(context);
    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
            child: Text('Pengaturan',
                style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.5,
                    color: c.textPrimary)),
          ),
          SettingsGroup(label: 'Jatah', children: [
            Obx(() {
              final pockets = core.pockets;
              final plan = core.plan.value;
              return SettingsTile(
                icon: Icons.event_available_rounded,
                tint: WalletMeta.allowance.color,
                title: 'Pengaturan jatah',
                subtitle: core.hasPending.value
                    ? 'Perubahan berlaku periode berikutnya'
                    : (plan == null
                        ? 'Belum diatur'
                        : (pockets.length > 1
                            ? '${pockets.length} jatah · ${pockets.map((p) => p.name).join(', ')}'
                            : '${plan.label} · ${Money.fmt(plan.amount)}')),
                onTap: () => Get.toNamed('/settings/plan'),
              );
            }),
          ]),
          SettingsGroup(label: 'Pengeluaran', children: [
            Obx(() => SettingsTile(
                  icon: Icons.account_balance_wallet_outlined,
                  tint: WalletMeta.savings.color,
                  title: 'Jika jatah & tabungan habis',
                  subtitle: core.savingsMinus.value
                      ? 'Tabungan boleh minus (Utama tidak disentuh)'
                      : 'Ambil dari Utama',
                  onTap: s.pickShortfall,
                )),
          ]),
          SettingsGroup(label: 'Tampilan', children: [
            SettingsTile(
              icon: Icons.palette_outlined,
              tint: const Color(0xFF8B5CF6),
              title: 'Tema',
              trailing: Obx(() => SegmentedPicker<ThemeMode>(
                    value: core.themeMode.value,
                    onChanged: core.setTheme,
                    icons: const {
                      ThemeMode.system: Icons.brightness_auto_outlined,
                      ThemeMode.light: Icons.light_mode_outlined,
                      ThemeMode.dark: Icons.dark_mode_outlined,
                    },
                  )),
            ),
            Obx(() => SettingsTile(
                  icon: Icons.color_lens_outlined,
                  tint: core.palette.value.swatch,
                  title: 'Warna',
                  subtitle: core.palette.value.label,
                  trailing: PaletteSwatches(
                      value: core.palette.value, onChanged: core.setPalette),
                )),
            Obx(() => SettingsTile(
                  icon: Icons.visibility_off_outlined,
                  tint: const Color(0xFF64748B),
                  title: 'Mode privasi',
                  subtitle: 'Samarkan nominal di layar',
                  trailing: Switch.adaptive(
                      value: core.privacy.value, onChanged: core.setPrivacy),
                  onTap: () => core.setPrivacy(!core.privacy.value),
                )),
          ]),
          SettingsGroup(label: 'Asisten AI', children: [
            Obx(() => SettingsTile(
                  icon: Icons.auto_awesome_rounded,
                  tint: c.accent,
                  title: 'Asisten AI',
                  subtitle: 'Tanpa AI, "makan 15k" tetap tercatat',
                  trailing: Switch.adaptive(
                      value: s.aiEnabled.value, onChanged: s.setAiEnabled),
                  onTap: () => s.setAiEnabled(!s.aiEnabled.value),
                )),
            Obx(() => SettingsTile(
                  icon: Icons.key_rounded,
                  tint: const Color(0xFFF59E0B),
                  title: 'Penyedia & API key',
                  subtitle:
                      '${s.providerName.value} · ${s.hasKey.value ? 'tersimpan aman' : 'belum diatur'}',
                  enabled: s.aiEnabled.value,
                  onTap: s.editKey,
                )),
            Obx(() {
              final on = s.aiEnabled.value && s.hasKey.value;
              return SettingsTile(
                icon: Icons.offline_bolt_outlined,
                tint: const Color(0xFF10B981),
                title: 'Parser lokal dulu',
                subtitle: on
                    ? (s.localFirst.value
                        ? 'Kalimat sederhana dicatat tanpa AI (label "Lokal")'
                        : 'Mati: semua pesan dipahami AI')
                    : 'Selalu aktif bila AI mati / belum ada API key',
                enabled: on,
                trailing: Switch.adaptive(
                    value: on ? s.localFirst.value : true,
                    onChanged: on ? s.setLocalFirst : null),
                onTap: on ? () => s.setLocalFirst(!s.localFirst.value) : null,
              );
            }),
            SettingsTile(
              icon: Icons.chat_bubble_outline_rounded,
              tint: const Color(0xFF0EA5E9),
              title: 'Hapus riwayat chat',
              onTap: s.clearChat,
            ),
          ]),
          SettingsGroup(label: 'Data', children: [
            SettingsTile(
              icon: Icons.fact_check_outlined,
              tint: WalletMeta.allowance.color,
              title: 'Cek konsistensi saldo',
              onTap: s.reconcile,
            ),
            SettingsTile(
              icon: Icons.upload_rounded,
              tint: WalletMeta.main.color,
              title: 'Export backup',
              subtitle: 'Simpan sebagai Excel atau JSON',
              onTap: s.exportBackup,
            ),
            SettingsTile(
              icon: Icons.download_rounded,
              tint: WalletMeta.main.color,
              title: 'Pulihkan backup',
              subtitle: 'Dari file .xlsx atau .json',
              onTap: s.restoreBackup,
            ),
          ]),
          SettingsGroup(children: [
            SettingsTile(
              icon: Icons.restart_alt_rounded,
              tint: c.danger,
              title: 'Reset aplikasi',
              danger: true,
              onTap: s.resetApp,
            ),
          ]),
          const SizedBox(height: 24),
          Center(
            child: Text('Jatah v1.0.1 · Data tersimpan di perangkatmu',
                style: TextStyle(color: c.textMuted, fontSize: 12)),
          ),
        ],
      ),
    );
  }
}

/// Konfirmasi reset: tombol aktif hanya setelah mengetik HAPUS.
class _ResetDialog extends StatefulWidget {
  const _ResetDialog();

  @override
  State<_ResetDialog> createState() => _ResetDialogState();
}

class _ResetDialogState extends State<_ResetDialog> {
  final _ctrl = TextEditingController();

  bool get _valid => _ctrl.text.trim().toUpperCase() == 'HAPUS';

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    const noBorder = OutlineInputBorder(
        borderSide: BorderSide.none,
        borderRadius: BorderRadius.all(Radius.circular(14)));
    return Dialog(
      backgroundColor: c.bg,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      constraints:
          const BoxConstraints(minWidth: 280, maxWidth: Breakpoints.dialog),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: c.danger.withValues(alpha: .14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(Icons.restart_alt_rounded, color: c.danger, size: 22),
            ),
            const SizedBox(height: 14),
            Text('Reset aplikasi?',
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: c.textPrimary)),
            const SizedBox(height: 4),
            Text(
                'Semua transaksi, jatah, dan riwayat chat dihapus permanen, lalu kamu kembali ke onboarding. Ketik HAPUS untuk lanjut.',
                style: TextStyle(
                    fontSize: 13, height: 1.4, color: c.textSecondary)),
            const SizedBox(height: 16),
            TextField(
              controller: _ctrl,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              style: TextStyle(fontSize: 15, color: c.textPrimary),
              decoration: InputDecoration(
                hintText: 'HAPUS',
                hintStyle: TextStyle(color: c.textMuted),
                filled: true,
                fillColor: c.surfaceAlt,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                border: noBorder,
                enabledBorder: noBorder,
                focusedBorder: noBorder.copyWith(
                    borderSide: BorderSide(color: c.danger, width: 1.4)),
              ),
            ),
            const SizedBox(height: 16),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    side: BorderSide(color: c.border),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                  child: const Text('Batal'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed:
                      _valid ? () => Navigator.of(context).pop(true) : null,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    backgroundColor: c.danger,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                  child: const Text('Reset',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                ),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}

/// Pilihan format export backup.
class _ExportSheet extends StatefulWidget {
  const _ExportSheet();
  @override
  State<_ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<_ExportSheet> {
  bool _includeChat = false;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    Widget option(BackupFormat f, IconData icon, Color tint, String title,
            String sub) =>
        SettingsTile(
          icon: icon,
          tint: tint,
          title: title,
          subtitle: sub,
          onTap: () => Get.back(result: (f, _includeChat)),
        );
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
        child: Row(children: [
          Text('Export backup',
              style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: c.textPrimary)),
        ]),
      ),
      Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: c.border),
        ),
        child: Column(children: [
          option(
              BackupFormat.excel,
              Icons.table_chart_outlined,
              const Color(0xFF16A34A),
              'Excel (.xlsx)',
              'Bisa dibuka di Excel/Sheets & dipulihkan'),
          Divider(height: 1, thickness: 1, indent: 60, color: c.border),
          option(
              BackupFormat.json,
              Icons.data_object_rounded,
              WalletMeta.main.color,
              'JSON (.json)',
              'Ringkas, untuk backup penuh'),
        ]),
      ),
      Material(
        color: Colors.transparent,
        child: SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          title: Text('Sertakan riwayat chat',
              style: TextStyle(color: c.textPrimary)),
          subtitle: const Text('Percakapan & kartu draft ikut disimpan'),
          value: _includeChat,
          onChanged: (v) => setState(() => _includeChat = v),
        ),
      ),
      const SizedBox(height: 8),
    ]);
  }
}
