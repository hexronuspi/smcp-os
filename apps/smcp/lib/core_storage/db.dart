import 'package:sqflite_common/sqlite_api.dart';

const _schema = [
  'create table if not exists vault(k text primary key, v blob not null)',
  '''create table if not exists conversations(
    id text primary key, type text not null, title text, updated_at integer not null default 0)''',
  '''create table if not exists contacts(
    user_id text primary key, phone text, display_name text,
    identity_pub blob, signing_pub blob)''',
  '''create table if not exists messages(
    id text primary key, conversation_id text not null, sender text not null,
    body blob not null, nonce blob not null, created_at integer not null,
    state integer not null default 0, kind text not null default 'text', media_path text)''',
  'create index if not exists messages_conv on messages(conversation_id, created_at)',
  'create index if not exists messages_unread on messages(conversation_id, state)',
  '''create table if not exists conversation_members(
    conversation_id text not null, user_id text not null,
    primary key(conversation_id, user_id))''',
  '''create table if not exists telemetry_cache(
    user_id text not null, id integer not null, at integer not null, blob blob not null,
    primary key(user_id, id)) without rowid''',
  'create index if not exists telemetry_cache_at on telemetry_cache(user_id, at)',
  '''create table if not exists telemetry_cover(
    user_id text primary key, from_ms integer not null, max_id integer not null)''',
];

const _additive = [
  "alter table messages add column kind text not null default 'text'",
  'alter table messages add column media_path text',
];

Future<void> _apply(Database db) async {
  for (final s in _schema) {
    await db.execute(s);
  }
  for (final s in _additive) {
    try {
      await db.execute(s);
    } catch (_) {}
  }
}

Future<Database> openDb(DatabaseFactory factory, String path) => factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 5,
        onConfigure: (db) async {
          await db.execute('pragma foreign_keys = on');
          await db.rawQuery('pragma journal_mode = wal');
          await db.execute('pragma synchronous = normal');
        },
        onCreate: (db, _) => _apply(db),
        onUpgrade: (db, _, _) => _apply(db),
      ),
    );
