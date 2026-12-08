create extension if not exists pgcrypto;

create table if not exists users (
  id uuid primary key default gen_random_uuid(),
  phone text unique not null,
  display_name text,
  identity_pub bytea not null,
  signing_pub bytea not null,
  recovery_blob bytea not null,
  is_admin boolean not null default false,
  status text not null default 'active',
  last_seen timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists invites (
  code text primary key,
  phone text unique not null,
  created_by uuid not null references users(id),
  expires_at timestamptz not null,
  used_at timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists login_challenges (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references users(id) on delete cascade,
  nonce bytea not null,
  expires_at timestamptz not null,
  created_at timestamptz not null default now()
);

create table if not exists contact_requests (
  id uuid primary key default gen_random_uuid(),
  requester uuid not null references users(id) on delete cascade,
  target uuid not null references users(id) on delete cascade,
  status text not null default 'pending',
  created_at timestamptz not null default now(),
  unique (requester, target)
);

create table if not exists conversations (
  id uuid primary key default gen_random_uuid(),
  type text not null default 'direct',
  created_by uuid references users(id),
  created_at timestamptz not null default now()
);

create table if not exists conversation_members (
  conversation_id uuid not null references conversations(id) on delete cascade,
  user_id uuid not null references users(id) on delete cascade,
  added_at timestamptz not null default now(),
  primary key (conversation_id, user_id)
);

create table if not exists messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references conversations(id) on delete cascade,
  sender uuid not null references users(id),
  ciphertext bytea not null,
  nonce bytea not null,
  created_at timestamptz not null default now()
);

create table if not exists message_envelopes (
  message_id uuid not null references messages(id) on delete cascade,
  recipient uuid not null references users(id) on delete cascade,
  wrapped_key bytea not null,
  delivered_at timestamptz,
  read_at timestamptz,
  primary key (message_id, recipient)
);

create table if not exists media_relay (
  id uuid primary key default gen_random_uuid(),
  sender uuid not null references users(id),
  conversation_id uuid not null references conversations(id) on delete cascade,
  storage_path text not null,
  nonce bytea not null,
  size_bytes bigint not null,
  created_at timestamptz not null default now()
);

create table if not exists media_envelopes (
  media_id uuid not null references media_relay(id) on delete cascade,
  recipient uuid not null references users(id) on delete cascade,
  wrapped_key bytea not null,
  fetched_at timestamptz,
  primary key (media_id, recipient)
);

create table if not exists telemetry (
  id bigint generated always as identity primary key,
  user_id uuid not null references users(id) on delete cascade,
  enc_blob bytea not null,
  nonce bytea not null,
  captured_at timestamptz not null,
  created_at timestamptz not null default now()
);

create table if not exists audit_log (
  id bigint generated always as identity primary key,
  actor uuid references users(id),
  action text not null,
  target uuid references users(id),
  detail jsonb,
  created_at timestamptz not null default now()
);

create index if not exists messages_conv_time on messages (conversation_id, created_at desc);
create index if not exists envelopes_undelivered on message_envelopes (recipient) where delivered_at is null;
create index if not exists media_unfetched on media_envelopes (recipient) where fetched_at is null;
create index if not exists requests_pending on contact_requests (target) where status = 'pending';
create index if not exists invites_phone on invites (phone) where used_at is null;
create index if not exists telemetry_user_time on telemetry (user_id, captured_at desc);

create or replace function purge_media() returns trigger language plpgsql as $$
begin
  if not exists (select 1 from media_envelopes where media_id = new.media_id and fetched_at is null) then
    delete from media_relay where id = new.media_id;
  end if;
  return new;
end $$;

drop trigger if exists media_fetched on media_envelopes;
create trigger media_fetched
  after update of fetched_at on media_envelopes
  for each row when (new.fetched_at is not null)
  execute function purge_media();

alter table users enable row level security;
alter table invites enable row level security;
alter table login_challenges enable row level security;
alter table contact_requests enable row level security;
alter table conversations enable row level security;
alter table conversation_members enable row level security;
alter table messages enable row level security;
alter table message_envelopes enable row level security;
alter table media_relay enable row level security;
alter table media_envelopes enable row level security;
alter table telemetry enable row level security;
alter table audit_log enable row level security;

revoke all on all tables in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;
revoke all on all functions in schema public from anon, authenticated;
