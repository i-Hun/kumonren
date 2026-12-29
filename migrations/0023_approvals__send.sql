-- Owner: packages/approvals. Applied migrations are never edited; add a new file.

-- One yes gives at most one send. The row is written in the transaction that
-- uses the yes, before anything is sent. Without a result nobody knows whether
-- the receiver got it, so it is never sent again.
create table approvals.send (
  turn_id text not null,
  call_id text not null,
  request_id text not null references approvals.request (request_id),
  result text,
  created_at timestamptz not null default clock_timestamp(),
  unique (turn_id, call_id)
);

create index request_by_turn on approvals.request (turn_id);
