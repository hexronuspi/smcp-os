create table if not exists telemetry_tokens(
  token text primary key,
  user_id uuid not null references users(id) on delete cascade,
  created_at timestamptz not null default now(),
  revoked boolean not null default false
);
create index if not exists telemetry_tokens_user on telemetry_tokens(user_id);
