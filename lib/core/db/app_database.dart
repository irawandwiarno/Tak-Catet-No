import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

class AppDatabase {
  static const schemaVersion = 1;

  static Future<Database> open({String? path}) async {
    final file = path ?? p.join(await getDatabasesPath(), 'jatah.db');
    return openDatabase(
      file,
      version: schemaVersion,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
        try {
          await db.rawQuery('PRAGMA journal_mode = WAL');
        } catch (_) {}
      },
      onCreate: (db, v) async {
        final batch = db.batch();
        for (final s in _ddl) {
          batch.execute(s);
        }
        await batch.commit(noResult: true);
        await _seed(db);
      },
    );
  }

  static const _ddl = <String>[
    '''CREATE TABLE wallets (
      id TEXT PRIMARY KEY, code TEXT NOT NULL UNIQUE, name TEXT NOT NULL, kind TEXT NOT NULL,
      balance INTEGER NOT NULL DEFAULT 0, color INTEGER NOT NULL, icon TEXT NOT NULL,
      sort INTEGER NOT NULL DEFAULT 0, is_system INTEGER NOT NULL DEFAULT 1,
      created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)''',
    '''CREATE TABLE categories (
      id TEXT PRIMARY KEY, name TEXT NOT NULL, icon TEXT NOT NULL, color INTEGER NOT NULL,
      kind TEXT NOT NULL DEFAULT 'expense', sort INTEGER NOT NULL DEFAULT 0,
      is_default INTEGER NOT NULL DEFAULT 0, archived INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)''',
    '''CREATE TABLE budget_plans (
      id TEXT PRIMARY KEY, version INTEGER NOT NULL, type TEXT NOT NULL,
      amount INTEGER NOT NULL CHECK(amount > 0), custom_days INTEGER, anchor_date TEXT NOT NULL,
      anchor_day INTEGER, week_start_day INTEGER DEFAULT 1, day_boundary_hour INTEGER NOT NULL DEFAULT 0,
      rollover_minute INTEGER NOT NULL DEFAULT 0, leftover_policy TEXT NOT NULL DEFAULT 'to_savings',
      overflow_order TEXT NOT NULL DEFAULT 'allowance,savings,main',
      refill_fallback_savings INTEGER NOT NULL DEFAULT 0, allow_main_overdraft INTEGER NOT NULL DEFAULT 0,
      missed_period_policy TEXT NOT NULL DEFAULT 'process_all', count_direct_expense INTEGER NOT NULL DEFAULT 1,
      timezone TEXT NOT NULL, start_at INTEGER NOT NULL, end_at INTEGER,
      is_active INTEGER NOT NULL DEFAULT 1, created_at INTEGER NOT NULL)''',
    '''CREATE TABLE periods (
      id TEXT PRIMARY KEY, plan_id TEXT NOT NULL REFERENCES budget_plans(id), idx INTEGER NOT NULL,
      key TEXT NOT NULL, start_at INTEGER NOT NULL, end_at INTEGER NOT NULL,
      local_start_date TEXT NOT NULL, local_end_date TEXT NOT NULL, budget_amount INTEGER NOT NULL,
      refilled_amount INTEGER NOT NULL DEFAULT 0, topup_amount INTEGER NOT NULL DEFAULT 0,
      spent_total INTEGER NOT NULL DEFAULT 0, spent_from_allowance INTEGER NOT NULL DEFAULT 0,
      covered_from_savings INTEGER NOT NULL DEFAULT 0, covered_from_main INTEGER NOT NULL DEFAULT 0,
      swept_amount INTEGER NOT NULL DEFAULT 0, status TEXT NOT NULL DEFAULT 'open',
      opened_at INTEGER, closed_at INTEGER, UNIQUE(plan_id, key))''',
    '''CREATE TABLE transactions (
      id TEXT PRIMARY KEY, type TEXT NOT NULL, amount INTEGER NOT NULL CHECK(amount > 0),
      category_id TEXT REFERENCES categories(id), note TEXT, source TEXT NOT NULL DEFAULT 'manual',
      funding_mode TEXT NOT NULL DEFAULT 'auto', target_wallet TEXT, occurred_at INTEGER NOT NULL,
      local_date TEXT NOT NULL, period_id TEXT REFERENCES periods(id), status TEXT NOT NULL DEFAULT 'posted',
      reverses_tx_id TEXT REFERENCES transactions(id), is_correction INTEGER NOT NULL DEFAULT 0,
      idempotency_key TEXT UNIQUE, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, deleted_at INTEGER)''',
    '''CREATE TABLE wallet_entries (
      id TEXT PRIMARY KEY, tx_id TEXT NOT NULL REFERENCES transactions(id) ON DELETE CASCADE,
      wallet_id TEXT NOT NULL REFERENCES wallets(id), seq INTEGER NOT NULL DEFAULT 0, role TEXT NOT NULL,
      direction TEXT NOT NULL CHECK(direction IN ('in','out')), amount INTEGER NOT NULL CHECK(amount > 0),
      signed_amount INTEGER NOT NULL, balance_after INTEGER NOT NULL, occurred_at INTEGER NOT NULL,
      local_date TEXT NOT NULL, period_id TEXT, note TEXT, created_at INTEGER NOT NULL)''',
    '''CREATE TABLE ai_sessions (
      id TEXT PRIMARY KEY, title TEXT NOT NULL DEFAULT 'Percakapan baru', created_at INTEGER NOT NULL,
      last_message_at INTEGER, pinned INTEGER NOT NULL DEFAULT 0, archived INTEGER NOT NULL DEFAULT 0)''',
    '''CREATE TABLE ai_messages (
      id TEXT PRIMARY KEY, session_id TEXT NOT NULL REFERENCES ai_sessions(id) ON DELETE CASCADE,
      role TEXT NOT NULL, content TEXT NOT NULL, payload_json TEXT, model TEXT, tokens_in INTEGER,
      tokens_out INTEGER, status TEXT NOT NULL DEFAULT 'ok', related_tx_id TEXT REFERENCES transactions(id),
      created_at INTEGER NOT NULL)''',
    '''CREATE TABLE app_settings (key TEXT PRIMARY KEY, value TEXT NOT NULL, updated_at INTEGER NOT NULL)''',
    '''CREATE TABLE job_log (
      id TEXT PRIMARY KEY, job_type TEXT NOT NULL, ref_key TEXT, status TEXT NOT NULL,
      detail_json TEXT, ran_at INTEGER NOT NULL)''',
    '''CREATE TABLE reminders (
      id TEXT PRIMARY KEY, type TEXT NOT NULL, hour INTEGER NOT NULL, minute INTEGER NOT NULL,
      days_mask INTEGER NOT NULL DEFAULT 127, enabled INTEGER NOT NULL DEFAULT 0, payload TEXT,
      updated_at INTEGER NOT NULL)''',
    'CREATE UNIQUE INDEX idx_one_active_plan ON budget_plans(is_active) WHERE is_active = 1',
    "CREATE UNIQUE INDEX idx_one_open_period ON periods(plan_id) WHERE status = 'open'",
    'CREATE INDEX idx_entries_wallet_date ON wallet_entries(wallet_id, local_date)',
    'CREATE INDEX idx_entries_wallet_time ON wallet_entries(wallet_id, occurred_at DESC)',
    'CREATE INDEX idx_entries_tx ON wallet_entries(tx_id)',
    'CREATE INDEX idx_tx_date ON transactions(local_date)',
    'CREATE INDEX idx_tx_type_date ON transactions(type, local_date)',
    'CREATE INDEX idx_tx_period ON transactions(period_id)',
    'CREATE INDEX idx_tx_status ON transactions(status)',
    'CREATE INDEX idx_periods_plan_status ON periods(plan_id, status)',
    'CREATE INDEX idx_ai_msg_session ON ai_messages(session_id, created_at)',
  ];

  static Future<void> _seed(Database db) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final b = db.batch();
    const wallets = [
      ['main', 'Dompet Utama', 'capital', 0xFF6366F1, 'wallet', 0],
      ['allowance', 'Dompet Jatah', 'budget', 0xFF10B981, 'calendar-check', 1],
      ['savings', 'Dompet Tabungan', 'reserve', 0xFFF59E0B, 'piggy-bank', 2],
    ];
    for (final w in wallets) {
      b.insert('wallets', {
        'id': w[0],
        'code': w[0],
        'name': w[1],
        'kind': w[2],
        'balance': 0,
        'color': w[3],
        'icon': w[4],
        'sort': w[5],
        'is_system': 1,
        'created_at': now,
        'updated_at': now,
      });
    }
    const expense = [
      ['c_food', 'Makan & Minum', 'utensils', 0xFFEF4444],
      ['c_transport', 'Transportasi', 'bus', 0xFF3B82F6],
      ['c_grocery', 'Belanja Harian', 'shopping-cart', 0xFF14B8A6],
      ['c_coffee', 'Kopi & Jajan', 'coffee', 0xFFA16207],
      ['c_phone', 'Pulsa & Internet', 'wifi', 0xFF0EA5E9],
      ['c_health', 'Kesehatan', 'heart-pulse', 0xFFEC4899],
      ['c_home', 'Rumah & Kos', 'home', 0xFF8B5CF6],
      ['c_edu', 'Pendidikan', 'book', 0xFF6366F1],
      ['c_fun', 'Hiburan', 'film', 0xFFF97316],
      ['c_social', 'Sosial & Donasi', 'gift', 0xFF22C55E],
      ['c_loan', 'Cicilan', 'credit-card', 0xFF64748B],
      ['c_other', 'Lain-lain', 'more', 0xFF94A3B8],
    ];
    var i = 0;
    for (final c in expense) {
      b.insert('categories', {
        'id': c[0],
        'name': c[1],
        'icon': c[2],
        'color': c[3],
        'kind': 'expense',
        'sort': i++,
        'is_default': 1,
        'archived': 0,
        'created_at': now,
        'updated_at': now,
      });
    }
    const income = [
      ['ci_salary', 'Gaji', 'salary', 0xFF16A34A],
      ['ci_bonus', 'Bonus', 'star', 0xFF0EA5E9],
      ['ci_gift', 'Hadiah', 'gift', 0xFFEC4899],
      ['ci_sale', 'Penjualan', 'shopping-cart', 0xFFF59E0B],
      ['ci_other', 'Lain-lain', 'more', 0xFF94A3B8],
    ];
    for (final c in income) {
      b.insert('categories', {
        'id': c[0],
        'name': c[1],
        'icon': c[2],
        'color': c[3],
        'kind': 'income',
        'sort': i++,
        'is_default': 1,
        'archived': 0,
        'created_at': now,
        'updated_at': now,
      });
    }
    const settings = {
      'onboarding_done': 'false',
      'theme_mode': 'system',
      'privacy_blur': 'false',
      'ai_enabled': 'true',
      'ai_model': 'gemini-2.5-flash',
      'ai_send_context': 'aggregate_only',
      'last_rollover_at': '0',
      'last_used_category_id': 'c_food',
      'schema_version': '1',
    };
    settings.forEach((k, v) =>
        b.insert('app_settings', {'key': k, 'value': v, 'updated_at': now}));
    await b.commit(noResult: true);
  }
}
