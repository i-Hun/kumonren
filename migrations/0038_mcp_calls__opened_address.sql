-- Owner: packages/mcp_calls. Applied migrations are never edited; add a new file.

-- What a server showed in a conversation, so that its tools open no other address.
-- Calls from before have none of these and count as nothing shown.
alter table mcp_calls.call
  add column session_id text,
  -- `server/tool`.
  add column tool text,
  -- The one that the call opened, if its tool opens any.
  add column address text;

create index call_of_session on mcp_calls.call (session_id, created_at);
