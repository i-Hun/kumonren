select p.initial_id, coalesce((select a.turn_id from delegation.attempt a
  where a.task_id = p.task_id order by a.ordinal desc limit 1), '') as latest
from delegation.part p where p.session_id = $1;
