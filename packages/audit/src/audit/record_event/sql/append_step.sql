-- As `append_event`, for a turn whose journal is known to exist: nothing is
-- stored when there is no counter, or when the turn has a final event.
with next as (
  update audit.turn_counter set last_sequence = last_sequence + 1
  where turn_id = $1 and final_sequence is null
  returning last_sequence
)
insert into audit.event (turn_id, sequence, kind, facts)
select $1, next.last_sequence, $2, $3
from next;
