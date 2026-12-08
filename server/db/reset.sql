drop trigger if exists media_fetched on media_envelopes;
drop function if exists purge_media() cascade;
drop table if exists
  telemetry_tokens,
  audit_log,
  telemetry,
  media_envelopes,
  media_relay,
  message_envelopes,
  messages,
  conversation_members,
  conversations,
  contact_requests,
  login_challenges,
  invites,
  users
cascade;
