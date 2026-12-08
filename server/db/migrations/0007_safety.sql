create table if not exists safety_settings (
  id int primary key default 1 check (id = 1),
  cfg jsonb not null default '{}',
  updated_at timestamptz not null default now()
);
insert into safety_settings(id) values (1) on conflict do nothing;
alter table safety_settings enable row level security;
revoke all on safety_settings from anon, authenticated;
