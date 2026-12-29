-- Owner: packages/mcp_calls. Applied migrations are never edited; add a new file.

-- What a server showed in a conversation, so that its tools open no other address.
-- Rows without a session count as nothing shown. From now on a call with a yes has a
-- row here too, with its answer. Its record stays in approvals.send.
alter table mcp_calls.call
  add column session_id text,
  -- `server/tool`.
  add column tool text,
  -- The one that the call opened, if its tool opens any.
  add column address text;

create index call_of_session on mcp_calls.call (session_id, created_at);
