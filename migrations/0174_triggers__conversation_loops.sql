-- Owner: packages/triggers. Applied migrations are never edited; add a new file.

create table triggers.conversation_loop (
  trigger_id text primary key references triggers.trigger (id),
  session_id text not null,
  max_ticks integer not null check (max_ticks > 0),
  spend_micro bigint not null check (spend_micro > 0),
  min_seconds integer not null check (min_seconds > 0),
  max_seconds integer not null check (max_seconds >= min_seconds),
  interval_seconds integer not null check (interval_seconds between min_seconds and max_seconds),
  stop_condition text,
  completed_ticks integer not null default 0 check (completed_ticks between 0 and max_ticks),
  reply_digest text,
  terminal_reason text,
  active_slot bigint
);

create index loop_of_session on triggers.conversation_loop (session_id);
create index loop_in_flight on triggers.conversation_loop (trigger_id) where active_slot is not null;

alter table triggers.run
  add column message_sequence bigint,
  add column loop_spend_blocked boolean not null default false;

-- Only loop receipts are kept here. Scripts still use their request key and body.
create unique index run_loop_receipt on triggers.run (session_id, message_sequence)
  where message_sequence is not null;
