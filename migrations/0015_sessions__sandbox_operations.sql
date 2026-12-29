-- Owner: packages/sessions. The launcher may outlive both the claim and the
-- turn. Only a positive acknowledgement of quiescence ends an operation.
create table sessions.sandbox_operation (
  operation_id text primary key check (operation_id ~ '^[0-9a-f]{32}$'),
  sandbox_name text not null check (sandbox_name <> ''),
  turn_id text not null references sessions.turn (turn_id),
  claim_number bigint not null check (claim_number > 0),
  action text not null check (action in ('start', 'command', 'stop', 'state')),
  admitted_at timestamptz not null default clock_timestamp(),
  finished_at timestamptz
);

-- Retain spent ids to reject delayed requests, but only search open operations.
create index sandbox_in_flight on sessions.sandbox_operation
  (sandbox_name, turn_id, claim_number) where finished_at is null;
