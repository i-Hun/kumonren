-- Stores the event even if the turn has a final event.
with next as (
  insert into audit.turn_counter (turn_id, last_sequence)
  values ($1, 1)
  on conflict (turn_id) do update set last_sequence = turn_counter.last_sequence + 1
  returning last_sequence
)
insert into audit.event (turn_id, sequence, kind, facts)
select $1, next.last_sequence, $2, $3
from next;
