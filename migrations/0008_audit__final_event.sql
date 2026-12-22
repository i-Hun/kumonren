-- Owner: packages/audit. Applied migrations are never edited; add a new file.

-- The number of the event that ended the turn. While it is null the turn runs.
alter table audit.turn_counter
add column final_sequence bigint;

-- The final event is the last of its kind in the journal, even in an old one
-- that holds both a turn.done and a turn.failed.
update audit.turn_counter
set final_sequence = event.sequence
from audit.event
where event.turn_id = turn_counter.turn_id
  and event.sequence = (
    select max(sequence)
    from audit.event
    where turn_id = turn_counter.turn_id
      and kind in ('turn.done', 'turn.failed')
  );

alter table audit.turn_counter
add constraint final_event_exists check (final_sequence between 1 and last_sequence);

-- The trigger of every audit table names the table it refused.
create or replace function audit.refuse_change() returns trigger language plpgsql as $$
begin
  raise exception 'audit.% is append-only', tg_table_name;
end
$$;

-- Money of an admitted request may become known after the final event. Such an
-- event is not a step of the turn: it goes to its own series with its own
-- numbers, so the journal of the turn still ends at its final event.
create table audit.late_event (
  turn_id text not null references audit.turn_counter (turn_id),
  sequence bigint not null check (sequence > 0),
  kind text not null,
  facts jsonb not null check (jsonb_typeof(facts) = 'object'),
  created_at timestamptz not null default clock_timestamp(),
  primary key (turn_id, sequence)
);

create trigger late_event_is_append_only
before update or delete or truncate on audit.late_event
for each statement execute function audit.refuse_change();
