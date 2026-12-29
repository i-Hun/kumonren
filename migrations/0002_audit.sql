-- Owner: packages/audit. Applied migrations are never edited; add a new file.
create schema audit;

-- The row lock of one turn orders its events. A PostgreSQL sequence would
-- leave gaps after a rollback.
create table audit.turn_counter (
  turn_id text primary key,
  last_sequence bigint not null check (last_sequence > 0)
);

-- clock_timestamp and not now(): the time then follows the sequence, now() is
-- the start of the transaction.
create table audit.event (
  turn_id text not null references audit.turn_counter (turn_id),
  sequence bigint not null check (sequence > 0),
  kind text not null,
  facts jsonb not null check (jsonb_typeof(facts) = 'object'),
  created_at timestamptz not null default clock_timestamp(),
  primary key (turn_id, sequence)
);

create function audit.refuse_change() returns trigger language plpgsql as $$
begin
  raise exception 'audit.event is append-only';
end
$$;

create trigger event_is_append_only
before update or delete or truncate on audit.event
for each statement execute function audit.refuse_change();
