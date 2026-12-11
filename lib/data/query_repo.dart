import 'package:sqflite/sqflite.dart';
import 'package:jatah/data/local_parser.dart';

typedef DbRow = Map<String, Object?>;

class QueryFilter {
  QueryFilter(
      {this.from, this.to, this.q, this.direction, this.types, this.wallet});
  String? from; // yyyy-MM-dd
  String? to;
  String? q;
  String? direction; // in | out | auto | manual
  List<String>? types;
  String? wallet; // code
}

class QueryRepo {
  QueryRepo(this.db);
  final Database db;

  Future<List<DbRow>> categories(
      {String? kind, bool includeArchived = false}) async {
    final w = <String>[];
    final a = <Object?>[];
    if (kind != null) {
      w.add("(kind=? OR kind='both')");
      a.add(kind);
    }
    if (!includeArchived) w.add('archived=0');
    return db.query('categories',
        where: w.isEmpty ? null : w.join(' AND '),
        whereArgs: a,
        orderBy: 'sort');
  }

  (String, List<Object?>) _textWhere(QueryFilter f, {required String dateCol}) {
    final w = <String>[];
    final a = <Object?>[];
    if (f.from != null) {
      w.add('$dateCol >= ?');
      a.add(f.from);
    }
    if (f.to != null) {
      w.add('$dateCol <= ?');
      a.add(f.to);
    }
    final q = f.q?.trim() ?? '';
    if (q.isNotEmpty) {
      final amt = LocalParser.parseAmount(q);
      final like = '%$q%';
      if (amt != null) {
        w.add('(t.note LIKE ? OR c.name LIKE ? OR t.amount = ?)');
        a.addAll([like, like, amt]);
      } else {
        w.add('(t.note LIKE ? OR c.name LIKE ?)');
        a.addAll([like, like]);
      }
    }
    if (f.types != null && f.types!.isNotEmpty) {
      w.add('t.type IN (${List.filled(f.types!.length, '?').join(',')})');
      a.addAll(f.types!);
    }
    return (w.isEmpty ? '' : 'AND ${w.join(' AND ')}', a);
  }

  /// Log per dompet: bagian dompet itu saja (FR-M04-01).
  Future<List<DbRow>> walletEntries(QueryFilter f,
      {int limit = 30, int offset = 0}) async {
    final (tw, ta) = _textWhere(f, dateCol: 'e.local_date');
    var dir = '';
    if (f.direction == 'in' || f.direction == 'out')
      dir = "AND e.direction='${f.direction}'";
    if (f.direction == 'auto') dir = "AND t.source='auto'";
    if (f.direction == 'manual') dir = "AND t.source!='auto'";
    return db.rawQuery(
        'SELECT e.id eid, e.wallet_id, e.role, e.direction, e.amount eamount, e.balance_after, e.local_date, '
        'e.occurred_at, e.seq, t.id tx_id, t.type, t.amount tamount, t.note tnote, t.source, t.status, '
        't.is_correction, c.name cname, c.icon cicon, c.color ccolor '
        'FROM wallet_entries e JOIN transactions t ON t.id=e.tx_id LEFT JOIN categories c ON c.id=t.category_id '
        'WHERE e.wallet_id=? $dir $tw ORDER BY e.occurred_at DESC, e.seq DESC, e.created_at DESC LIMIT ? OFFSET ?',
        [f.wallet, ...ta, limit, offset]);
  }

  Future<DbRow> walletEntrySummary(QueryFilter f) async {
    final (tw, ta) = _textWhere(f, dateCol: 'e.local_date');
    final r = await db.rawQuery(
        "SELECT COUNT(*) n, COALESCE(SUM(CASE WHEN e.direction='in' THEN e.amount END),0) tin, "
        "COALESCE(SUM(CASE WHEN e.direction='out' THEN e.amount END),0) tout "
        'FROM wallet_entries e JOIN transactions t ON t.id=e.tx_id LEFT JOIN categories c ON c.id=t.category_id '
        'WHERE e.wallet_id=? $tw',
        [f.wallet, ...ta]);
    return r.first;
  }

  Future<List<DbRow>> transactions(QueryFilter f,
      {int limit = 30, int offset = 0}) async {
    final (tw, ta) = _textWhere(f, dateCol: 't.local_date');
    final rows = await db.rawQuery(
        'SELECT t.*, c.name cname, c.icon cicon, c.color ccolor FROM transactions t '
        'LEFT JOIN categories c ON c.id=t.category_id WHERE 1=1 $tw '
        'ORDER BY t.occurred_at DESC, t.created_at DESC LIMIT ? OFFSET ?',
        [...ta, limit, offset]);
    final out = <DbRow>[];
    for (final r in rows) {
      final m = DbRow.of(r);
      m['entries'] = await db.query('wallet_entries',
          columns: [
            'wallet_id',
            'amount',
            'direction',
            'role',
            'balance_after'
          ],
          where: 'tx_id=?',
          whereArgs: [r['id']],
          orderBy: 'seq');
      out.add(m);
    }
    return out;
  }

  Future<DbRow> transactionSummary(QueryFilter f) async {
    final (tw, ta) = _textWhere(f, dateCol: 't.local_date');
    final r = await db.rawQuery(
        "SELECT COUNT(*) n, COALESCE(SUM(CASE WHEN t.type='expense' THEN t.amount END),0) tout, "
        "COALESCE(SUM(CASE WHEN t.type='income' THEN t.amount END),0) tin "
        "FROM transactions t LEFT JOIN categories c ON c.id=t.category_id WHERE t.status='posted' $tw",
        ta);
    return r.first;
  }

  Future<DbRow?> txDetail(String id) async {
    final r = await db.rawQuery(
        'SELECT t.*, c.name cname, c.icon cicon, c.color ccolor FROM transactions t '
        'LEFT JOIN categories c ON c.id=t.category_id WHERE t.id=?',
        [id]);
    if (r.isEmpty) return null;
    final m = DbRow.of(r.first);
    m['entries'] = await db.query('wallet_entries',
        where: 'tx_id=?', whereArgs: [id], orderBy: 'seq');
    if (m['period_id'] != null) {
      // wallet_code = jatah yang dibebani transaksi ini.
      final p = await db.rawQuery(
          'SELECT p.key, p.local_start_date, p.local_end_date, b.wallet_code '
          'FROM periods p JOIN budget_plans b ON b.id = p.plan_id WHERE p.id=?',
          [m['period_id']]);
      m['period'] = p.isEmpty ? null : p.first;
    }
    return m;
  }

  // ───────── statistik (FR-M07-01: semua dari DB lokal) ─────────
  Future<Map<String, int>> dailyExpense(String from, String to) async {
    final r = await db.rawQuery(
        "SELECT local_date d, SUM(amount) s FROM transactions WHERE type='expense' AND status='posted' "
        'AND local_date>=? AND local_date<=? GROUP BY local_date',
        [from, to]);
    return {for (final x in r) x['d'] as String: x['s'] as int};
  }

  Future<Set<String>> overflowDays(String from, String to) async {
    final r = await db.rawQuery(
        "SELECT DISTINCT t.local_date d FROM wallet_entries e JOIN transactions t ON t.id=e.tx_id "
        "WHERE t.type='expense' AND t.status='posted' AND e.role LIKE 'overflow%' "
        'AND t.local_date>=? AND t.local_date<=?',
        [from, to]);
    return {for (final x in r) x['d'] as String};
  }

  Future<List<DbRow>> categoryBreakdown(String from, String to) => db.rawQuery(
      "SELECT COALESCE(c.name,'Lain-lain') name, COALESCE(c.color,0xFF94A3B8) color, SUM(t.amount) total "
      'FROM transactions t LEFT JOIN categories c ON c.id=t.category_id '
      "WHERE t.type='expense' AND t.status='posted' AND t.local_date>=? AND t.local_date<=? "
      'GROUP BY t.category_id ORDER BY total DESC',
      [from, to]);

  Future<int> expenseTotal(String from, String to) async =>
      Sqflite.firstIntValue(await db.rawQuery(
          "SELECT COALESCE(SUM(amount),0) FROM transactions WHERE type='expense' AND status='posted' "
          'AND local_date>=? AND local_date<=?',
          [from, to])) ??
      0;

  // ───────── AI chat persistence ─────────
  Future<String> ensureSession() async {
    final r = await db.query('ai_sessions', limit: 1, orderBy: 'created_at');
    if (r.isNotEmpty) return r.first['id'] as String;
    const id = 'default';
    await db.insert('ai_sessions', {
      'id': id,
      'title': 'Asisten Jatah',
      'created_at': DateTime.now().millisecondsSinceEpoch
    });
    return id;
  }

  /// Simpan pesan; mengembalikan id-nya. [payload] = JSON tambahan
  /// (mis. kutipan balasan).
  Future<String> saveMessage(String session, String role, String text,
      {String? payload}) async {
    final id = '${DateTime.now().microsecondsSinceEpoch}$role';
    // Sesi bisa hilang (pulihkan backup / reset menghapus ai_sessions) saat
    // controller chat masih memegang id lama → buat ulang, jangan gagal FK.
    await db.insert(
        'ai_sessions',
        {
          'id': session,
          'title': 'Asisten Jatah',
          'created_at': DateTime.now().millisecondsSinceEpoch
        },
        conflictAlgorithm: ConflictAlgorithm.ignore);
    await db.insert('ai_messages', {
      'id': id,
      'session_id': session,
      'role': role,
      'content': text,
      'payload_json': payload,
      'status': 'ok',
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
    return id;
  }

  Future<void> updatePayload(String id, String? payload) =>
      db.update('ai_messages', {'payload_json': payload},
          where: 'id=?', whereArgs: [id]);

  Future<void> deleteMessage(String id) =>
      db.delete('ai_messages', where: 'id=?', whereArgs: [id]);

  /// [limit] pesan terakhir; [before] (created_at) = halaman yang lebih lama.
  Future<List<DbRow>> lastMessages(String session,
      {int limit = 30, int? before}) async {
    final r = await db.query('ai_messages',
        where:
            before == null ? 'session_id=?' : 'session_id=? AND created_at<?',
        whereArgs: [session, if (before != null) before],
        orderBy: 'created_at DESC',
        limit: limit);
    return r.reversed.toList();
  }

  Future<void> clearChat() async => db.delete('ai_messages');
}
