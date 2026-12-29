-- Owner: packages/audit. Applied migrations are never edited; add a new file.

-- Which ended turns were sent to the trace receiver. A row is a lease until
-- `next_at`: another hub, or the same one after a failure, takes the turn then.
create table audit.turn_export (
  turn_id text primary key references audit.turn_counter (turn_id),
  next_at timestamptz not null,
  exported boolean not null default false
);

-- The exporter looks for the turns that ended lately.
create index event_turn_end on audit.event (created_at)
where kind in ('turn.done', 'turn.failed', 'turn.stopped');
