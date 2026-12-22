-- Owner: packages/sessions. Applied migrations are never edited; add a new file.

-- One turn answers one message. `running` with an empty claim_key waits for an
-- engine.
create table sessions.turn (
  turn_id text primary key,
  session_id text not null,
  message_sequence bigint not null,
  state text not null default 'running' check (state in ('running', 'done', 'failed')),
  claim_key text,
  failure_code text,
  created_at timestamptz not null default clock_timestamp(),
  finished_at timestamptz,
  foreign key (session_id, message_sequence) references sessions.message (session_id, sequence),
  constraint turn_once_per_message unique (session_id, message_sequence),
  constraint turn_claim_key_once unique (claim_key),
  constraint done_turn_was_claimed check (state <> 'done' or claim_key is not null),
  constraint failed_turn_has_code check ((state = 'failed') = (failure_code is not null)),
  constraint finished_turn_has_time check ((state = 'running') = (finished_at is null))
);

create index turn_waiting on sessions.turn (created_at, turn_id)
where state = 'running' and claim_key is null;

-- The answer and the private draft are one row, so one cannot exist without
-- the other. The primary key allows one answer per turn.
create table sessions.answer (
  turn_id text primary key references sessions.turn (turn_id),
  body text not null,
  private_draft text not null,
  created_at timestamptz not null default clock_timestamp()
);
