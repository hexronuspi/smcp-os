alter table media_relay add column if not exists inline_blob bytea;
alter table media_relay alter column storage_path drop not null;
