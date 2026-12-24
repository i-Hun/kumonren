-- Owner: packages/mcp_calls. Applied migrations are never edited; add a new file.

create schema mcp_calls;

-- A call that needs no person's yes, written before it is sent. Without a
-- result nobody knows whether the server got it, so it is never sent again.
-- Calls with a yes have their record in approvals.send.
create table mcp_calls.call (
  turn_id text not null check (turn_id <> ''),
  call_id text not null check (call_id <> ''),
  -- Of the tool and its arguments.
  digest text not null check (digest <> ''),
  -- When the hub let the gateway send it, which it does once.
  allowed_at timestamptz,
  result text,
  created_at timestamptz not null default clock_timestamp(),
  primary key (turn_id, call_id)
);
