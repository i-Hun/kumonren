-- One slot per supplied session, even when it has no continuation.
select coalesce((
  select a.turn_id from delegation.attempt a
  where a.task_id = p.task_id order by a.ordinal desc limit 1
), '') as latest
from unnest($1::text[]) with ordinality as requested(session_id, position)
left join delegation.part p on p.session_id = requested.session_id
order by requested.position;
