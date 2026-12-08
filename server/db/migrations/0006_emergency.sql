create table if not exists emergency_events (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references users(id) on delete cascade,
  reason text not null,
  created_at timestamptz not null default now()
);
create table if not exists emergency_delivery (
  event_id uuid not null references emergency_events(id) on delete cascade,
  recipient uuid not null references users(id) on delete cascade,
  delivered_at timestamptz,
  primary key (event_id, recipient)
);
create index if not exists emergency_delivery_recipient on emergency_delivery (recipient) where delivered_at is null;
create index if not exists emergency_events_time on emergency_events (created_at desc);
