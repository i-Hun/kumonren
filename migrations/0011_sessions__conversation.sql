-- Owner: packages/sessions. A message without a turn is its own queue entry.
alter table sessions.message
  add column delivery text not null default 'next'
    check (delivery in ('next', 'current'));

-- A requested stop still owns the slot until the turn actually ends.
-- Drain concurrent legacy turns before upgrading; never discard a live claim.
create unique index one_active_turn_per_session on sessions.turn (session_id)
  where state = 'running';

-- Only complete exchanges can be covered. Keep the writer for replay and so
-- that a failed or stopped writer never publishes its working copy.
create table sessions.summary (
  session_id text not null,
  through_sequence bigint not null,
  writer_id text not null references sessions.turn (turn_id),
  request_key text not null,
  body text not null,
  primary key (writer_id, request_key),
  foreign key (session_id, through_sequence) references sessions.message (session_id, sequence)
);

create index summary_by_session on sessions.summary (session_id, through_sequence desc);
