-- Owner: packages/sessions. A credential is independent of every user key.
create table sessions.machine (
  machine_id text primary key,
  person_id text not null,
  credential_hash text not null unique
);
create index machine_owner on sessions.machine (person_id);

-- A new selection must not revive outstanding proposals, even on the same host.
create table sessions.machine_choice (
  session_id text primary key references sessions.session on delete cascade,
  machine_id text not null references sessions.machine on delete cascade,
  choice_id text not null unique
);
create index chosen_machine on sessions.machine_choice (machine_id);

-- The turn and call remain reserved after deselection, revocation and expiry.
-- Removing the conversation erases the text along with its journal.
create table sessions.machine_call (
  turn_id text not null references sessions.turn on delete cascade,
  call_id text not null,
  claim_number bigint not null,
  delivery_id text not null unique,
  choice_id text not null,
  command text not null,
  deadline timestamptz not null default clock_timestamp() + interval '30 seconds',
  delivered boolean not null default false,
  answer text,
  primary key (turn_id, call_id),
  check (answer is null or delivered)
);
create index machine_pending on sessions.machine_call (choice_id, deadline) where not delivered;
