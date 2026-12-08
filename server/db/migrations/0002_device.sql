alter table users add column if not exists device_id text;
create unique index if not exists users_device on users(device_id) where device_id is not null;
