-- Stores the event as the last one of the turn. A turn has one final event.
with next as (
  insert into audit.turn_counter (turn_id, last_sequence, final_sequence)
  values ($1, 1, 1)
  on conflict (turn_id) do update set
    last_sequence = turn_counter.last_sequence + 1,
    final_sequence = turn_counter.last_sequence + 1
  where turn_counter.final_sequence is null
  returning last_sequence
)
insert into audit.event (turn_id, sequence, kind, facts)
select $1, next.last_sequence, $2, $3
from next;
