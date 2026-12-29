-- The caller holds the split lock. Only one continuation can follow a stop.
with added as (
  insert into delegation.attempt(task_id, previous_id, turn_id)
  select p.task_id, $2, $3 from delegation.part p
  join delegation.split s on p.lead_turn_id = s.lead_turn_id and p.call_id = s.call_id
  where p.task_id = $1 and s.background and s.deadline > clock_timestamp()
    and coalesce((select a.turn_id from delegation.attempt a
      where a.task_id = p.task_id order by ordinal desc limit 1), nullif(p.initial_id, ''), $2) = $2
  on conflict (previous_id) do nothing returning task_id
)
update delegation.split s set generation = generation + 1, closed_at = null
from delegation.part p join added using (task_id)
where s.lead_turn_id = p.lead_turn_id and s.call_id = p.call_id;
