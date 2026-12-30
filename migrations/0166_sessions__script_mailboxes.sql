-- Owner: packages/sessions. A terminal turn leaves only its exact mailboxes to clear.
-- The registration also survives conversation erasure until cleanup is confirmed.
create table sessions.script_mailbox (
  turn_id text not null,
  sandbox_name text not null check (sandbox_name <> ''),
  mailbox_path text not null
    check (mailbox_path ~ '^\.kumonren/scripts/[0-9A-F]{32}$'),
  next_attempt_at timestamptz not null default statement_timestamp(),
  primary key (turn_id, sandbox_name, mailbox_path)
);

create index script_mailbox_due on sessions.script_mailbox
  (next_attempt_at, turn_id, sandbox_name, mailbox_path);

create index sandbox_in_flight_by_turn on sessions.sandbox_operation (turn_id)
  where finished_at is null;
