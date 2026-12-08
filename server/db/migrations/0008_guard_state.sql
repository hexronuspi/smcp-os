create table if not exists guard_state (
  user_id uuid primary key references users(id) on delete cascade,
  name text not null,
  due_at timestamptz
);
alter table guard_state enable row level security;
revoke all on guard_state from anon, authenticated;
