alter table contact_requests add column if not exists intro bytea;
alter table contact_requests add column if not exists intro_nonce bytea;
alter table contact_requests add column if not exists intro_key bytea;
alter table contact_requests add column if not exists updated_at timestamptz not null default now();
alter table contact_requests add column if not exists conversation_id uuid;

create table if not exists request_log (
  requester uuid not null references users(id) on delete cascade,
  target uuid not null references users(id) on delete cascade,
  at timestamptz not null default now()
);
create index if not exists request_log_pair on request_log (requester, target, at);

create table if not exists conversation_tombstones (
  user_id uuid not null references users(id) on delete cascade,
  conversation_id uuid not null,
  primary key (user_id, conversation_id)
);

create index if not exists telemetry_user_id on telemetry (user_id, id);
