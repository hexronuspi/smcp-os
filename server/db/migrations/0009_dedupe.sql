do $$
begin
  if not exists (select 1 from pg_indexes where indexname = 'telemetry_dedupe') then
    delete from telemetry a using telemetry b
      where a.user_id = b.user_id and substring(a.enc_blob from 1 for 32) = substring(b.enc_blob from 1 for 32) and a.id > b.id;
    create unique index telemetry_dedupe on telemetry (user_id, substring(enc_blob from 1 for 32));
  end if;
  if not exists (select 1 from pg_indexes where indexname = 'emergency_events_dedupe') then
    delete from emergency_events a using emergency_events b
      where a.user_id = b.user_id and a.reason = b.reason and a.created_at = b.created_at and a.id > b.id;
    create unique index emergency_events_dedupe on emergency_events (user_id, reason, created_at);
  end if;
end $$;
