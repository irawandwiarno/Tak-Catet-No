import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:dio/dio.dart';
import 'package:jatah/app/imports.dart';
import 'package:jatah/core/utils/calc.dart';
import 'package:jatah/data/remote/ai_client.dart';
import 'package:jatah/data/remote/ai_config.dart';
import 'package:jatah/data/receipt_scanner.dart';
import 'package:jatah/data/remote/ai_provider.dart';
import 'package:jatah/domain/engine/runway_calc.dart';
import 'package:jatah/modules/settings/widget/api_key_dialog.dart';
import 'package:uuid/uuid.dart';

/// Satu baris barang pada struk (nama + jumlah baris). Negatif = potongan.
class ReceiptItem {
  ReceiptItem(this.name, this.amount);
  String name;
  int amount;

  Map<String, Object?> toJson() => {'name': name, 'amount': amount};
  static ReceiptItem fromJson(Map j) =>
      ReceiptItem('${j['name'] ?? ''}', (j['amount'] as num).toInt());
}

class DraftTx {
  DraftTx(
      {required this.kind,
      required this.amount,
      this.categoryId,
      required this.date,
      this.note = '',
      this.wallet,
      this.from,
      this.to,
      this.pocket,
      this.action = 'create',
      this.targetTxId,
      this.reason,
      this.source = 'ai'});
  final String kind; // expense | income | transfer

  /// Asal draft: 'ai' (model) atau 'local' (parser offline di perangkat).
  final String source;

  /// Total. Untuk draft struk dengan [items] = jumlah semua item.
  int amount;
  String? categoryId;
  final DateTime date;
  final String note;
  final String? wallet;

  /// Jatah yang dibebani (pengeluaran). Null → ikut kategori.
  String? pocket;
  final String? from;
  final String? to;
  String action; // create | edit | delete
  String? targetTxId;
  String? reason;
  final state = 'pending'.obs; // pending | saving | saved | cancelled | edited
  String idem = const Uuid().v4();
  String? txId;

  /// Rincian dana yang BENAR-BENAR terpakai saat disimpan (dompet → nominal).
  /// Kartu memakai ini setelah tersimpan, bukan hitungan ulang dari saldo
  /// terbaru (yang sudah berubah oleh transaksi ini sendiri).
  Map<String, int>? legs;

  /// Teks OCR struk asal draft ini (untuk "Pecah per kategori"). Null bila
  /// bukan dari scan struk.
  String? receiptText;

  /// Draft hasil pecah struk (tidak bisa dipecah lagi).
  bool receiptSplit = false;

  /// Rincian barang dari struk (bisa diedit per item oleh pengguna).
  List<ReceiptItem>? items;

  /// AI ragu pada angka struk (OCR bisa salah baca): kartu minta diperiksa.
  bool needsReview = false;

  Map<String, Object?> toJson() => {
        'kind': kind,
        'source': source,
        'amount': amount,
        'category_id': categoryId,
        'date': date.millisecondsSinceEpoch,
        'note': note,
        'wallet': wallet,
        'pocket': pocket,
        'from': from,
        'to': to,
        'action': action,
        'target_tx_id': targetTxId,
        'reason': reason,
        // 'saving' tidak bermakna setelah dimuat ulang → pending.
        'state': state.value == 'saving' ? 'pending' : state.value,
        'idem': idem,
        'tx_id': txId,
        'legs': legs,
        'receipt_text': receiptText,
        'receipt_split': receiptSplit,
        'needs_review': needsReview,
        'items': items?.map((i) => i.toJson()).toList(),
      };

  static DraftTx fromJson(Map<String, dynamic> j) {
    final d = DraftTx(
        kind: j['kind'] as String,
        amount: j['amount'] as int,
        categoryId: j['category_id'] as String?,
        date: DateTime.fromMillisecondsSinceEpoch(j['date'] as int),
        note: (j['note'] as String?) ?? '',
        wallet: j['wallet'] as String?,
        from: j['from'] as String?,
        to: j['to'] as String?,
        pocket: j['pocket'] as String?,
        action: (j['action'] as String?) ?? 'create',
        targetTxId: j['target_tx_id'] as String?,
        reason: j['reason'] as String?,
        source: (j['source'] as String?) ?? 'ai');
    d.state.value = (j['state'] as String?) ?? 'pending';
    d.idem = (j['idem'] as String?) ?? d.idem;
    d.txId = j['tx_id'] as String?;
    d.receiptText = j['receipt_text'] as String?;
    d.receiptSplit = j['receipt_split'] == true;
    d.needsReview = j['needs_review'] == true;
    final its = j['items'];
    if (its is List) {
      d.items = [
        for (final i in its)
          ReceiptItem.fromJson(Map<String, dynamic>.from(i as Map))
      ];
    }
    final l = j['legs'];
    if (l is Map)
      d.legs = {for (final e in l.entries) '${e.key}': e.value as int};
    return d;
  }
}

class ChatMessage {
  ChatMessage(this.role, this.text,
      {this.id,
      this.drafts = const [],
      this.error = false,
      this.retryText,
      this.suggestModel = false,
      this.replyTo});
  final String role; // user | assistant
  final String text;
  String? id;
  final List<DraftTx> drafts;
  final bool error;
  final String? retryText;

  /// Galat kemungkinan dari model → tampilkan tombol "Ganti model".
  final bool suggestModel;

  /// Kutipan pesan yang dibalas (opsional).
  final String? replyTo;
}

int _lev(String a, String b) {
  final dp =
      List.generate(a.length + 1, (i) => List<int>.filled(b.length + 1, 0));
  for (var i = 0; i <= a.length; i++) {
    dp[i][0] = i;
  }
  for (var j = 0; j <= b.length; j++) {
    dp[0][j] = j;
  }
  for (var i = 1; i <= a.length; i++) {
    for (var j = 1; j <= b.length; j++) {
      dp[i][j] = math.min(math.min(dp[i - 1][j] + 1, dp[i][j - 1] + 1),
          dp[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1));
    }
  }
  return dp[a.length][b.length];
}

class ChatController extends GetxController {
  final core = Get.find<CoreController>();
  final messages = <ChatMessage>[].obs;
  final sending = false.obs;

  /// Langkah proses yang sedang berjalan (untuk indikator "berpikir").
  /// Elemen terakhir = langkah aktif; sebelumnya = sudah selesai.
  final steps = <String>[].obs;

  /// Kapan proses dimulai (untuk penghitung waktu di indikator).
  DateTime? stepsSince;

  void _step(String label) {
    if (steps.isEmpty || steps.last != label) steps.add(label);
  }

  void _resetSteps(String first) {
    stepsSince = DateTime.now();
    steps.assignAll([first]);
  }

  static const _toolStepLabels = {
    'calculate': 'Menghitung',
    'query_data': 'Melihat data',
    'propose_actions': 'Menyiapkan draft',
    'expense': 'Menyiapkan draft pengeluaran',
    'income': 'Menyiapkan draft pemasukan',
    'transfer': 'Menyiapkan draft transfer',
    'delete': 'Menyiapkan pembatalan',
    'edit': 'Menyiapkan perubahan',
  };
  CancelToken? _requestToken;
  bool _stopRequested = false;
  String _session = 'default';
  DateTime? _lastCall;

  // ── Penyedia & model AI (dipakai composer chat & Pengaturan) ──
  final provider = Rx<AiProvider>(AiProvider.gemini);
  final aiModel = 'gemini-2.5-flash'.obs;

  /// URL API untuk penyedia 'Lainnya' (kompatibel OpenAI).
  final customBaseUrl = ''.obs;
  final models = <String>[].obs;
  final modelsLoading = false.obs;
  final modelsError = RxnString();

  /// Kunci setting model per penyedia ('ai_model' = Gemini, kunci lama).
  static String _modelKey(String provider) =>
      provider == 'gemini' ? 'ai_model' : 'ai_model:$provider';

  /// Pengganti klien AI untuk test.
  @visibleForTesting
  AiClient? clientOverride;

  AiClient get _client =>
      clientOverride ??
      AiClient.of(provider.value, baseUrl: customBaseUrl.value);

  Future<void> _loadModelSetting() async {
    provider.value =
        AiProvider.byId(await core.engine.getSetting('ai_provider'));
    customBaseUrl.value =
        (await core.engine.getSetting('ai_base_url:custom')) ?? '';
    aiModel.value =
        (await core.engine.getSetting(_modelKey(provider.value.id))) ??
            provider.value.defaultModel;
  }

  /// Ganti penyedia aktif (dari modal API key). [baseUrl] untuk 'Lainnya'.
  Future<void> setProvider(AiProvider p, {String? baseUrl}) async {
    provider.value = p;
    await core.engine.setSetting('ai_provider', p.id);
    if (baseUrl != null) {
      customBaseUrl.value = baseUrl.trim();
      await core.engine.setSetting('ai_base_url:custom', baseUrl.trim());
    }
    aiModel.value =
        (await core.engine.getSetting(_modelKey(p.id))) ?? p.defaultModel;
    models.clear(); // daftar model milik penyedia lama
    modelsError.value = null;
    await refreshAiReady();
  }

  /// AI aktif & siap dipakai (switch nyala + ada API key). Dipakai UI untuk
  /// menampilkan fitur yang butuh AI, mis. scan struk.
  final aiReady = false.obs;

  Future<void> refreshAiReady() async {
    try {
      final enabled = (await core.engine.getSetting('ai_enabled')) != 'false';
      aiReady.value = enabled && (await _activeKey()) != null;
    } catch (e) {
      // Secure storage bisa gagal (keystore); jangan mengganggu chat.
      debugPrint('Gagal membaca status AI: $e');
      aiReady.value = false;
    }
  }

  /// Key penyedia aktif. 'Lainnya' boleh tanpa key (mis. server lokal).
  Future<String?> _activeKey() async {
    final k = await AiConfig.key(provider.value.id);
    if (k != null && k.isNotEmpty) return k;
    if (provider.value.isCustom && customBaseUrl.value.isNotEmpty) return '';
    return null;
  }

  /// Ambil daftar model dari API (di-cache; [force] untuk muat ulang).
  Future<void> loadModels({bool force = false}) async {
    if (modelsLoading.value || (models.isNotEmpty && !force)) return;
    modelsLoading.value = true;
    modelsError.value = null;
    try {
      final key = await _activeKey();
      if (key == null) {
        modelsError.value =
            'Isi API key ${provider.value.name} di Pengaturan dulu.';
        return;
      }
      models.assignAll(await _client.listModels(key));
      if (models.isEmpty) modelsError.value = 'Tidak ada model tersedia.';
    } on AiException catch (e) {
      modelsError.value = e.message;
    } catch (_) {
      modelsError.value = 'Gagal memuat daftar model.';
    } finally {
      modelsLoading.value = false;
    }
  }

  Future<void> setModel(String m) async {
    aiModel.value = m;
    await core.engine.setSetting(_modelKey(provider.value.id), m);
  }

  @override
  void onInit() {
    super.onInit();
    _init();
  }

  /// Muat ulang sesi & riwayat dari DB (setelah data diganti: pulihkan
  /// backup / reset). Tanpa ini pesan lama tetap tampil dan sesi usang.
  Future<void> reload() async {
    _requestToken?.cancel('Data diganti');
    messages.clear();
    replyTo.value = null;
    await _init();
  }

  /// Pesan per halaman: hanya yang terakhir dimuat; sisanya saat gulir ke atas.
  static const pageSize = 30;
  final hasOlder = false.obs;
  bool _loadingOlder = false;
  int? _oldestAt;

  /// True selama pesan lama disisipkan di atas (UI tidak boleh gulir ke bawah).
  bool prepending = false;

  ChatMessage _fromRow(DbRow m) {
    String? reply;
    var drafts = <DraftTx>[];
    final p = m['payload_json'] as String?;
    if (p != null) {
      try {
        final map = jsonDecode(p) as Map;
        reply = map['reply'] as String?;
        drafts = [
          for (final d in (map['drafts'] as List?) ?? const [])
            DraftTx.fromJson(Map<String, dynamic>.from(d as Map))
        ];
      } catch (_) {}
    }
    return ChatMessage(m['role'] as String, m['content'] as String,
        id: m['id'] as String?, replyTo: reply, drafts: drafts);
  }

  /// Muat halaman pesan yang lebih lama (dipanggil saat gulir ke atas).
  Future<void> loadOlder() async {
    final before = _oldestAt;
    if (_loadingOlder || !hasOlder.value || before == null) return;
    _loadingOlder = true;
    try {
      final rows = await core.repo
          .lastMessages(_session, limit: pageSize, before: before);
      hasOlder.value = rows.length >= pageSize;
      if (rows.isEmpty) return;
      _oldestAt = rows.first['created_at'] as int;
      prepending = true;
      messages.insertAll(0, rows.map(_fromRow));
    } finally {
      _loadingOlder = false;
    }
  }

  /// Parser lokal dijalankan sebelum AI (dibaca/ditulis juga dari Pengaturan).
  final localFirst = false.obs;

  Future<void> loadLocalFirst() async {
    localFirst.value = (await core.engine.getSetting(localFirstKey)) == 'true';
  }

  Future<void> setLocalFirst(bool v) async {
    localFirst.value = v;
    await core.engine.setSetting(localFirstKey, v.toString());
  }

  Future<void> _init() async {
    prepending = false;
    await loadLocalFirst();
    await _loadModelSetting();
    _session = await core.repo.ensureSession();
    final old = await core.repo.lastMessages(_session, limit: pageSize);
    hasOlder.value = old.length >= pageSize;
    _oldestAt = old.isEmpty ? null : old.first['created_at'] as int;
    messages.addAll(old.map(_fromRow));
    unawaited(refreshAiReady());
    if (messages.isEmpty) {
      messages.add(ChatMessage('assistant',
          'Halo! Catat pengeluaran, pemasukan, transfer, atau tanya "sisa jatah?". AI juga bisa membantu edit/hapus riwayat dengan konfirmasi.'));
    }
  }

  DateTime get _today =>
      effectiveDate(DateTime.now(), core.plan.value?.boundaryHour ?? 0);

  /// Jatah & sumber dana untuk draft pengeluaran.
  ///  - pocket: d.pocket → jatah yang disebut lewat wallet → default kategori → pertama
  ///  - single: dompet tunggal bila disebut ('main'/'savings'/jatah), null = auto
  /// "dari jatah" (generik) saat >1 jatah berarti jatah kategori saja.
  ({String pocket, String? single}) expenseTarget(DraftTx d) {
    final first = core.pockets.isEmpty ? 'allowance' : core.pockets.first.code;
    final cat = core.categoryById(d.categoryId);
    final byCategory = core.pocketOf(cat?['default_wallet'] as String?)?.code;
    var pocket = core.pocketOf(d.pocket)?.code ?? byCategory ?? first;
    String? single;
    final w = d.wallet;
    if (w == 'main' || w == 'savings') {
      single = w;
    } else if (isPocket(w)) {
      final generic = w == 'allowance' && core.pockets.length > 1;
      if (!generic && core.pocketOf(w) != null) pocket = w!;
      single = pocket;
    }
    return (pocket: pocket, single: single);
  }

  /// Nama jatah → kode (cocok persis, lalu mengandung). Null bila tak ada.
  String? _pocketByName(Object? name) {
    if (name is! String || name.trim().isEmpty) return null;
    final n = name.toLowerCase().replaceFirst('jatah ', '').trim();
    for (final p in core.pockets) {
      if (p.name.toLowerCase() == n || p.code == n) return p.code;
    }
    for (final p in core.pockets) {
      final pn = p.name.toLowerCase();
      if (pn.contains(n) || n.contains(pn)) return p.code;
    }
    return null;
  }

  Future<void> _say(String text,
      {List<DraftTx> drafts = const [],
      bool error = false,
      String? retryText,
      bool suggestModel = false}) async {
    final m = ChatMessage('assistant', text,
        drafts: drafts,
        error: error,
        retryText: retryText,
        suggestModel: suggestModel);
    messages.add(m);
    m.id = await core.repo.saveMessage(_session, 'assistant', text,
        payload: _draftsPayload(drafts));
  }

  static String? _draftsPayload(List<DraftTx> drafts) => drafts.isEmpty
      ? null
      : jsonEncode({
          'drafts': [for (final d in drafts) d.toJson()]
        });

  /// Simpan ulang status draft (disimpan/dibatalkan/diubah) ke riwayat chat
  /// agar kartu tetap ada & akurat setelah aplikasi dibuka lagi.
  Future<void> persistDraft(DraftTx d) async {
    for (final m in messages) {
      if (m.id != null && m.drafts.contains(d)) {
        await core.repo.updatePayload(m.id!, _draftsPayload(m.drafts));
        return;
      }
    }
  }

  // ───────────── Aksi pesan (tekan lama) ─────────────

  /// Pesan yang sedang dibalas (ditampilkan di atas kolom input).
  final replyTo = Rxn<ChatMessage>();

  void startReply(ChatMessage m) => replyTo.value = m;
  void cancelReply() => replyTo.value = null;

  Future<void> deleteMessage(ChatMessage m) async {
    messages.remove(m);
    if (m.id != null) await core.repo.deleteMessage(m.id!);
  }

  /// Teks yang dikirim ke AI: sertakan kutipan bila membalas pesan.
  static String _withQuote(String text, String? quote) {
    if (quote == null || quote.trim().isEmpty) return text;
    final q = quote.length > 200 ? '${quote.substring(0, 200)}…' : quote;
    return 'Membalas pesan: "$q"\n$text';
  }

  Future<void> send(String raw) async {
    final text = raw.trim();
    if (text.isEmpty || sending.value) return;
    final quote = replyTo.value?.text;
    replyTo.value = null;
    final um = ChatMessage('user', text, replyTo: quote);
    messages.add(um);
    um.id = await core.repo.saveMessage(_session, 'user', text,
        payload: quote == null ? null : jsonEncode({'reply': quote}));
    sending.value = true;
    _stopRequested = false;
    _resetSteps('Membaca pesan');
    try {
      final enabled = (await core.engine.getSetting('ai_enabled')) != 'false';
      final key = await _activeKey();
      final aiReady = enabled && key != null;
      // Parser lokal hanya jalan bila AI tidak tersedia, atau pengguna
      // menyalakan "Parser lokal dulu". Dengan AI, maksud kalimat ("nemu
      // uang 50k", "transfer 50k ke tabungan") dipahami model, bukan regex.
      final localFirst =
          (await core.engine.getSetting(localFirstKey)) == 'true';
      debugPrint('AI ready=$aiReady (enabled=$enabled, '
          'provider=${provider.value.id}), localFirst=$localFirst');
      if (quote == null && (!aiReady || localFirst)) {
        if (await _recordLocally(text)) return;
      }
      if (_stopRequested) {
        await _say('Permintaan AI dihentikan.');
        return;
      }
      if (aiReady) {
        if (_lastCall != null &&
            DateTime.now().difference(_lastCall!).inMilliseconds < 1500) {
          await _say('Pelan-pelan ya, coba lagi sebentar lagi.',
              retryText: _withQuote(text, quote));
          return;
        }
        await _runAi(_withQuote(text, quote), key);
        return;
      }
      // Tanpa AI: jawaban lokal dari DB, atau petunjuk format bila ada
      // nominal tapi maksudnya tidak dikenali (jangan menebak pengeluaran).
      if (LocalParser.parseAmount(text) != null &&
          !LocalParser.isQuestionOrHypothetical(text)) {
        await _say('Aku belum yakin maksudnya. Coba tulis seperti: '
            '"makan 15k", "+50k ke utama" (pemasukan), atau '
            '"transfer 50k dari utama ke tabungan".');
        return;
      }
      await _say(await _localAnswer(text));
    } catch (e) {
      await _say('Maaf, ada kendala: $e', error: true, retryText: text);
    } finally {
      _requestToken = null;
      sending.value = false;
      steps.clear();
    }
  }

  /// Setting: parser lokal dijalankan sebelum AI (default mati bila ada AI).
  static const localFirstKey = 'local_parser_first';

  /// Catat lewat parser lokal. False bila kalimat tidak dikenali.
  Future<bool> _recordLocally(String text) async {
    final parsed = LocalParser.parseMany(text, _today);
    if (parsed == null || parsed.isEmpty) return false;
    final drafts = [
      for (final p in parsed)
        DraftTx(
            kind: p.kind,
            amount: p.amount,
            categoryId: p.categoryId,
            date: p.date,
            note: p.note,
            wallet: p.wallet,
            from: p.from,
            to: p.to,
            source: 'local')
    ];
    await _say(_draftsSummary(drafts), drafts: drafts);
    return true;
  }

  /// Bisakah [text] dicatat parser lokal? (tombol cadangan saat AI gagal)
  bool canRecordLocally(String text) {
    final p = LocalParser.parseMany(text, _today);
    return p != null && p.isNotEmpty;
  }

  /// Tombol "Catat lokal" pada pesan galat AI.
  Future<void> recordLocally(String text) async {
    if (sending.value) return;
    if (!await _recordLocally(text)) {
      await _say('Parser lokal tidak mengenali kalimat itu.');
    }
  }

  Future<void> retry(String text) async {
    if (sending.value) return;
    sending.value = true;
    _stopRequested = false;
    _resetSteps('Mencoba lagi');
    try {
      final enabled = (await core.engine.getSetting('ai_enabled')) != 'false';
      final key = await _activeKey();
      if (!enabled || key == null) {
        await _say('AI belum aktif atau API key belum tersedia.', error: true);
        return;
      }
      await _runAi(text, key);
    } catch (e) {
      await _say('Gagal mencoba ulang: $e', error: true, retryText: text);
    } finally {
      _requestToken = null;
      sending.value = false;
      steps.clear();
    }
  }

  /// Pemindai struk (OCR). Bisa diganti di test.
  @visibleForTesting
  ReceiptScanner scanner = const ReceiptScanner();

  /// Kesalahan baca OCR yang umum di struk thermal & cara menanganinya.
  static const _ocrDigitTips =
      'WASPADA salah baca angka OCR: angka 0 bergaris/berpotong (slashed zero) di struk sering terbaca 8 atau 6 '
      '(mis. 10.000 terbaca 18.600), dan 1↔7, 5↔6, 3↔8 juga sering tertukar. '
      'WAJIB verifikasi hitungan sebelum membuat draft, pakai calculate: qty×harga = jumlah baris; jumlah semua baris = subtotal; '
      'subtotal + pajak − diskon = total; tunai − kembalian = total. Bila ada yang tidak cocok, koreksi digit yang paling mungkin keliru '
      'sampai semua hitungan konsisten; jangan menelan angka OCR mentah. Nominal retail biasanya kelipatan 100. '
      'Bila setelah dikoreksi hitungan tetap tidak konsisten, atau total hanya terbaca dari satu angka tanpa pembanding, isi needs_review=true.';

  static const _receiptRules =
      'MODE STRUK: pesan pengguna adalah hasil OCR struk belanja (bisa berantakan/salah baca; urutan baris dan angka mungkin keliru). '
      'Rapikan dengan akal sehat lalu panggil propose_actions dengan SATU aksi expense untuk TOTAL YANG DIBAYAR '
      '(bukan subtotal, tunai, kembalian, atau pajak terpisah; bila ragu, hitung dari item dengan calculate). '
      'note: nama toko + ringkasan item utama, maks 60 karakter. category_name: pilih yang paling cocok dari daftar kategori. '
      'local_date: tanggal di struk format YYYY-MM-DD (struk Indonesia biasanya dd/mm/yyyy atau dd-mm-yy), kosongkan bila tidak jelas. '
      'items: SEMUA baris barang struk sebagai [{name, amount}] (amount = jumlah baris setelah qty×harga, rupiah bulat; nama singkat). '
      'Biaya tambahan (PPN, service, ongkir) jadi item positif tersendiri dan diskon/potongan item NEGATIF; jumlah semua items HARUS persis sama dengan amount. '
      'wallet_code auto. Bila teks bukan struk atau total tidak terbaca, JANGAN membuat draft; jelaskan singkat. '
      '$_ocrDigitTips';

  /// Scan struk: foto → OCR di perangkat → AI merapikan & menyusun draft
  /// pengeluaran → pengguna konfirmasi di kartu. Hanya teks OCR yang dikirim.
  ///
  /// [onPicked] dipanggil begitu foto dipilih (sebelum OCR/AI jalan), mis.
  /// untuk membuka ruang chat dari panel ringkas di Beranda.
  Future<void> scanReceipt(ReceiptSource source,
      {VoidCallback? onPicked}) async {
    if (sending.value) return;
    await refreshAiReady();
    if (!aiReady.value) {
      AppToast.info('Aktifkan AI dan isi API key dulu untuk scan struk.');
      return;
    }
    final String? path;
    try {
      path = await scanner.pick(source);
    } catch (e) {
      AppToast.error('Kamera/galeri tidak bisa dibuka: $e');
      return;
    }
    if (path == null) return; // dibatalkan
    onPicked?.call();
    final um = ChatMessage('user', '🧾 Scan struk belanja');
    messages.add(um);
    um.id = await core.repo.saveMessage(_session, 'user', um.text);
    sending.value = true;
    _stopRequested = false;
    _resetSteps('Membaca struk (OCR di perangkat)');
    try {
      final ocr = await scanner.recognize(path);
      if (ocr.length < 8) {
        await _say(
            'Teks struk tidak terbaca. Coba foto lagi: struk rata, terang, dan memenuhi bingkai.',
            error: true);
        return;
      }
      if (_stopRequested) {
        await _say('Permintaan dihentikan.');
        return;
      }
      final key = await _activeKey();
      if (key == null) {
        await _say('API key belum tersedia.', error: true);
        return;
      }
      _step('Merapikan hasil OCR dengan AI');
      await _runAi('Hasil OCR struk:\n$ocr', key,
          forceOps: const {'expense'},
          systemExtra: _receiptRules,
          receiptText: ocr);
    } catch (e) {
      // Detail teknis (mis. stack trace Java) hanya ke log, bukan ke chat.
      debugPrint('scanReceipt error: $e');
      await _say('Gagal membaca struk. Coba foto ulang dengan cahaya cukup.',
          error: true);
    } finally {
      _requestToken = null;
      sending.value = false;
      steps.clear();
    }
  }

  /// Pecah satu draft struk menjadi satu pengeluaran per kategori. AI membaca
  /// ulang teks OCR yang disimpan; hasilnya MENGGANTIKAN kartu asal di
  /// tempatnya. Jumlah semua kartu baru dijaga persis sama dengan total asal.
  Future<void> splitReceipt(DraftTx d) async {
    final ocr = d.receiptText;
    if (sending.value ||
        ocr == null ||
        d.receiptSplit ||
        d.state.value != 'pending') {
      return;
    }
    await refreshAiReady();
    if (!aiReady.value) {
      AppToast.info('Aktifkan AI dan isi API key dulu.');
      return;
    }
    final um = ChatMessage('user', '🧾 Pecah struk per kategori');
    messages.add(um);
    um.id = await core.repo.saveMessage(_session, 'user', um.text);
    sending.value = true;
    _stopRequested = false;
    _resetSteps('Memecah struk per kategori');
    try {
      final key = await _activeKey();
      if (key == null) {
        await _say('API key belum tersedia.', error: true);
        return;
      }
      final items = d.items;
      final body = items != null && items.isNotEmpty
          ? 'Item struk (sudah diperiksa/dikoreksi pengguna, jadikan acuan utama):\n'
              '${items.map((i) => '- ${i.name}: ${i.amount}').join('\n')}\n\n'
              'Hasil OCR asli (hanya pembanding):\n$ocr'
          : 'Hasil OCR struk:\n$ocr';
      await _runAi(body, key,
          forceOps: const {'expense'},
          systemExtra: _splitRules(d),
          receiptText: ocr,
          expectTotal: d.amount, onDrafts: (parts) async {
        // Kartu asal bisa sudah dikonfirmasi/dibatalkan selama AI bekerja.
        ChatMessage? holder;
        for (final m in messages) {
          if (m.drafts.contains(d)) holder = m;
        }
        if (holder == null || d.state.value != 'pending') {
          await _say('Kartu struk sudah diproses, jadi pemecahan dibatalkan.');
          return true;
        }
        for (final p in parts) {
          p.receiptSplit = true;
        }
        final i = holder.drafts.indexOf(d);
        holder.drafts.replaceRange(i, i + 1, parts);
        messages.refresh();
        if (holder.id != null) {
          await core.repo
              .updatePayload(holder.id!, _draftsPayload(holder.drafts));
        }
        await _say(
            'Struk dipecah jadi ${parts.length} pengeluaran per kategori '
            '(total ${Money.fmt(d.amount)}). Kartu di atas sudah diganti.');
        return true;
      });
    } catch (e) {
      await _say('Gagal memecah struk: $e', error: true);
    } finally {
      _requestToken = null;
      sending.value = false;
      steps.clear();
    }
  }

  String _splitRules(DraftTx d) =>
      'MODE PECAH STRUK: pesan pengguna adalah hasil OCR struk yang SAMA dengan draft pengeluaran '
      'Rp${d.amount} (${d.note.isEmpty ? 'tanpa catatan' : d.note}). Kelompokkan item menurut kategori dari daftar kategori '
      'lalu panggil propose_actions SEKALI dengan SATU aksi expense per kategori (item sekategori digabung). '
      'Jumlah SEMUA aksi HARUS persis Rp${d.amount}: bagi pajak/diskon/pembulatan proporsional ke aksi yang ada. '
      'note tiap aksi: nama toko + item utama kategori itu, maks 60 karakter. '
      'local_date semua aksi: ${ymd(d.date)}. wallet_code auto. Hitung dengan calculate bila perlu. '
      'Isi items tiap aksi dengan baris barang kategori itu (jumlah items = amount aksi tsb). '
      'Bila semua item satu kategori, buat satu aksi saja. '
      '$_ocrDigitTips';

  Future<void> _runAi(String text, String key,
      {Set<String>? forceOps,
      String? systemExtra,
      String? receiptText,
      int? expectTotal,
      Future<bool> Function(List<DraftTx>)? onDrafts}) async {
    _lastCall = DateTime.now();
    _step('Bertanya ke ${provider.value.name} · ${aiModel.value}');
    final cancelToken = CancelToken();
    _requestToken = cancelToken;
    try {
      await _askAi(text, key, cancelToken,
          forceOps: forceOps,
          systemExtra: systemExtra,
          receiptText: receiptText,
          expectTotal: expectTotal,
          onDrafts: onDrafts);
    } on AiCancelledException {
      await _say('Permintaan AI dihentikan.');
    } on AiException catch (e) {
      debugPrint('AI (${provider.value.id}) gagal: ${e.message}');
      await _say(
          e.modelIssue
              ? '${e.message} Coba lagi, atau ganti model bila terus gagal.'
              : e.message,
          error: true,
          retryText: text,
          suggestModel: e.modelIssue);
    } catch (e) {
      await _say('Maaf, ada kendala: $e', error: true, retryText: text);
    } finally {
      _requestToken = null;
    }
  }

  void stop() {
    _stopRequested = true;
    final token = _requestToken;
    if (token != null && !token.isCancelled) {
      token.cancel('Dihentikan pengguna');
    }
  }

  /// Kalimat pengantar draft. Isinya spesifik agar riwayat percakapan yang
  /// dikirim ke AI tahu apa yang barusan diajukan.
  String _draftsSummary(List<DraftTx> drafts) {
    if (drafts.isEmpty) return '';
    if (drafts.length == 1) return _draftSentence(drafts.first);
    final total = drafts.fold<int>(0, (a, d) => a + d.amount);
    final items = drafts
        .map((d) => '${d.note.isEmpty ? txTypeLabel(d.kind) : d.note} '
            '${Money.fmt(d.amount)}')
        .join(', ');
    return 'Catat ${drafts.length} transaksi: $items (total ${Money.fmt(total)}). Simpan?';
  }

  String _draftSentence(DraftTx d) {
    switch (d.kind) {
      case 'income':
        return 'Catat pemasukan ${Money.fmt(d.amount)} ke ${WalletMeta.of(d.wallet ?? 'main').name}. Simpan?';
      case 'transfer':
        return 'Transfer ${Money.fmt(d.amount)} dari ${WalletMeta.of(d.from!).name} ke ${WalletMeta.of(d.to!).name}. Simpan?';
      default:
        return 'Catat ${d.note} ${Money.fmt(d.amount)}${d.wallet != null ? ' dari ${WalletMeta.of(d.wallet!).name}' : ''}. Simpan?';
    }
  }

  Future<String> _localAnswer(String text) async {
    final t = text.toLowerCase();
    final today = ymd(_today);
    if (t.contains('pengeluaran') ||
        t.contains('boros') ||
        t.contains('habis berapa')) {
      String from = today;
      String label = 'hari ini';
      if (t.contains('minggu')) {
        from = ymd(addDays(_today, -6));
        label = '7 hari terakhir';
      } else if (t.contains('bulan')) {
        from = ymd(DateTime(_today.year, _today.month, 1));
        label = 'bulan ini';
      } else if (core.period.value != null && !t.contains('hari ini')) {
        from = ymd(core.period.value!.startDate);
        label = 'periode ini';
      }
      final total = await core.repo.expenseTotal(from, today);
      final cats = await core.repo.categoryBreakdown(from, today);
      final top = cats.isEmpty
          ? ''
          : ' Terbesar: ${cats.first['name']} (${Money.fmt(cats.first['total'] as int)}).';
      return 'Pengeluaran $label: ${Money.fmt(total)}.$top';
    }
    if (t.contains('cukup') ||
        t.contains('bertahan') ||
        t.contains('berapa hari') ||
        t.contains('modal')) {
      final plans = [for (final p in core.pockets) p.plan];
      if (plans.isEmpty) return 'Belum ada pengaturan jatah.';
      if (plans.length == 1) {
        final plan = plans.first;
        final r = RunwayCalc.compute(plan, _today, core.main.value);
        return 'Utama ${Money.fmt(core.main.value)} cukup mengisi ${r.fullPeriods} periode lagi '
            '(${Money.fmt(plan.amount)}/periode), jadi jatah aman s/d ${fmtDate(r.fundedUntil)} '
            '(${r.days} hari termasuk hari ini). Tabungan tidak dihitung.';
      }
      final r = RunwayCalc.computeAll(plans, _today, core.main.value);
      return r.capped
          ? 'Utama ${Money.fmt(core.main.value)} cukup mengisi ${plans.length} jatah lebih dari 10 tahun.'
          : 'Utama ${Money.fmt(core.main.value)} cukup mengisi ${plans.length} jatah sesuai jadwalnya '
              's/d ${fmtDate(r.fundedUntil)} (${r.days} hari termasuk hari ini). Tabungan tidak dihitung.';
    }
    final pocketLine = core.pockets
        .map((p) => '${p.name} ${Money.fmt(p.balance)}')
        .join(' · ');
    if (t.contains('saldo') ||
        t.contains('tabungan') ||
        t.contains('utama') ||
        t.contains('total')) {
      return 'Utama ${Money.fmt(core.main.value)} · $pocketLine · Tabungan ${Money.fmt(core.savings.value)}. Total ${Money.fmt(core.total)}.';
    }
    if (t.contains('jatah') || t.contains('sisa')) {
      if (core.pockets.length > 1) return 'Sisa jatah: $pocketLine.';
      final pk = core.pockets.isEmpty ? null : core.pockets.first;
      return 'Sisa jatahmu ${Money.fmt(core.allowance.value)} dari ${Money.fmt(pk?.budget ?? 0)}.';
    }
    return 'Aku bisa mencatat ("makan 15k", "+500k ke utama", "transfer 50rb dari utama ke tabungan") dan menjawab "sisa jatah?", "pengeluaran minggu ini". Untuk cari/edit/hapus riwayat dengan AI, aktifkan AI lewat API key di Pengaturan.';
  }

  /// Snapshot keuangan ringkas (teks polos, bukan JSON) agar hemat token.
  /// Dikirim di setiap request sehingga pertanyaan saldo/jatah/estimasi
  /// terjawab tanpa tool round-trip.
  Future<String> _snapshot() async {
    final b = await core.engine.balances();
    final plans = await core.engine.activePlans();
    final boundary = plans.isEmpty ? 0 : plans.first.boundaryHour;
    final today = effectiveDate(DateTime.now(), boundary);
    final t = ymd(today);
    final main = b['main'] ?? 0, tab = b['savings'] ?? 0;
    final jatah = plans.fold<int>(0, (a, p) => a + (b[p.walletCode] ?? 0));
    final spentToday = await core.repo.expenseTotal(t, t);
    final spent7 = await core.repo.expenseTotal(ymd(addDays(today, -6)), t);
    final spentMonth = await core.repo
        .expenseTotal(ymd(DateTime(today.year, today.month, 1)), t);
    final avg7 = (spent7 / 7).round();
    final lines = <String>[
      'DATA KEUANGAN (Rupiah, akurat, hari ini $t ${fmtDate(today).split(',').first})',
      'Saldo: Utama $main | Tabungan $tab | Jatah total $jatah | Total ${main + jatah + tab}',
      'Keluar: hari ini $spentToday | 7 hari $spent7 (rata2 $avg7/hari) | bulan ini $spentMonth',
    ];
    if (plans.isEmpty) {
      lines.add('Jatah: belum diatur.');
      return lines.join('\n');
    }
    // Satu baris per jatah: nama [kode], jadwal, periode berjalan, sisa.
    lines.add('Jatah (${plans.length}), masing-masing dompet terpisah & diisi '
        'dari Utama tiap awal periodenya:');
    var perDayAll = 0.0;
    for (final p in plans) {
      final bal = b[p.walletCode] ?? 0;
      final perDay = p.amount / p.approxDays;
      perDayAll += perDay;
      final per = await core.engine.openPeriod(p.id);
      var line =
          '- ${p.displayName} [${p.walletCode}] ${p.label.replaceFirst('Jatah ', '')} '
          '${p.amount}/periode (≈${perDay.round()}/hari)';
      if (per != null) {
        final last = addDays(per.endDate, -1);
        final daysLeft = diffDays(last, today) + 1;
        line +=
            '. Periode ${ymd(per.startDate)} s/d ${ymd(last)} (sisa $daysLeft hari): '
            'budget ${per.budgetAmount + per.topupAmount}, terpakai ${per.spentTotal}, '
            'sisa $bal${daysLeft > 1 ? ' (≈${(bal / daysLeft).round()}/hari)' : ''}';
      }
      lines.add('$line.');
    }
    if (plans.length > 1) {
      lines.add('Setara semua jatah: ${perDayAll.round()}/hari, '
          '${(perDayAll * 7).round()}/minggu, ${(perDayAll * 30).round()}/bulan.');
      final first = plans.first.displayName;
      final mapped = [
        for (final cat in core.categoriesFor('expense'))
          if (core.pocketOf(cat['default_wallet'] as String?) != null)
            '${cat['name']}→${core.pocketOf(cat['default_wallet'] as String?)!.name}'
      ];
      lines.add(
          'Kategori→jatah: ${mapped.isEmpty ? '' : '${mapped.join(', ')}; '}lainnya→$first.');
    }
    final r = RunwayCalc.computeAll(plans, today, main);
    lines.add(r.capped
        ? 'Estimasi Utama: cukup mengisi semua jatah > 10 tahun.'
        : 'Estimasi Utama (mengisi semua jatah sesuai jadwal): terdanai s/d '
            '${ymd(r.fundedUntil)} = ${r.days} hari termasuk hari ini, '
            '${r.refills}× pengisian, sisa Utama ${r.remainder}. Tabungan tidak dihitung.');
    if (avg7 > 0) {
      lines.add('Estimasi pakai rata2 7 hari: (Utama+Jatah)/$avg7 = '
          '${((main + jatah) / avg7).toStringAsFixed(1)} hari.');
    }
    return lines.join('\n');
  }

  /// Riwayat ringkas untuk model: maks 10 pesan terakhir & ±2.400 karakter,
  /// pesan peran sama yang berurutan digabung (format bergantian user/model).
  /// Status draft (disimpan/dibatalkan) ikut agar model tahu hasilnya.
  List<Map<String, String>> _historyFor(List<ChatMessage> previous) {
    const maxMsgs = 10, maxChars = 2400, perMsg = 400;
    final picked = <ChatMessage>[];
    var used = 0;
    for (var i = previous.length - 1; i >= 0 && picked.length < maxMsgs; i--) {
      final len = math.min(previous[i].text.length, perMsg);
      if (used + len > maxChars) break;
      used += len;
      picked.insert(0, previous[i]);
    }
    final out = <Map<String, String>>[];
    for (final m in picked) {
      var t =
          m.text.length > perMsg ? '${m.text.substring(0, perMsg)}…' : m.text;
      if (m.replyTo != null) t = _withQuote(t, m.replyTo);
      if (m.drafts.isNotEmpty) {
        final states = m.drafts.map((d) => switch (d.state.value) {
              'saved' => 'disimpan',
              'cancelled' => 'dibatalkan',
              'edited' => 'diubah di form',
              _ => 'menunggu konfirmasi',
            });
        t = '$t [draft: ${states.join(', ')}]';
      }
      final role = m.role == 'user' ? 'user' : 'model';
      if (out.isNotEmpty && out.last['role'] == role) {
        out.last['text'] = '${out.last['text']}\n$t';
      } else {
        out.add({'role': role, 'text': t});
      }
    }
    // Semua penyedia: giliran pertama sebaiknya dari user.
    while (out.isNotEmpty && out.first['role'] == 'model') {
      out.removeAt(0);
    }
    return out;
  }

  /// Tool yang dikirim ke model: baca (calculate, query_data) selalu ada;
  /// propose_actions hanya bila ada jenis aksi yang boleh untuk pesan ini.
  @visibleForTesting
  Set<String> transactionToolsFor(String text, {bool afterOffer = false}) => {
        'calculate',
        'query_data',
        if (actionOpsFor(text, afterOffer: afterOffer).isNotEmpty)
          'propose_actions',
      };

  /// Jenis aksi (op di propose_actions) yang boleh untuk pesan ini.
  /// [afterOffer]: pesan asisten sebelumnya menawarkan/menanyakan sesuatu
  /// ("Mau aku catat?") → jawaban singkat "iya/oke" boleh membuat draft.
  @visibleForTesting
  Set<String> actionOpsFor(String text, {bool afterOffer = false}) {
    final lower = text.toLowerCase();
    final question = RegExp(
            r'(\?|\b(berapa|kapan|apakah|gimana|bagaimana|cukup|bisa|sisa|total|rata|analisis|banding|habis)\b)')
        .hasMatch(lower);
    // Pengandaian/pertanyaan ("jika beli aquarium 600k cukup sampai kapan")
    // tidak diberi tool catat. Kata keinginan ("mau", "pengen") TIDAK
    // dihitung: "aku mau kamu kasih tabungan 40rb" adalah perintah. Lebih
    // baik tool tersedia (draft tetap butuh konfirmasi) daripada model
    // tanpa tool mengarang "silakan tekan Simpan".
    final conditional = RegExp(
            r'\b(jika|jikalau|kalau|kalo|klo|seandainya|andai(kan)?|misal(nya)?|'
            r'simulasi(kan)?|estimasi|perkiraan|kira[- ]kira)\b')
        .hasMatch(lower);
    final command = RegExp(
            r'\b(catat(kan)?|simpan|tolong|kasih|beri(kan)?|isi(kan|in)?|'
            r'tambah(kan|in)?|masuk(kan|in)?|pindah(kan|in)?|transfer|trasfer|'
            r'kirim(kan|in)?|setor(kan|in)?|tarik|ambil)\b')
        .hasMatch(lower);
    final explicitRecord =
        RegExp(r'^\s*(tolong\s+)?(catat|catatkan|simpan|input)\b')
            .hasMatch(lower);
    final hypothetical =
        (conditional && !explicitRecord) || (question && !command);
    final agree = afterOffer &&
        RegExp(r'^\s*(iya|ya|yap|yup|ok|oke|okay|boleh|gas|lanjut|setuju|betul|bener|siap|catat(kan)?|simpan)\b')
            .hasMatch(lower);
    if (agree) {
      return {'expense', 'income', 'transfer'};
    }
    final delete = RegExp(r'\b(hapus|delete|batalkan|batal)\b').hasMatch(lower);
    final hasAmount = LocalParser.parseAmount(text) != null;
    final edit = RegExp(r'\b(edit|ubah|ganti|koreksi)\b').hasMatch(lower);
    final transfer =
        RegExp(r'\b(transfer|trasfer|pindah(kan)?)\b').hasMatch(lower);
    final income = LocalParser.isIncome(text);
    final expense =
        RegExp(r'\b(cat(at|atkan)?|makan|minum|jajan|kopi|bensin|beli|belanja|bayar)\b')
                .hasMatch(lower) ||
            (!question &&
                LocalParser.parseAmount(text) != null &&
                !RegExp(r'\b(riwayat|transaksi|cari|terakhir)\b')
                    .hasMatch(lower));
    final history = delete ||
        edit ||
        (!expense &&
            !income &&
            !transfer &&
            RegExp(r'\b(riwayat|transaksi|cari|terakhir)\b').hasMatch(lower));
    // Ada niat mencatat → beri KETIGA tool catat; model yang memilih jenis
    // dari maksud kalimat. Angka saja tidak otomatis berarti pengeluaran
    // ("nemu uang 50k, tambahkan ke utama" = pemasukan).
    final record = !hypothetical &&
        !history &&
        (hasAmount || expense || income || transfer);
    return {
      if (record) ...{'expense', 'income', 'transfer'},
      if (delete) 'delete',
      if (edit) 'edit',
    };
  }

  Future<void> _askAi(String text, String key, CancelToken cancelToken,
      {Set<String>? forceOps,
      String? systemExtra,
      String? receiptText,
      int? expectTotal,
      Future<bool> Function(List<DraftTx>)? onDrafts}) async {
    // Pesan user terakhir = pesan saat ini (tanpa kutipan balasan).
    final allMessages = messages.toList();
    final currentIndex = allMessages.lastIndexWhere((m) => m.role == 'user');
    final raw = currentIndex < 0 ? text : allMessages[currentIndex].text;
    final previous = allMessages
        .take(currentIndex < 0 ? allMessages.length : currentIndex)
        .where((m) =>
            !m.error && !(m.role == 'assistant' && m.text.startsWith('Halo!')))
        .toList();
    ChatMessage? lastAssistant;
    for (final m in previous.reversed) {
      if (m.role == 'assistant') {
        lastAssistant = m;
        break;
      }
    }
    final afterOffer = lastAssistant != null &&
        (lastAssistant.text.trim().endsWith('?') ||
            lastAssistant.drafts.isNotEmpty);
    // Mode struk: aksi dipaksa 'expense' (maksud sudah jelas dari fitur scan).
    final ops = forceOps ?? actionOpsFor(raw, afterOffer: afterOffer);
    final enabledTools = forceOps != null
        ? {'calculate', 'propose_actions'}
        : transactionToolsFor(raw, afterOffer: afterOffer);
    final snapshot = await _snapshot();
    String systemFor(Set<String> enabledTools, Set<String> ops) {
      final canPropose = enabledTools.contains('propose_actions');
      final multiPocket = core.pockets.length > 1;
      return [
        'Kamu Asisten Jatah, asisten keuangan pribadi. Bahasa Indonesia, singkat, ramah, maks 4 kalimat. Format uang Rp1.500.000.',
        'Kamu PUNYA akses data pengguna di DATA KEUANGAN di bawah; jawab saldo/jatah/estimasi langsung dari sana. Jangan bilang tidak tahu saldo.',
        'Untuk hitungan yang tidak ada di data (mis. bertahan berapa hari jika belanja X/hari, target nabung), pakai calculate; jangan hitung di kepala. Tunjukkan rumus singkatnya.',
        'Untuk pengeluaran rentang tanggal lain atau per kategori, pakai query_data kind=spending. Jangan mengarang angka.',
        'Pertanyaan pengandaian ("jika/kalau beli X Rp…, cukup sampai kapan?") BUKAN pencatatan: jawab dengan menghitung (kurangi dari saldo, bandingkan dengan jatah/estimasi); tawarkan mencatat hanya bila pengguna minta.',
        'Perhatikan riwayat percakapan: rujukan seperti "itu", "yang tadi", "kalau 300k?" mengacu ke pesan sebelumnya.',
        if (canPropose)
          'Semua pencatatan/edit/hapus lewat SATU tool propose_actions: kumpulkan SEMUA aksi permintaan ini dalam satu panggilan (array actions). Op yang boleh sekarang: ${ops.join(', ')}. '
              'Tentukan op dari MAKSUD kalimat, bukan dari adanya angka: uang masuk (gaji, bonus, nemu/menemukan uang, dikasih, hadiah, refund, kembalian, "tambahkan ke dompet X") → income; memindahkan uang antar dompet → transfer; membeli/membayar sesuatu → expense. '
              'Bila ada beberapa barang/nominal, buat satu aksi expense untuk TIAP barang. '
              'Bila transfer tanpa dompet asal/tujuan yang jelas, atau jenisnya ambigu, tanyakan dulu; jangan membuat draft. '
              'JANGAN membuat transfer sendiri untuk menutup kekurangan saldo; aplikasi menanganinya saat konfirmasi.',
        if (canPropose && (ops.contains('edit') || ops.contains('delete')))
          'Sebelum edit/hapus, cari transaksi dulu dengan query_data kind=transactions; jangan menebak bila hasil tidak unik.',
        'Kamu TIDAK bisa menyimpan transaksi sendiri: transaksi baru hanya bisa diajukan lewat tool, lalu tersimpan setelah pengguna menekan Simpan di kartu. '
            'Jangan pernah menulis "berhasil dicatat", "sudah ditambahkan", "saldo sekarang …", "ini drafnya", atau "tekan Simpan" tanpa memanggil tool — kartu konfirmasi HANYA muncul bila kamu memanggil tool. '
            'Bila pengguna menyetujui tawaranmu ("ya", "oke") atau menanyakan kartu yang tidak muncul, panggil tool-nya sekarang.',
        if (ops.contains('expense'))
          'Pengeluaran: wallet_code auto (${core.savingsMinus.value ? 'jatah→Tabungan, boleh minus' : 'jatah→Tabungan→Utama'}) kecuali dompet disebut. '
              '${multiPocket ? 'Isi jatah dengan nama jatah bila pengguna menyebutnya; kosongkan agar mengikuti kategori. ' : ''}'
              'Kategori: ${core.categoriesFor('expense').map((c) => c['name']).join(', ')}.',
        if (multiPocket && canPropose)
          'Kode dompet jatah ada di [kurung] pada DATA; pakai kode itu untuk from/to/wallet_code.',
        if (systemExtra != null) systemExtra,
        snapshot,
      ].join('\n');
    }

    final history = _historyFor(previous);
    final model = aiModel.value;
    final pending = <DraftTx>[];
    final searchedIds = <String>{};
    AiReply r;
    try {
      r = await _client.ask(
          apiKey: key,
          model: model,
          systemPrompt: systemFor(enabledTools, ops),
          history: history,
          userText: text,
          cancelToken: cancelToken,
          enabledTools: enabledTools,
          continueAfterAction: LocalParser.amountCount(raw) > 1,
          onToolCall: (name, args) => _handleToolCall(
              name, args, pending, searchedIds, raw, ops,
              expectTotal: expectTotal));
    } on AiCancelledException {
      await _say('Permintaan AI dihentikan.', drafts: pending);
      return;
    } on AiException catch (e) {
      if (pending.isEmpty) rethrow;
      await _say('${e.message} Draft aksi tetap menunggu konfirmasi.',
          drafts: pending, error: true);
      return;
    }
    // Model mengaku sudah mencatat tanpa memanggil tool → tidak ada yang
    // tersimpan. Minta ulang sekali dengan tool catat WAJIB dipanggil.
    // Niat mencatat bisa datang dari konteks ("Ya", "Mana?" setelah
    // tawaran transfer), jadi cek juga nominal di pesan-pesan sebelumnya.
    final hypothetical = LocalParser.isQuestionOrHypothetical(raw);
    final contextHasAmount = LocalParser.parseAmount(raw) != null ||
        // Model menyebut nominal di klaimnya sendiri ("draf Rp40.000 …").
        LocalParser.parseAmount(r.reply) != null ||
        previous.reversed
            .take(6)
            .any((m) => LocalParser.parseAmount(m.text) != null);
    final falseClaim =
        claimsDraft(r.reply) || (claimsBalanceChange(r.reply) && !hypothetical);
    if (pending.isEmpty && falseClaim && contextHasAmount) {
      debugPrint('AI mengaku mencatat tanpa tool; minta ulang (tool wajib).');
      _step('Memastikan draft benar-benar dibuat');
      const recordTools = {'propose_actions'};
      const recordOps = {'expense', 'income', 'transfer'};
      try {
        r = await _client.ask(
            apiKey: key,
            model: model,
            systemPrompt: systemFor(recordTools, recordOps),
            history: history,
            userText: text,
            cancelToken: cancelToken,
            enabledTools: recordTools,
            requireTool: true,
            continueAfterAction: LocalParser.amountCount(raw) > 1,
            onToolCall: (name, args) => _handleToolCall(
                name, args, pending, searchedIds, raw, recordOps,
                expectTotal: expectTotal));
      } on AiCancelledException {
        await _say('Permintaan AI dihentikan.', drafts: pending);
        return;
      } on AiException catch (e) {
        debugPrint('Minta ulang gagal: ${e.message}');
      }
      if (pending.isEmpty) {
        // Tetap tanpa draft: jangan tampilkan klaim palsu.
        if (await _recordLocally(raw)) return;
        await _say(
            'AI menjawab seolah sudah mencatat, tapi tidak membuat draft — '
            'belum ada yang tersimpan. Coba lagi atau ganti model.',
            error: true,
            retryText: text,
            suggestModel: true);
        return;
      }
    }
    // Draft dibuat: pakai ringkasan spesifik (bukan kalimat generik) agar
    // jelas bagi pengguna dan riwayat AI di giliran berikutnya.
    if (receiptText != null) {
      for (final d in pending) {
        d.receiptText = receiptText;
      }
    }
    if (onDrafts != null && pending.isNotEmpty && await onDrafts(pending)) {
      return;
    }
    final creates = pending.where((d) => d.action == 'create').toList();
    await _say(
        creates.isNotEmpty && creates.length == pending.length
            ? _draftsSummary(creates)
            : (r.reply.isEmpty
                ? 'Maaf, aku kurang paham. Bisa diulang?'
                : r.reply),
        drafts: pending);
  }

  /// Balasan yang mengklaim transaksi sudah tersimpan, atau draft/kartu
  /// konfirmasi sudah dibuat ("ini draf transfer…, tekan Simpan").
  @visibleForTesting
  static bool claimsDraft(String reply) => RegExp(
          r'\b(berhasil|sudah|telah|sukses)\s+(aku\s+|saya\s+)?(di)?(catat|simpan|tambah|masuk|transfer|pindah|buat)(kan)?\b|'
          r'\b(tercatat|tersimpan|ditambahkan)\b|'
          r'\btekan\s+(tombol\s+)?simpan\b|'
          r'\b(ini|berikut)\s+(adalah\s+)?draf|'
          r'\bdraf\w*\s+(\S+\s+){0,8}?(siap|sudah|telah|berikut|di\s?bawah|muncul)\b|'
          r'\bkartu\s+(\S+\s+){0,4}?(di\s?bawah|yang\s+muncul|konfirmasi)\b')
      .hasMatch(reply.toLowerCase());

  /// Balasan yang menyatakan saldo/jatah berubah ("jatah Anda menjadi …").
  /// Wajar untuk jawaban pengandaian, jadi hanya dipakai bila pesan
  /// pengguna bukan pertanyaan/pengandaian.
  @visibleForTesting
  static bool claimsBalanceChange(String reply) => RegExp(
          r'\b(saldo|jatah|tabungan|utama)\b[^.]{0,40}\b(sekarang|menjadi|jadi|bertambah|berkurang)\b')
      .hasMatch(reply.toLowerCase());

  @visibleForTesting
  static bool claimsRecorded(String reply) =>
      claimsDraft(reply) || claimsBalanceChange(reply);

  /// Pintu masuk tool umum → operasi internal ([_runOp]).
  Future<Map<String, Object?>> _handleToolCall(
      String name,
      Map<String, dynamic> args,
      List<DraftTx> pending,
      Set<String> searchedIds,
      String userText,
      Set<String> ops,
      {int? expectTotal}) async {
    _step(_toolStepLabels[name] ?? 'Menjalankan $name');
    switch (name) {
      case 'calculate':
        return _runOp('calculate', args, pending, searchedIds, userText);
      case 'query_data':
        return switch (args['kind']) {
          'spending' =>
            _runOp('get_spending', args, pending, searchedIds, userText),
          'transactions' =>
            _runOp('search_transactions', args, pending, searchedIds, userText),
          _ => Future.value(<String, Object?>{
              'ok': false,
              'message': 'kind harus spending | transactions.'
            }),
        };
      case 'propose_actions':
        final actions = args['actions'];
        if (actions is! List || actions.isEmpty) {
          return {'ok': false, 'message': 'actions kosong.'};
        }
        final results = <Map<String, Object?>>[];
        final before = pending.length;
        for (final a in actions.take(10)) {
          if (a is! Map) continue;
          final act = Map<String, dynamic>.from(a);
          final op = '${act['op']}';
          if (!ops.contains(op)) {
            results.add({
              'op': op,
              'ok': false,
              'message': 'Aksi "$op" tidak diizinkan untuk permintaan ini.'
            });
            continue;
          }
          _step(_toolStepLabels[op] ?? 'Menyiapkan draft');
          final r = await _runOp(
              switch (op) {
                'expense' => 'create_expense',
                'income' => 'create_income',
                'transfer' => 'transfer_money',
                'edit' => 'edit_transaction',
                'delete' => 'delete_transaction',
                _ => op,
              },
              act,
              pending,
              searchedIds,
              userText);
          results.add({'op': op, ...r});
        }
        // Pecah struk: jumlah semua aksi HARUS persis total struk. Bila tidak,
        // buang & minta model memperbaiki (loop tool memberinya kesempatan).
        if (expectTotal != null) {
          final added = pending.sublist(before);
          final sum = added.fold<int>(0, (a, d) => a + d.amount);
          if (sum != expectTotal) {
            pending.removeRange(before, pending.length);
            return {
              'ok': false,
              'message': 'Jumlah semua aksi Rp$sum harus persis sama dengan total struk Rp$expectTotal '
                  '(selisih Rp${expectTotal - sum}). Bagi pajak/diskon/pembulatan ke aksi yang ada, '
                  'lalu panggil propose_actions lagi dengan SEMUA aksi sekaligus.',
            };
          }
        }
        return {
          'ok': results.any((r) => r['ok'] == true),
          'results': results,
        };
    }
    return {'ok': false, 'message': 'Tool tidak dikenal.'};
  }

  /// Operasi internal (satu per jenis aksi) di balik tool umum.
  Future<Map<String, Object?>> _runOp(String name, Map<String, dynamic> args,
      List<DraftTx> pending, Set<String> searchedIds, String userText) async {
    if (name == 'calculate') {
      final expr = '${args['expression'] ?? ''}';
      final v = Calc.eval(expr);
      if (v == null) return {'ok': false, 'message': 'Ekspresi tidak valid.'};
      return {
        'ok': true,
        'expression': expr,
        'result': v == v.roundToDouble()
            ? v.toInt()
            : double.parse(v.toStringAsFixed(2)),
      };
    }

    if (name == 'get_spending') {
      final re = RegExp(r'^\d{4}-\d{2}-\d{2}$');
      final from = '${args['from'] ?? ''}';
      var to = '${args['to'] ?? ''}';
      if (!re.hasMatch(from))
        return {'ok': false, 'message': 'from harus YYYY-MM-DD.'};
      if (!re.hasMatch(to)) to = ymd(_today);
      final days = diffDays(parseYmd(to), parseYmd(from)) + 1;
      if (days < 1 || days > 3660) {
        return {'ok': false, 'message': 'Rentang tanggal tidak valid.'};
      }
      final sum =
          await core.repo.transactionSummary(QueryFilter(from: from, to: to));
      final cats = await core.repo.categoryBreakdown(from, to);
      final out = sum['tout'] as int? ?? 0;
      return {
        'ok': true,
        'from': from,
        'to': to,
        'days': days,
        'expense_total': out,
        'income_total': sum['tin'] as int? ?? 0,
        'daily_avg_expense': (out / days).round(),
        'by_category': {
          for (final c in cats.take(8)) '${c['name']}': c['total'],
        },
      };
    }

    if (name == 'create_expense') {
      final d = _validate({
        ...args,
        'kind': 'expense',
        'wallet_code':
            LocalParser.resolveExpenseWallet(userText, args['wallet_code']),
      });
      if (d == null)
        return {'ok': false, 'message': 'Data transaksi tidak valid.'};
      // Jatah: disebut user di teks > pilihan AI > ikut kategori.
      d.pocket =
          LocalParser.explicitPocket(userText) ?? _pocketByName(args['jatah']);
      d.needsReview = args['needs_review'] == true;
      _attachItems(d, args['items']);
      pending.add(d);
      return {
        'ok': true,
        'message': 'Draft siap menunggu konfirmasi pengguna.',
        if (core.pockets.length > 1)
          'jatah': core.pocketOf(expenseTarget(d).pocket)?.name,
      };
    }

    if (name == 'create_income') {
      final d = _validate({...args, 'kind': 'income'});
      if (d == null)
        return {'ok': false, 'message': 'Data transaksi tidak valid.'};
      pending.add(d);
      return {
        'ok': true,
        'message': 'Draft siap menunggu konfirmasi pengguna.'
      };
    }

    if (name == 'transfer_money') {
      final d = _validate({...args, 'kind': 'transfer'});
      if (d == null)
        return {'ok': false, 'message': 'Detail transfer tidak valid.'};
      pending.add(d);
      return {
        'ok': true,
        'message': 'Draft transfer siap menunggu konfirmasi pengguna.'
      };
    }

    if (name == 'search_transactions') {
      final query = (args['query'] as String? ?? '').trim();
      final rows =
          await core.repo.transactions(QueryFilter(q: query), limit: 20);
      final matches =
          rows.where((r) => r['status'] == 'posted').take(10).toList();
      searchedIds.addAll(matches.map((r) => r['id'] as String));
      return {
        'transactions': [
          for (final r in matches)
            {
              'transaction_id': r['id'],
              'type': r['type'],
              'amount': r['amount'],
              'note': r['note'],
              'category': r['cname'],
              'date': r['local_date'],
              'wallets': [
                for (final e in (r['entries'] as List).cast<DbRow>())
                  {
                    'wallet': e['wallet_id'],
                    'direction': e['direction'],
                    'amount': e['amount']
                  }
              ]
            }
        ]
      };
    }

    final targetId = args['transaction_id'];
    if (targetId is! String || !searchedIds.contains(targetId)) {
      return {
        'ok': false,
        'message':
            'Transaksi harus ditemukan melalui pencarian riwayat pada permintaan ini.'
      };
    }
    final row = await core.repo.txDetail(targetId);
    if (row == null || row['status'] != 'posted') {
      return {
        'ok': false,
        'message': 'Transaksi tidak ditemukan atau sudah dibatalkan.'
      };
    }

    if (name == 'delete_transaction') {
      final type = row['type'] as String;
      if (type.startsWith('rollover') || type == 'refund') {
        return {
          'ok': false,
          'message': 'Transaksi sistem ini tidak dapat dibatalkan.'
        };
      }
      pending.add(DraftTx(
        kind: type,
        amount: row['amount'] as int,
        date: parseYmd(row['local_date'] as String),
        note: (row['note'] as String?) ?? '',
        action: 'delete',
        targetTxId: targetId,
        reason: (args['reason'] as String?) ?? 'Dihapus lewat asisten',
      ));
      return {
        'ok': true,
        'message':
            'Pembatalan disiapkan. Dana akan dikembalikan setelah pengguna konfirmasi.'
      };
    }

    if (name == 'edit_transaction') {
      final type = row['type'] as String;
      if (type != 'expense' && type != 'income' && type != 'transfer') {
        return {
          'ok': false,
          'message': 'Jenis transaksi ini tidak dapat diedit.'
        };
      }
      final amountValue = args['amount'];
      final amount = amountValue == null
          ? row['amount'] as int
          : (amountValue is num
              ? amountValue.toInt()
              : int.tryParse('$amountValue'));
      if (amount == null || amount < 1 || amount > Money.max) {
        return {'ok': false, 'message': 'Nominal baru tidak valid.'};
      }
      final entries = (row['entries'] as List).cast<DbRow>();
      String? transferWallet(String direction) {
        for (final entry in entries) {
          if (entry['direction'] == direction) {
            return entry['wallet_id'] as String;
          }
        }
        return null;
      }

      final requested = <String, dynamic>{
        'kind': type,
        'amount': amount,
        'note': args['note'] ?? row['note'] ?? '',
        'category_name': args['category_name'] ?? row['cname'] ?? '',
        'local_date': args['local_date'] ?? row['local_date'],
        if (type == 'expense')
          'wallet_code': LocalParser.explicitWallet(userText) ??
              (row['funding_mode'] == 'single' ? row['target_wallet'] : 'auto'),
        if (type == 'income')
          'wallet_code': args['wallet_code'] ?? row['target_wallet'] ?? 'main',
        if (type == 'transfer') ...{
          'from': args['from'] ?? transferWallet('out'),
          'to': args['to'] ?? transferWallet('in'),
        },
      };
      final edited = _validate(requested);
      if (edited == null)
        return {'ok': false, 'message': 'Perubahan tidak valid.'};
      edited
        ..action = 'edit'
        ..targetTxId = targetId
        ..categoryId = type == 'income'
            ? row['category_id'] as String?
            : edited.categoryId;
      pending.add(edited);
      return {
        'ok': true,
        'message':
            'Perubahan disiapkan. Pengguna harus mengonfirmasi sebelum disimpan.'
      };
    }

    return {'ok': false, 'message': 'Aksi tidak dikenal.'};
  }

  /// Pasang rincian item dari AI. Jumlah item dijaga = total draft: bila
  /// meleset (OCR/AI salah), tambahkan baris "Selisih" agar transparan dan
  /// tandai untuk diperiksa, bukan mengubah total diam-diam.
  void _attachItems(DraftTx d, Object? raw) {
    if (raw is! List) return;
    final items = <ReceiptItem>[];
    for (final r in raw.take(60)) {
      if (r is! Map) continue;
      final a = r['amount'];
      final amount = a is num ? a.toInt() : int.tryParse('$a');
      final name = '${r['name'] ?? ''}'.trim();
      if (amount == null || amount == 0 || amount.abs() > Money.max) continue;
      items.add(ReceiptItem(name.isEmpty ? 'Item' : name, amount));
    }
    if (items.isEmpty) return;
    final diff = d.amount - items.fold<int>(0, (a, i) => a + i.amount);
    if (diff != 0) {
      items.add(ReceiptItem('Selisih / pembulatan', diff));
      d.needsReview = true;
    }
    d.items = items;
  }

  /// Ubah satu item struk (nama/jumlah); total draft = jumlah semua item.
  /// False + toast bila hasilnya tidak valid.
  bool editReceiptItem(DraftTx d, int index, {String? name, int? amount}) {
    final items = d.items;
    if (items == null || index < 0 || index >= items.length) return false;
    if (d.state.value != 'pending') return false;
    final it = items[index];
    final newAmount = amount ?? it.amount;
    if (newAmount == 0 || newAmount.abs() > Money.max) {
      AppToast.error('Nominal item tidak valid.');
      return false;
    }
    final total =
        items.fold<int>(0, (a, i) => a + i.amount) - it.amount + newAmount;
    if (total < 1 || total > Money.max) {
      AppToast.error('Total harus lebih dari Rp0.');
      return false;
    }
    final n = (name ?? it.name).trim();
    it.name = n.isEmpty ? it.name : n;
    it.amount = newAmount;
    d.amount = total;
    d.needsReview = false; // sudah diperiksa pengguna
    d.state.refresh();
    persistDraft(d);
    return true;
  }

  bool removeReceiptItem(DraftTx d, int index) {
    final items = d.items;
    if (items == null ||
        items.length < 2 ||
        index < 0 ||
        index >= items.length) {
      return false;
    }
    if (d.state.value != 'pending') return false;
    final total = d.amount - items[index].amount;
    if (total < 1) {
      AppToast.error('Total harus lebih dari Rp0.');
      return false;
    }
    items.removeAt(index);
    d.amount = total;
    d.state.refresh();
    persistDraft(d);
    return true;
  }

  /// Validasi klien: jangan percaya model (§13.4).
  DraftTx? _validate(Map<String, dynamic> d) {
    final kind = d['kind'];
    if (kind != 'expense' && kind != 'income' && kind != 'transfer') {
      return null;
    }
    final a = d['amount'];
    final amount = a is num ? a.toInt() : int.tryParse('$a');
    if (amount == null || amount < 1 || amount > Money.max) return null;
    // Dompet valid: Utama, Tabungan, 'allowance' (jatah generik), atau kode jatah aktif.
    String? wallet(dynamic v) => (v == 'main' ||
            v == 'allowance' ||
            v == 'savings' ||
            (v is String && core.pocketOf(v) != null))
        ? v as String
        : null;
    var date = _today;
    final ds = d['local_date'];
    if (ds is String && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(ds)) {
      final p = parseYmd(ds);
      if (!p.isAfter(_today) &&
          p.millisecondsSinceEpoch >=
              (core.plan.value?.startAt ?? 0) - 86400000) {
        date = p;
      }
    }
    String? cat;
    if (kind == 'expense') {
      final name = d['category_name'] is String
          ? (d['category_name'] as String).toLowerCase()
          : '';
      cat = 'c_other';
      var best = 3;
      for (final c in core.categoriesFor('expense')) {
        final dist = _lev(name, (c['name'] as String).toLowerCase());
        if (dist < best) {
          best = dist;
          cat = c['id'] as String;
        }
      }
    }
    if (kind == 'transfer') {
      final f = wallet(d['from']);
      final t = wallet(d['to']);
      if (f == null || t == null || f == t) return null;
      return DraftTx(
          kind: 'transfer',
          amount: amount,
          date: date,
          note: d['note'] is String ? d['note'] as String : 'Transfer',
          from: f,
          to: t);
    }
    return DraftTx(
        kind: kind as String,
        amount: amount,
        categoryId: cat,
        date: date,
        note: d['note'] is String ? d['note'] as String : '',
        wallet: wallet(d['wallet_code']));
  }

  /// Simpan semua draft yang masih menunggu, lalu satu ringkasan.
  Future<void> confirmAll(List<DraftTx> drafts) async {
    final todo = drafts.where((d) => d.state.value == 'pending').toList();
    var ok = 0;
    for (final d in todo) {
      if (await confirm(d, announce: false)) {
        ok++;
      } else {
        break; // gagal (mis. dana kurang): pesan sudah ditampilkan
      }
    }
    if (ok == 0) return;
    final total = todo.take(ok).fold<int>(0, (a, d) => a + d.amount);
    final sisa = core.pockets
        .map((p) => '${p.name} ${Money.fmt(p.balance)}')
        .join(' · ');
    await _say('✅ $ok transaksi tercatat (${Money.fmt(total)}) · Sisa $sisa');
  }

  /// Simpan satu draft. [announce]=false: tanpa pesan sukses (dipakai
  /// [confirmAll]). Mengembalikan true bila tersimpan.
  Future<bool> confirm(DraftTx d, {bool announce = true}) async {
    if (d.state.value != 'pending') return false;
    d.state.value = 'saving';
    try {
      if (d.action == 'delete') {
        await core.engine.voidTx(d.targetTxId!, reason: d.reason);
        d.state.value = 'saved';
        await persistDraft(d);
        await core.refresh(roll: false);
        if (announce) {
          await _say(
              '✅ Transaksi dibatalkan dan dana dikembalikan ke dompet asal.');
        }
        return true;
      }
      final now = DateTime.now();
      final at = dOnly(d.date) == dOnly(now)
          ? now
          : DateTime(d.date.year, d.date.month, d.date.day, 12);
      PostResult res;
      final target = expenseTarget(d);
      // 'allowance' generik (pemasukan/transfer) → jatah aktif pertama.
      String w(String? code) => code == 'allowance' && core.pockets.isNotEmpty
          ? core.pockets.first.code
          : code ?? 'main';
      if (d.action == 'edit') {
        if (d.kind == 'expense') {
          res = await core.engine.editExpense(
              d.targetTxId!,
              ExpenseDraft(
                  amount: d.amount,
                  categoryId: d.categoryId,
                  note: d.note,
                  mode: target.single != null ? 'single' : 'auto',
                  walletCode: target.single,
                  pocket: target.pocket,
                  occurredAt: at,
                  source: 'ai',
                  idempotencyKey: d.idem));
        } else if (d.kind == 'income') {
          res = await core.engine.editIncome(d.targetTxId!,
              wallet: w(d.wallet),
              amount: d.amount,
              categoryId: d.categoryId,
              note: d.note,
              at: at,
              idem: d.idem);
        } else {
          res = await core.engine.editTransfer(d.targetTxId!,
              from: w(d.from),
              to: w(d.to),
              amount: d.amount,
              note: d.note,
              at: at,
              idem: d.idem,
              source: 'ai');
        }
      } else if (d.kind == 'income') {
        res = await core.engine.addIncome(
            wallet: w(d.wallet),
            amount: d.amount,
            categoryId: 'ci_other',
            note: d.note,
            at: at,
            source: 'ai',
            idem: d.idem);
      } else if (d.kind == 'transfer') {
        res = await core.engine.transfer(
            from: w(d.from),
            to: w(d.to),
            amount: d.amount,
            note: d.note,
            at: at,
            idem: d.idem,
            source: 'ai');
      } else {
        res = await core.engine.postExpense(ExpenseDraft(
            amount: d.amount,
            categoryId: d.categoryId,
            note: d.note.isEmpty ? null : d.note,
            mode: target.single != null ? 'single' : 'auto',
            walletCode: target.single,
            pocket: target.pocket,
            occurredAt: at,
            source: 'ai',
            idempotencyKey: d.idem));
      }
      if (!res.ok) {
        d.state.value = 'pending';
        // Kekurangan dana: tawarkan transfer penutup, lalu coba lagi.
        final wallet = d.kind == 'transfer' ? w(d.from) : (target.single);
        if (res.shortage > 0 && wallet != null && d.action != 'delete') {
          if (await _coverShortage(d, wallet, res.shortage)) {
            return await confirm(d, announce: announce);
          }
          return false;
        }
        await _say(
            'Dana kurang ${Money.fmt(res.shortage)}. Tambah modal atau ubah nominal dulu.',
            error: true);
        return false;
      }
      d.txId = res.txId;
      if (res.legs.isNotEmpty) {
        d.legs = {for (final l in res.legs) l.walletCode: l.amount};
      }
      d.state.value = 'saved';
      await persistDraft(d);
      await core.refresh(roll: false);
      if (!announce) return true;
      final pk = core.pocketOf(target.pocket);
      await _say(d.action == 'edit'
          ? '✅ Pengeluaran diperbarui · Dana transaksi lama sudah dikoreksi.'
          : (d.kind == 'expense' && pk != null
              ? '✅ Tercatat · Sisa ${pk.name} ${Money.fmt(pk.balance)}'
              : '✅ Tercatat'));
      return true;
    } catch (e) {
      d.state.value = 'pending';
      await _say('Gagal menyimpan: $e', error: true);
      return false;
    }
  }

  /// Dompet [wallet] kurang [shortage] untuk [d]. Cari dompet lain yang
  /// cukup, tanya pengguna, lalu transfer (catatan menyebut transaksi yang
  /// ditutup). True bila transfer berhasil dan [d] boleh dicoba lagi.
  Future<bool> _coverShortage(DraftTx d, String wallet, int shortage) async {
    String nameOf(String c) => switch (c) {
          'main' => 'Utama',
          'savings' => 'Tabungan',
          _ => core.pocketOf(c)?.name ?? c,
        };
    final label = d.note.trim().isEmpty ? 'transaksi' : '"${d.note.trim()}"';
    // Urutan: Tabungan, Utama, lalu jatah lain. Jangan ambil dompet yang
    // sudah ikut dipakai pengeluaran auto (percuma).
    final candidates = [
      'savings',
      'main',
      for (final p in core.pockets) p.code,
    ].where((c) => c != wallet && core.balanceOf(c) >= shortage).toList();
    if (candidates.isEmpty) {
      await _say(
          'Dana ${nameOf(wallet)} kurang ${Money.fmt(shortage)} untuk $label, '
          'dan tidak ada dompet lain yang cukup. Tambah modal atau ubah nominal dulu.',
          error: true);
      return false;
    }
    final from = candidates.first;
    await _say(
        'Saldo ${nameOf(wallet)} kurang ${Money.fmt(shortage)} untuk $label. '
        'Aku usulkan transfer ${Money.fmt(shortage)} dari ${nameOf(from)} dulu.');
    final ok = await confirmDialog(
        'Dana ${nameOf(wallet)} kurang',
        'Transfer ${Money.fmt(shortage)} dari ${nameOf(from)} ke ${nameOf(wallet)} '
            'untuk menutup kekurangan $label, lalu lanjutkan menyimpan?',
        ok: 'Transfer & lanjut');
    if (!ok) {
      await _say('Transfer dibatalkan; draft tetap menunggu.');
      return false;
    }
    final res = await core.engine.transfer(
        from: from,
        to: wallet,
        amount: shortage,
        note:
            'Tambah kekurangan: ${d.note.trim().isEmpty ? 'transaksi' : d.note.trim()}',
        at: DateTime.now(),
        idem: const Uuid().v4(),
        source: 'ai');
    if (!res.ok) {
      await _say('Transfer gagal: dana ${nameOf(from)} kurang.', error: true);
      return false;
    }
    await core.refresh(roll: false);
    await _say(
        '✅ Transfer ${Money.fmt(shortage)} ${nameOf(from)} → ${nameOf(wallet)} selesai. Melanjutkan penyimpanan.');
    return true;
  }

  void cancel(DraftTx d) {
    d.state.value = 'cancelled';
    persistDraft(d);
  }

  void edit(DraftTx d) {
    if (d.action != 'create') return;
    if (d.kind != 'expense') {
      AppToast.info('Ubah lewat tombol Transfer / Saldo di Beranda.');
      return;
    }
    d.state.value = 'edited';
    persistDraft(d);
    final target = expenseTarget(d);
    Get.toNamed('/expense', arguments: {
      'amount': d.amount,
      'categoryId': d.categoryId,
      'note': d.note,
      'source': target.single == null
          ? 'auto'
          : (isPocket(target.single) ? 'pocket' : target.single),
      'pocket': target.pocket,
      'date': d.date,
      'fromAi': true,
    });
  }
}

ChatController ensureChat() => Get.isRegistered<ChatController>()
    ? Get.find<ChatController>()
    : Get.put(ChatController(), permanent: true);

class AiChatPage extends StatelessWidget {
  const AiChatPage({super.key});
  @override
  Widget build(BuildContext context) {
    final a = Get.arguments;
    return Scaffold(
      appBar: AppBar(title: const Text('Asisten Jatah')),
      body: SafeArea(
          child: ChatPanel(
              initialPrompt: a is Map ? a['prompt'] as String? : null)),
    );
  }
}

class ChatPanel extends StatefulWidget {
  const ChatPanel({
    super.key,
    this.initialPrompt,
    this.compact = false,
    this.onActivate,
    this.collapsedChild,
    this.header,
  });
  final String? initialPrompt;

  /// Mode ringkas (Beranda): area atas menampilkan [collapsedChild], chat hanya input.
  final bool compact;

  /// Dipanggil saat pengguna mulai berinteraksi (fokus input / kirim).
  final VoidCallback? onActivate;

  /// Konten saat [compact] (mis. dashboard Beranda).
  final Widget? collapsedChild;

  /// Ditampilkan di atas daftar pesan saat mode chat (mis. strip saldo).
  final Widget? header;
  @override
  State<ChatPanel> createState() => _ChatPanelState();
}

class _ChatPanelState extends State<ChatPanel> {
  static const _dashKey = ValueKey('chat-panel-collapsed');
  static const _roomKey = ValueKey('chat-panel-room');
  final _scroll = ScrollController();
  final _input = TextEditingController();
  final _focus = FocusNode();
  late final ChatController _chat;
  final _workers = <Worker>[];

  @override
  void initState() {
    super.initState();
    _chat = ensureChat();
    _workers.addAll([
      ever(_chat.messages, (_) {
        // Pesan lama disisipkan di atas: jangan loncat ke bawah.
        if (_chat.prepending) return;
        _toBottom();
      }),
      // Gelembung "berpikir" muncul setelah pesan pengguna tersimpan →
      // gulir lagi agar tidak tertutup.
      ever<bool>(_chat.sending, (v) {
        if (v) _toBottom();
      }),
      // Langkah baru menambah tinggi gelembung; ikuti hanya bila pengguna
      // memang sedang di bawah (tidak menarik paksa saat membaca riwayat).
      ever(_chat.steps, (_) => _toBottom(onlyIfNearBottom: true)),
    ]);
    _scroll.addListener(_maybeLoadOlder);
    _focus.addListener(() {
      if (_focus.hasFocus) widget.onActivate?.call();
      if (mounted) setState(() {});
    });
    if (widget.initialPrompt != null) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _chat.send(widget.initialPrompt!));
    }
  }

  /// Pilih sumber foto struk, lalu serahkan ke controller.
  Future<void> _scanReceipt() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final src = await showAppSheet<ReceiptSource>(const _ReceiptSourceSheet());
    if (src != null) {
      await _chat.scanReceipt(src, onPicked: widget.onActivate);
    }
  }

  /// Dekat batas atas → muat halaman lebih lama, lalu pertahankan posisi
  /// baca (offset digeser sebesar tinggi yang ditambahkan di atas).
  Future<void> _maybeLoadOlder() async {
    if (!_canScroll || !_chat.hasOlder.value || _chat.prepending) return;
    final pos = _scroll.position;
    if (pos.pixels > 240) return;
    final oldMax = pos.maxScrollExtent;
    final oldPixels = pos.pixels;
    await _chat.loadOlder();
    if (!_chat.prepending) return;
    void restore() {
      if (!mounted || !_canScroll) return;
      final p = _scroll.position;
      p.jumpTo(oldPixels + (p.maxScrollExtent - oldMax));
    }

    // Dua frame: tinggi item baru baru diketahui setelah dibangun.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      restore();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        restore();
        _chat.prepending = false;
      });
    });
  }

  /// Saat transisi, daftar pesan lama & baru bisa sebentar menempel ke
  /// controller yang sama; hanya gulir bila tepat satu yang terpasang.
  bool get _canScroll => _scroll.positions.length == 1;

  void _toBottom({bool animate = true, bool onlyIfNearBottom = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !_canScroll) return;
      final pos = _scroll.position;
      if (onlyIfNearBottom && pos.maxScrollExtent - pos.pixels > 160) return;
      if (animate) {
        await _scroll.animateTo(pos.maxScrollExtent,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic);
      } else {
        _scroll.jumpTo(pos.maxScrollExtent);
      }
      // ListView.builder baru tahu tinggi item terakhir setelah item itu
      // dibangun; bila batas bawah bertambah selama animasi, susul.
      if (!mounted || !_canScroll) return;
      final p = _scroll.position;
      if (p.maxScrollExtent - p.pixels > 1) p.jumpTo(p.maxScrollExtent);
    });
  }

  @override
  void dispose() {
    for (final w in _workers) {
      w.dispose();
    }
    _scroll.dispose();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _submit() {
    final t = _input.text;
    if (t.trim().isEmpty) return;
    _input.clear();
    widget.onActivate?.call();
    _chat.send(t);
  }

  @override
  void didUpdateWidget(ChatPanel old) {
    super.didUpdateWidget(old);
    if (old.compact && !widget.compact) _toBottom(animate: false);
  }

  Widget _messages(AppColors c) => Obx(() => ListView.builder(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        itemCount: _chat.messages.length + (_chat.sending.value ? 1 : 0),
        itemBuilder: (_, i) {
          if (i >= _chat.messages.length) {
            return Align(
              alignment: Alignment.centerLeft,
              child: ThinkingBubble(chat: _chat, onStop: _chat.stop),
            );
          }
          final m = _chat.messages[i];
          final isUser = m.role == 'user';
          final fg = isUser
              ? (Theme.of(context).brightness == Brightness.dark
                  ? const Color(0xFF0B0F14)
                  : Colors.white)
              : (m.error ? c.warning : c.textPrimary);
          return Column(
              crossAxisAlignment:
                  isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
              children: [
                Builder(builder: (bctx) {
                  final bubble = _bubble(
                      c,
                      Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (m.replyTo != null)
                              _QuoteBox(text: m.replyTo!, color: fg),
                            Text(m.text, style: TextStyle(color: fg)),
                          ]),
                      isUser);
                  return GestureDetector(
                    onLongPress: () => _showMessageActions(m, bctx, bubble),
                    // Desktop: klik kanan membuka menu yang sama.
                    onSecondaryTap: () => _showMessageActions(m, bctx, bubble),
                    child: bubble,
                  );
                }),
                for (final d in m.drafts) DraftCard(d, _chat),
                if (m.drafts.length > 1)
                  Obx(() {
                    final pending = m.drafts
                        .where((d) => d.state.value == 'pending')
                        .length;
                    if (pending < 2) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: FilledButton.tonalIcon(
                        onPressed: _chat.sending.value
                            ? null
                            : () => _chat.confirmAll(m.drafts),
                        icon: const Icon(Icons.done_all_rounded, size: 18),
                        label: Text('Konfirmasi semua ($pending)'),
                        style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 42),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12))),
                      ),
                    );
                  }),
                if (m.retryText != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Wrap(spacing: 4, runSpacing: 0, children: [
                      TextButton.icon(
                          onPressed: _chat.sending.value
                              ? null
                              : () => _chat.retry(m.retryText!),
                          icon: const Icon(Icons.refresh),
                          label: const Text('Coba lagi')),
                      if (m.suggestModel)
                        TextButton.icon(
                            onPressed: _chat.sending.value
                                ? null
                                : () => showModelSheet(_chat),
                            icon: const Icon(Icons.tune_rounded),
                            label: const Text('Ganti model')),
                      if (_chat.canRecordLocally(m.retryText!))
                        TextButton.icon(
                            onPressed: _chat.sending.value
                                ? null
                                : () => _chat.recordLocally(m.retryText!),
                            icon: const Icon(Icons.offline_bolt_outlined),
                            label: const Text('Catat lokal')),
                    ]),
                  ),
              ]);
        },
      ));

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final showCollapsed = widget.compact && widget.collapsedChild != null;
    final body = showCollapsed
        ? KeyedSubtree(key: _dashKey, child: widget.collapsedChild!)
        : KeyedSubtree(
            key: _roomKey,
            child: Column(children: [
              if (widget.header != null) widget.header!,
              Expanded(child: _messages(c)),
            ]),
          );
    return ColoredBox(
      color: c.bg,
      child: Column(children: [
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 340),
            reverseDuration: const Duration(milliseconds: 220),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            layoutBuilder: (current, previous) => Stack(
              fit: StackFit.expand,
              children: [...previous, if (current != null) current],
            ),
            transitionBuilder: (child, anim) {
              final room = child.key == _roomKey;
              return FadeTransition(
                opacity: anim,
                child: SlideTransition(
                  position: Tween(
                          begin: Offset(0, room ? .08 : -.04), end: Offset.zero)
                      .animate(anim),
                  child: room
                      ? ScaleTransition(
                          scale: Tween(begin: .98, end: 1.0).animate(anim),
                          alignment: Alignment.bottomCenter,
                          child: child)
                      : child,
                ),
              );
            },
            child: body,
          ),
        ),
        // Composer selalu di posisi yang sama → teks & fokus keyboard tidak hilang.
        _composer(c),
      ]),
    );
  }

  Widget _composer(AppColors c) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    const noBorder = InputBorder.none;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.fromLTRB(16, 4, 6, 6),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
              color:
                  _focus.hasFocus ? c.accent.withValues(alpha: .6) : c.border,
              width: _focus.hasFocus ? 1.4 : 1),
          boxShadow: [
            BoxShadow(
                color: Colors.black.withValues(alpha: dark ? .25 : .06),
                blurRadius: 16,
                offset: const Offset(0, 4)),
          ],
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          // Pesan yang sedang dibalas.
          Obx(() {
            final r = _chat.replyTo.value;
            if (r == null) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(top: 8, right: 6),
              child: Row(children: [
                Icon(Icons.reply_rounded, size: 16, color: c.accent),
                const SizedBox(width: 6),
                Expanded(
                  child: _QuoteBox(
                      text: r.text,
                      color: c.textSecondary,
                      onClose: _chat.cancelReply),
                ),
              ]),
            );
          }),
          TextField(
            controller: _input,
            focusNode: _focus,
            maxLength: 500,
            minLines: 1,
            maxLines: 5,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _submit(),
            style: TextStyle(color: c.textPrimary, fontSize: 15, height: 1.35),
            decoration: InputDecoration(
              hintText: 'Tanya atau catat… (mis. makan 15k)',
              hintStyle: TextStyle(color: c.textMuted, fontSize: 15),
              counterText: '',
              filled: false,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              border: noBorder,
              enabledBorder: noBorder,
              focusedBorder: noBorder,
              disabledBorder: noBorder,
            ),
          ),
          Row(children: [
            Flexible(child: ModelChip(chat: _chat)),
            // Scan struk hanya tampil bila AI aktif (ada API key) & di HP.
            if (_chat.scanner.available)
              Obx(() => _chat.aiReady.value
                  ? IconButton(
                      tooltip: 'Scan struk',
                      visualDensity: VisualDensity.compact,
                      iconSize: 20,
                      onPressed:
                          _chat.sending.value ? null : () => _scanReceipt(),
                      icon: Icon(Icons.document_scanner_outlined,
                          color: c.textMuted),
                    )
                  : const SizedBox.shrink()),
            Obx(() => IconButton(
                  tooltip: 'Pengaturan chat',
                  visualDensity: VisualDensity.compact,
                  iconSize: 20,
                  onPressed: _chat.sending.value
                      ? null
                      : () => showChatSettings(_chat),
                  icon: Icon(Icons.tune_rounded, color: c.textMuted),
                )),
            const Spacer(),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _input,
              builder: (_, v, __) => Obx(() {
                final active = _chat.sending.value;
                final canSend = v.text.trim().isNotEmpty;
                final enabled = active || canSend;
                return AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: enabled ? c.accent : c.surfaceAlt,
                  ),
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    iconSize: 20,
                    tooltip: active ? 'Hentikan respons' : 'Kirim',
                    onPressed: active ? _chat.stop : (canSend ? _submit : null),
                    icon: Icon(
                        active
                            ? Icons.stop_rounded
                            : Icons.arrow_upward_rounded,
                        color: enabled
                            ? (dark ? const Color(0xFF0B0F14) : Colors.white)
                            : c.textMuted),
                  ),
                );
              }),
            ),
          ]),
        ]),
      ),
    );
  }

  /// Menu tekan lama pada gelembung chat.
  /// [anchor] = context gelembung (untuk posisi), [bubble] = salinannya
  /// yang "terangkat" di atas latar blur.
  Future<void> _showMessageActions(
      ChatMessage m, BuildContext anchor, Widget bubble) async {
    final box = anchor.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    HapticFeedback.mediumImpact();
    FocusManager.instance.primaryFocus?.unfocus();
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final isUser = m.role == 'user';
    final action = await Navigator.of(context).push<String>(PageRouteBuilder(
      opaque: false,
      barrierDismissible: true,
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 160),
      reverseTransitionDuration: const Duration(milliseconds: 120),
      pageBuilder: (_, anim, __) => _BubbleMenuOverlay(
        anim: anim,
        rect: rect,
        bubble: bubble,
        alignRight: isUser,
        actions: [
          const _BubbleAction('copy', Icons.copy_rounded, 'Salin'),
          const _BubbleAction('reply', Icons.reply_rounded, 'Balas'),
          if (isUser)
            const _BubbleAction('resend', Icons.refresh_rounded, 'Kirim ulang'),
          if (isUser)
            const _BubbleAction('edit', Icons.edit_outlined, 'Edit & kirim'),
          if (!isUser && m.drafts.isEmpty)
            const _BubbleAction(
                'ask', Icons.help_outline_rounded, 'Jelaskan lebih rinci'),
          const _BubbleAction('delete', Icons.delete_outline_rounded, 'Hapus',
              danger: true),
        ],
      ),
    ));
    if (!mounted || action == null) return;
    switch (action) {
      case 'copy':
        await Clipboard.setData(ClipboardData(text: m.text));
        AppToast.info('Teks disalin');
      case 'reply':
        _chat.startReply(m);
        _focus.requestFocus();
      case 'resend':
        widget.onActivate?.call();
        _chat.send(m.text);
      case 'edit':
        _input.text = m.text;
        _input.selection = TextSelection.collapsed(offset: m.text.length);
        _focus.requestFocus();
      case 'ask':
        _chat.startReply(m);
        _chat.send('Jelaskan lebih rinci');
      case 'delete':
        await _chat.deleteMessage(m);
    }
  }

  Widget _bubble(AppColors c, Widget child, bool user) => Align(
        alignment: user ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          constraints:
              BoxConstraints(maxWidth: MediaQuery.of(context).size.width * .8),
          decoration: BoxDecoration(
              color: user ? c.accent : c.surface,
              border: user ? null : Border.all(color: c.border),
              borderRadius: BorderRadius.circular(16)),
          child: child,
        ),
      );
}

class _BubbleAction {
  const _BubbleAction(this.id, this.icon, this.label, {this.danger = false});
  final String id;
  final IconData icon;
  final String label;
  final bool danger;
}

/// Menu tekan lama ala WhatsApp: latar blur, gelembung "terangkat" di
/// posisinya, menu mengambang tepat di bawah/atasnya. Route transparan
/// ringan (tanpa bottom sheet) agar terasa instan.
class _BubbleMenuOverlay extends StatelessWidget {
  const _BubbleMenuOverlay({
    required this.anim,
    required this.rect,
    required this.bubble,
    required this.alignRight,
    required this.actions,
  });
  final Animation<double> anim;
  final Rect rect;
  final Widget bubble;
  final bool alignRight;
  final List<_BubbleAction> actions;

  static const _itemH = 46.0, _menuW = 220.0, _gap = 8.0;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final mq = MediaQuery.of(context);
    final size = mq.size;
    final top = mq.padding.top + 8,
        bottom = size.height - mq.padding.bottom - 8;
    final menuH = actions.length * _itemH + (actions.length - 1) + 8;

    // Bawah gelembung bila muat; selain itu di atas; gelembung sangat
    // panjang → menu menempel di bawah layar (menutupi sebagian gelembung).
    final double menuTop;
    final bool below;
    if (rect.bottom + _gap + menuH <= bottom) {
      menuTop = rect.bottom + _gap;
      below = true;
    } else if (rect.top - _gap - menuH >= top) {
      menuTop = rect.top - _gap - menuH;
      below = false;
    } else {
      menuTop = bottom - menuH;
      below = true;
    }
    final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
    final origin = Alignment(alignRight ? 1 : -1, below ? -1 : 1);

    return Material(
      type: MaterialType.transparency,
      child: Stack(children: [
        // Latar blur; ketuk di mana saja untuk menutup.
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(context).pop(),
            child: FadeTransition(
              opacity: curved,
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 6, sigmaY: 6),
                child: ColoredBox(color: Colors.black.withValues(alpha: .22)),
              ),
            ),
          ),
        ),
        // Gelembung terangkat di posisi aslinya.
        Positioned.fromRect(
          rect: rect,
          child: IgnorePointer(
            child: ScaleTransition(
              scale: Tween(begin: 1.0, end: 1.03).animate(curved),
              alignment:
                  alignRight ? Alignment.centerRight : Alignment.centerLeft,
              child: bubble,
            ),
          ),
        ),
        // Menu mengambang.
        Positioned(
          top: menuTop,
          left: alignRight ? null : 16,
          right: alignRight ? 16 : null,
          width: _menuW,
          child: FadeTransition(
            opacity: curved,
            child: ScaleTransition(
              scale: Tween(begin: .85, end: 1.0).animate(curved),
              alignment: origin,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 4),
                decoration: BoxDecoration(
                  color: c.bg,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [
                    BoxShadow(
                        color: Colors.black.withValues(alpha: .18),
                        blurRadius: 24,
                        offset: const Offset(0, 8)),
                  ],
                ),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  for (var i = 0; i < actions.length; i++) ...[
                    if (i > 0)
                      Divider(
                          height: 1, thickness: 1, indent: 48, color: c.border),
                    InkWell(
                      onTap: () => Navigator.of(context).pop(actions[i].id),
                      child: SizedBox(
                        height: _itemH,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: Row(children: [
                            Icon(actions[i].icon,
                                size: 20,
                                color: actions[i].danger
                                    ? c.danger
                                    : c.textSecondary),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Text(actions[i].label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w500,
                                      color: actions[i].danger
                                          ? c.danger
                                          : c.textPrimary)),
                            ),
                          ]),
                        ),
                      ),
                    ),
                  ],
                ]),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

/// Kutipan pesan yang dibalas (di dalam gelembung atau di atas input).
class _QuoteBox extends StatelessWidget {
  const _QuoteBox({required this.text, required this.color, this.onClose});
  final String text;
  final Color color;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(10),
        border: Border(
            left: BorderSide(color: color.withValues(alpha: .6), width: 3)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Flexible(
          child: Text(text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 12.5, color: color.withValues(alpha: .85))),
        ),
        if (onClose != null)
          InkWell(
            onTap: onClose,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(Icons.close_rounded,
                  size: 16, color: color.withValues(alpha: .7)),
            ),
          ),
      ]),
    );
  }
}

/// Ubah id model jadi label rapi: gemini-3-flash-preview → Gemini 3 Flash Preview.
String prettyModel(String id) => id
    .split('-')
    .where((p) => p.isNotEmpty)
    .map((p) => p[0].toUpperCase() + p.substring(1))
    .join(' ');

class _ReceiptSourceSheet extends StatelessWidget {
  const _ReceiptSourceSheet();
  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text('Scan struk belanja',
              style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: c.textPrimary)),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
              'Teks dibaca di perangkat, lalu hanya teksnya yang dikirim ke AI untuk dirapikan. Foto tidak disimpan.',
              style: TextStyle(fontSize: 12.5, color: c.textMuted)),
        ),
      ),
      Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: c.border),
        ),
        child: Column(children: [
          SettingsTile(
            icon: Icons.photo_camera_outlined,
            tint: const Color(0xFF0EA5E9),
            title: 'Ambil foto',
            subtitle: 'Foto struk dengan kamera',
            onTap: () => Get.back(result: ReceiptSource.camera),
          ),
          Divider(height: 1, thickness: 1, indent: 60, color: c.border),
          SettingsTile(
            icon: Icons.photo_library_outlined,
            tint: const Color(0xFF8B5CF6),
            title: 'Pilih dari galeri',
            subtitle: 'Foto struk yang sudah ada',
            onTap: () => Get.back(result: ReceiptSource.gallery),
          ),
        ]),
      ),
      const SizedBox(height: 8),
    ]);
  }
}

/// Pengaturan cepat dari ruang chat: parser lokal, API key & tes koneksi.
Future<void> showChatSettings(ChatController chat) =>
    showAppSheet<void>(_ChatSettingsSheet(chat));

class _ChatSettingsSheet extends StatefulWidget {
  const _ChatSettingsSheet(this.chat);
  final ChatController chat;
  @override
  State<_ChatSettingsSheet> createState() => _ChatSettingsSheetState();
}

class _ChatSettingsSheetState extends State<_ChatSettingsSheet> {
  bool? _hasKey;

  @override
  void initState() {
    super.initState();
    widget.chat.loadLocalFirst();
    _loadKey();
  }

  Future<void> _loadKey() async {
    final chat = widget.chat;
    final p = chat.provider.value;
    final k = (await AiConfig.key(p.id)) ?? '';
    final ok =
        k.isNotEmpty || (p.isCustom && chat.customBaseUrl.value.isNotEmpty);
    if (mounted) setState(() => _hasKey = ok);
  }

  Future<void> _editKey() async {
    // Dialog yang sama dengan Pengaturan: pilih penyedia, isi key, Tes koneksi.
    await Get.dialog<bool>(const ApiKeyDialog(), barrierDismissible: false);
    await _loadKey();
    await widget.chat.refreshAiReady();
    // Daftar model bergantung pada penyedia/key → muat ulang bila perlu.
    await widget.chat.loadModels(force: true);
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final chat = widget.chat;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text('Pengaturan chat',
              style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: c.textPrimary)),
        ),
      ),
      Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: c.border),
        ),
        child: Column(children: [
          Obx(() => SettingsTile(
                icon: Icons.offline_bolt_outlined,
                tint: const Color(0xFF10B981),
                title: 'Parser lokal dulu',
                subtitle: chat.localFirst.value
                    ? 'Kalimat sederhana dicatat tanpa AI (label "Lokal")'
                    : 'Mati: semua pesan dipahami AI',
                trailing: Switch.adaptive(
                    value: chat.localFirst.value,
                    onChanged: chat.setLocalFirst),
                onTap: () => chat.setLocalFirst(!chat.localFirst.value),
              )),
          Divider(height: 1, thickness: 1, indent: 60, color: c.border),
          Obx(() => SettingsTile(
                icon: Icons.key_rounded,
                tint: const Color(0xFFF59E0B),
                title: 'API key & tes koneksi',
                subtitle: '${chat.provider.value.name} · '
                    '${_hasKey == null ? '…' : (_hasKey! ? 'tersimpan aman' : 'belum diatur')}',
                onTap: _editKey,
              )),
        ]),
      ),
      const SizedBox(height: 8),
    ]);
  }
}

class ModelChip extends StatelessWidget {
  const ModelChip({super.key, required this.chat});
  final ChatController chat;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Obx(() => Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: chat.sending.value ? null : () => showModelSheet(chat),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: c.surfaceAlt,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.auto_awesome, size: 14, color: c.accent),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(prettyModel(chat.aiModel.value),
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: c.textSecondary)),
                ),
                Icon(Icons.keyboard_arrow_down_rounded,
                    size: 18, color: c.textMuted),
              ]),
            ),
          ),
        ));
  }
}

Future<void> showModelSheet(ChatController chat) {
  chat.loadModels();
  return Get.bottomSheet(
    Builder(builder: (context) {
      final c = AppColors.of(context);
      return SheetWidth(
          child: Container(
        constraints:
            BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .6),
        decoration: BoxDecoration(
          color: c.bg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          top: false,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const SizedBox(height: 10),
            Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                    color: c.border, borderRadius: BorderRadius.circular(2))),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
              child: Row(children: [
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Pilih model AI',
                            style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: c.textPrimary)),
                        Obx(() => Text(
                            '${chat.provider.value.name} · ganti penyedia di Pengaturan',
                            style:
                                TextStyle(fontSize: 12, color: c.textMuted))),
                      ]),
                ),
                Obx(() => IconButton(
                      tooltip: 'Muat ulang',
                      onPressed: chat.modelsLoading.value
                          ? null
                          : () => chat.loadModels(force: true),
                      icon: const Icon(Icons.refresh_rounded),
                    )),
              ]),
            ),
            Flexible(
              child: Obx(() {
                if (chat.modelsLoading.value && chat.models.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                final err = chat.modelsError.value;
                if (chat.models.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                    child: Text(err ?? 'Belum ada model.',
                        style: TextStyle(color: c.textMuted)),
                  );
                }
                final selected = chat.aiModel.value;
                return ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(bottom: 12),
                  children: [
                    for (final m in chat.models)
                      ListTile(
                        leading: Icon(Icons.auto_awesome,
                            color: m == selected ? c.accent : c.textMuted),
                        title: Text(prettyModel(m),
                            style: TextStyle(
                                fontWeight: m == selected
                                    ? FontWeight.w700
                                    : FontWeight.w500)),
                        subtitle: Text(m,
                            style: TextStyle(fontSize: 12, color: c.textMuted)),
                        trailing: m == selected
                            ? Icon(Icons.check_circle_rounded, color: c.accent)
                            : null,
                        onTap: () async {
                          await chat.setModel(m);
                          Get.back();
                        },
                      ),
                  ],
                );
              }),
            ),
          ]),
        ),
      ));
    }),
    isScrollControlled: true,
  );
}

/// Ubah satu item struk: label & nilai. Total kartu mengikuti jumlah item.
Future<void> showReceiptItemEditor(ChatController chat, DraftTx d, int index) =>
    Get.dialog<void>(_ReceiptItemEditor(chat, d, index));

class _ReceiptItemEditor extends StatefulWidget {
  const _ReceiptItemEditor(this.chat, this.d, this.index);
  final ChatController chat;
  final DraftTx d;
  final int index;
  @override
  State<_ReceiptItemEditor> createState() => _ReceiptItemEditorState();
}

class _ReceiptItemEditorState extends State<_ReceiptItemEditor> {
  late final ReceiptItem _item = widget.d.items![widget.index];
  late final _name = TextEditingController(text: _item.name);
  late final _amount =
      TextEditingController(text: Money.fmt(_item.amount.abs(), symbol: false));
  late final bool _discount = _item.amount < 0;

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    super.dispose();
  }

  void _save() {
    final v = Money.parseDigits(_amount.text);
    if (v == null || v == 0) {
      AppToast.error('Isi nominal item.');
      return;
    }
    final ok = widget.chat.editReceiptItem(widget.d, widget.index,
        name: _name.text, amount: _discount ? -v : v);
    if (ok) Get.back<void>();
  }

  @override
  Widget build(BuildContext context) {
    final canDelete = (widget.d.items?.length ?? 0) > 1;
    return AlertDialog(
      title: Text(_discount ? 'Ubah potongan' : 'Ubah item'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(
          controller: _name,
          autofocus: true,
          maxLength: 60,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Nama item'),
        ),
        const SizedBox(height: 4),
        TextField(
          controller: _amount,
          keyboardType: TextInputType.number,
          inputFormatters: [ThousandsFormatter()],
          decoration: InputDecoration(
              labelText: _discount ? 'Potongan (Rp)' : 'Harga (Rp)',
              prefixText: _discount ? '-Rp ' : 'Rp '),
          onSubmitted: (_) => _save(),
        ),
      ]),
      actions: [
        if (canDelete)
          TextButton(
            onPressed: () {
              if (widget.chat.removeReceiptItem(widget.d, widget.index)) {
                Get.back<void>();
              }
            },
            child: const Text('Hapus'),
          ),
        TextButton(
            onPressed: () => Get.back<void>(), child: const Text('Batal')),
        FilledButton(onPressed: _save, child: const Text('Simpan')),
      ],
    );
  }
}

class DraftCard extends StatelessWidget {
  const DraftCard(this.d, this.chat, {super.key});
  final DraftTx d;
  final ChatController chat;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final core = chat.core;
    final cat = core.categoryById(d.categoryId);
    return Obx(() {
      core.tick.value;
      final st = d.state.value;
      Map<String, int> parts = {};
      final isExpense = d.kind == 'expense' && d.action != 'delete';
      final target = isExpense ? chat.expenseTarget(d) : null;
      final pocket = core.pocketOf(target?.pocket);
      if (st == 'saved' && isExpense && d.legs != null) {
        // Sudah tersimpan: tampilkan rincian aktual, bukan hitung ulang.
        parts = d.legs!;
      } else if (d.action == 'create' && isExpense && pocket != null) {
        final r = allocate(
            amount: d.amount,
            single: target!.single != null,
            targetWallet: target.single,
            balances: {
              for (final p in core.pockets) p.code: p.balance,
              'savings': core.savings.value,
              'main': core.main.value
            },
            order: pocket.plan.fundingOrder,
            allowMainOverdraft: pocket.plan.allowMainOverdraft,
            savingsAbsorbs: core.savingsMinus.value && target.single == null);
        parts = r.isShortage
            ? {}
            : {for (final l in r.legs) l.walletCode: l.amount};
      }
      // Ganti jatah langsung dari kartu (bila >1 jatah & masih draft).
      Future<void> changePocket() async {
        final r = await showChoiceSheet<String>(
          title: 'Bebankan ke jatah',
          selected: pocket?.code ?? '',
          options: [
            for (final p in core.pockets)
              ChoiceOption(p.code, p.name, 'Sisa ${Money.fmt(p.balance)}'),
          ],
        );
        if (r != null) {
          d.pocket = r;
          d.state.refresh();
          chat.persistDraft(d);
        }
      }

      final dark = Theme.of(context).brightness == Brightness.dark;
      final danger = d.action == 'delete';
      final title = danger
          ? 'Batalkan transaksi'
          : (d.action == 'edit'
              ? 'Ubah ${d.kind == 'income' ? 'pemasukan' : (d.kind == 'transfer' ? 'transfer' : 'pengeluaran')}'
              : (d.kind == 'expense'
                  ? 'Pengeluaran'
                  : (d.kind == 'income' ? 'Pemasukan' : 'Transfer')));
      final IconData icon;
      final Color tint;
      if (danger) {
        icon = Icons.undo_rounded;
        tint = c.danger;
      } else if (d.kind == 'transfer') {
        icon = Icons.swap_horiz_rounded;
        tint = WalletMeta.main.color;
      } else if (d.kind == 'income') {
        icon = Icons.south_west_rounded;
        tint = c.success;
      } else if (cat != null) {
        icon = iconFor(cat['icon'] as String);
        tint = Color(cat['color'] as int);
      } else {
        icon = Icons.receipt_long_rounded;
        tint = c.accent;
      }
      final meta = [
        if (d.kind == 'transfer' && !danger)
          '${WalletMeta.of(d.from!).name} → ${WalletMeta.of(d.to!).name}'
        else if (cat != null)
          cat['name'] as String,
        fmtShort(d.date),
      ].join(' · ');
      final done = st != 'pending' && st != 'saving';

      // Tombol sekunder ringkas: teks satu baris, tidak pernah terlipat.
      Widget ghost(String label, VoidCallback onTap) => TextButton(
            onPressed: st == 'saving' ? null : onTap,
            style: TextButton.styleFrom(
              foregroundColor: c.textSecondary,
              minimumSize: const Size(0, 42),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
            child: Text(label,
                maxLines: 1,
                softWrap: false,
                style:
                    const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          );

      return AnimatedOpacity(
        duration: const Duration(milliseconds: 200),
        opacity: done && st != 'saved' ? .6 : 1,
        child: Container(
          margin: const EdgeInsets.only(bottom: 8, top: 4),
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
          constraints: const BoxConstraints(maxWidth: 420),
          decoration: BoxDecoration(
              color: c.surface,
              border: Border.all(
                  color: st == 'saved'
                      ? c.success.withValues(alpha: .5)
                      : c.border),
              borderRadius: BorderRadius.circular(20)),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // ── Header: ikon, jenis, penanda AI ──
            Row(children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                    color: tint.withValues(alpha: .14),
                    borderRadius: BorderRadius.circular(10)),
                child: Icon(icon, size: 18, color: tint),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: c.textSecondary)),
              ),
              _SourceBadge(local: d.source == 'local'),
            ]),
            const SizedBox(height: 10),

            // ── Nominal & keterangan ──
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: MoneyText(d.amount,
                  style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.5,
                      color: danger ? c.danger : c.textPrimary)),
            ),
            const SizedBox(height: 2),
            Text(meta,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: c.textMuted, fontSize: 13)),
            if (d.note.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(d.note,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: c.textSecondary, fontSize: 13)),
              ),
            if (pocket != null && core.pockets.length > 1)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Material(
                  color: pocket.meta.color.withValues(alpha: .10),
                  borderRadius: BorderRadius.circular(16),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: st == 'pending' ? changePocket : null,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 5, 6, 5),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(pocket.meta.icon,
                            size: 14, color: pocket.meta.color),
                        const SizedBox(width: 6),
                        Text(pocket.name,
                            style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: c.textPrimary)),
                        if (st == 'pending')
                          Icon(Icons.keyboard_arrow_down_rounded,
                              size: 18, color: c.textMuted)
                        else
                          const SizedBox(width: 4),
                      ]),
                    ),
                  ),
                ),
              ),
            if (d.items != null && d.items!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  border: Border.all(color: c.border),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Material(
                  color: Colors.transparent,
                  child: Column(children: [
                    if (st == 'pending')
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text('Rincian item · ketuk untuk ubah',
                              style: TextStyle(
                                  fontSize: 11.5, color: c.textMuted)),
                        ),
                      ),
                    for (var i = 0; i < d.items!.length; i++)
                      InkWell(
                        key: ValueKey('item-$i'),
                        onTap: st == 'pending'
                            ? () => showReceiptItemEditor(chat, d, i)
                            : null,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 9),
                          child: Row(children: [
                            Expanded(
                              child: Text(d.items![i].name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 13.5, color: c.textPrimary)),
                            ),
                            const SizedBox(width: 8),
                            Text(Money.fmt(d.items![i].amount),
                                style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    color: d.items![i].amount < 0
                                        ? c.success
                                        : c.textPrimary)),
                            if (st == 'pending') ...[
                              const SizedBox(width: 6),
                              Icon(Icons.edit_outlined,
                                  size: 15, color: c.textMuted),
                            ],
                          ]),
                        ),
                      ),
                  ]),
                ),
              ),
            ],
            if (d.needsReview && !done)
              Container(
                margin: const EdgeInsets.only(top: 6, bottom: 4),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: c.warning.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.warning_amber_rounded,
                          size: 18, color: c.warning),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                            'Periksa nominal: angka struk meragukan. OCR bisa salah baca (mis. angka 0 bergaris terbaca 8). Bandingkan dengan struk, lalu Ubah bila perlu.',
                            style: TextStyle(
                                fontSize: 12.5,
                                height: 1.3,
                                color: c.textPrimary)),
                      ),
                    ]),
              ),
            if (d.action == 'edit')
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('Dana lama dikoreksi ke dompet asal.',
                    style: TextStyle(color: c.textMuted, fontSize: 12.5)),
              ),
            if (parts.isNotEmpty) ...[
              const SizedBox(height: 4),
              AllocationBreakdown(parts),
            ],
            const SizedBox(height: 10),

            // Struk hasil scan: pecah jadi satu pengeluaran per kategori.
            if (!done &&
                d.receiptText != null &&
                !d.receiptSplit &&
                d.action == 'create')
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: st == 'saving' || chat.sending.value
                        ? null
                        : () => chat.splitReceipt(d),
                    icon: const Icon(Icons.call_split_rounded, size: 18),
                    label: const Text('Pecah per kategori'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: c.accent,
                      side: BorderSide(color: c.border),
                      minimumSize: const Size.fromHeight(40),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
              ),

            // ── Aksi / status ──
            if (!done)
              Row(children: [
                ghost('Batal', () => chat.cancel(d)),
                if (d.action == 'create' && d.kind == 'expense')
                  ghost('Ubah', () => chat.edit(d)),
                const SizedBox(width: 6),
                Expanded(
                  child: FilledButton(
                    onPressed: st == 'saving' ? null : () => chat.confirm(d),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(42),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      backgroundColor: danger ? c.danger : c.accent,
                      foregroundColor: danger || !dark
                          ? Colors.white
                          : const Color(0xFF0B0F14),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    child: Text(
                        st == 'saving'
                            ? 'Menyimpan…'
                            : (danger
                                ? 'Hapus & kembalikan'
                                : (d.action == 'edit'
                                    ? 'Simpan perubahan'
                                    : 'Konfirmasi')),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w600)),
                  ),
                ),
              ])
            else
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(children: [
                  Icon(
                      st == 'saved'
                          ? Icons.check_circle_rounded
                          : (st == 'edited'
                              ? Icons.edit_note_rounded
                              : Icons.cancel_outlined),
                      size: 16,
                      color: st == 'saved' ? c.success : c.textMuted),
                  const SizedBox(width: 6),
                  Text(
                      st == 'saved'
                          ? 'Tersimpan'
                          : (st == 'edited'
                              ? 'Dilanjutkan di form'
                              : 'Dibatalkan'),
                      style: TextStyle(
                          fontSize: 13,
                          color: st == 'saved' ? c.success : c.textMuted,
                          fontWeight: FontWeight.w600)),
                ]),
              ),
          ]),
        ),
      );
    });
  }
}

/// Penanda asal draft: dari AI, atau dari parser lokal (tanpa AI) — agar
/// pengguna tahu mana yang perlu dicek lebih teliti.
class _SourceBadge extends StatelessWidget {
  const _SourceBadge({required this.local});
  final bool local;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final color = local ? c.warning : c.accent;
    return Tooltip(
      message: local
          ? 'Dibuat parser lokal di perangkat (tanpa AI). Cek jenis & nominal.'
          : 'Dibuat oleh asisten AI',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
            color: color.withValues(alpha: .12),
            borderRadius: BorderRadius.circular(999)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(local ? Icons.offline_bolt_outlined : Icons.auto_awesome_rounded,
              size: 13, color: color),
          const SizedBox(width: 4),
          Text(local ? 'Lokal' : 'AI',
              style: TextStyle(
                  fontSize: 11.5, fontWeight: FontWeight.w700, color: color)),
        ]),
      ),
    );
  }
}

/// Indikator "sedang berpikir": titik bergelombang + langkah proses nyata
/// (bertanya ke model, menghitung, menyiapkan draft …), jejak langkah yang
/// sudah selesai, serta penghitung waktu dengan opsi berhenti bila lambat.
class ThinkingBubble extends StatefulWidget {
  const ThinkingBubble({super.key, required this.chat, this.onStop});
  final ChatController chat;
  final VoidCallback? onStop;

  @override
  State<ThinkingBubble> createState() => _ThinkingBubbleState();
}

class _ThinkingBubbleState extends State<ThinkingBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1400))
    ..repeat();
  Timer? _clock;
  int _secs = 0;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  void _tick() {
    final since = widget.chat.stepsSince;
    if (!mounted || since == null) return;
    final s = DateTime.now().difference(since).inSeconds;
    if (s != _secs) setState(() => _secs = s);
  }

  @override
  void dispose() {
    _clock?.cancel();
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final still = MediaQuery.of(context).disableAnimations;
    if (still && _anim.isAnimating) _anim.stop();
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      constraints: const BoxConstraints(maxWidth: 320),
      decoration: BoxDecoration(
          color: c.surface,
          border: Border.all(color: c.border),
          borderRadius: BorderRadius.circular(16)),
      child: Obx(() {
        final steps = widget.chat.steps.toList();
        final current = steps.isEmpty ? 'Memproses' : steps.last;
        // Maks. 2 langkah selesai terakhir agar tetap ringkas.
        final done = steps.length <= 1
            ? const <String>[]
            : steps.sublist(math.max(0, steps.length - 3), steps.length - 1);
        return Semantics(
          liveRegion: true,
          label: current,
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final d in done)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.check_circle_rounded,
                          size: 14, color: c.success),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(d,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: c.textMuted)),
                      ),
                    ]),
                  ),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  _Dots(anim: _anim, color: c.accent),
                  const SizedBox(width: 10),
                  Flexible(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 250),
                      transitionBuilder: (child, a) => FadeTransition(
                          opacity: a,
                          child: SlideTransition(
                              position: Tween(
                                      begin: const Offset(0, .4),
                                      end: Offset.zero)
                                  .animate(a),
                              child: child)),
                      child: _Shimmer(
                        key: ValueKey(current),
                        anim: _anim,
                        still: still,
                        base: c.textSecondary,
                        highlight: c.textPrimary,
                        child: Text('$current…',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 13.5, fontWeight: FontWeight.w600)),
                      ),
                    ),
                  ),
                  if (_secs >= 3) ...[
                    const SizedBox(width: 8),
                    Text('${_secs}d',
                        style: TextStyle(
                            fontSize: 11.5,
                            color: c.textMuted,
                            fontFeatures: const [
                              ui.FontFeature.tabularFigures()
                            ])),
                  ],
                ]),
                if (_secs >= 15)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text('Model lambat merespons. ',
                              style:
                                  TextStyle(fontSize: 12, color: c.textMuted)),
                          if (widget.onStop != null)
                            InkWell(
                              onTap: widget.onStop,
                              child: Text('Hentikan',
                                  style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: c.accent)),
                            ),
                        ]),
                  ),
              ]),
        );
      }),
    );
  }
}

/// Tiga titik yang naik-turun bergantian (gelombang).
class _Dots extends StatelessWidget {
  const _Dots({required this.anim, required this.color});
  final Animation<double> anim;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 26,
        height: 14,
        child: AnimatedBuilder(
          animation: anim,
          builder: (_, __) =>
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            for (var i = 0; i < 3; i++)
              Builder(builder: (_) {
                // Tiap titik tertinggal 1/6 siklus; naik di paruh pertama.
                final t = (anim.value - i / 6) % 1.0;
                final lift = t < .5 ? math.sin(t * 2 * math.pi) : 0.0;
                return Transform.translate(
                  offset: Offset(0, -4 * lift),
                  child: Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                        color: color.withValues(alpha: .45 + .55 * lift),
                        shape: BoxShape.circle),
                  ),
                );
              }),
          ]),
        ),
      );
}

/// Kilau yang menyapu teks status (menandakan masih bekerja).
class _Shimmer extends StatelessWidget {
  const _Shimmer(
      {super.key,
      required this.anim,
      required this.still,
      required this.base,
      required this.highlight,
      required this.child});
  final Animation<double> anim;
  final bool still;
  final Color base, highlight;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (still) {
      return DefaultTextStyle.merge(
          style: TextStyle(color: base), child: child);
    }
    return AnimatedBuilder(
      animation: anim,
      child: child,
      builder: (_, child) => ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (r) {
          final x = -2.0 + 4.0 * anim.value; // sapuan kiri → kanan
          return LinearGradient(
            begin: Alignment(x - 1, 0),
            end: Alignment(x + 1, 0),
            colors: [base, highlight, base],
            stops: const [.3, .5, .7],
          ).createShader(r);
        },
        child: child,
      ),
    );
  }
}
