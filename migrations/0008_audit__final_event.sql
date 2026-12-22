-- Owner: packages/audit. Applied migrations are never edited; add a new file.

-- The number of the event that ended the turn. While it is null the turn runs.
alter table audit.turn_counter
add column final_sequence bigint;

update audit.turn_counter
set final_sequence = event.sequence
from audit.event
where event.turn_id = turn_counter.turn_id
  and event.kind in ('turn.done', 'turn.failed');

alter table audit.turn_counter
add constraint final_event_exists check (final_sequence between 1 and last_sequence);
