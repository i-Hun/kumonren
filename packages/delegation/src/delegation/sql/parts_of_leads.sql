-- The parts that the turns of these conversations made, and so on where a part
-- split its own work. Closed splits count too. `union` drops a part that was
-- already found, so a circle ends.
with recursive below(task_id, session_id) as (
  select p.task_id, p.session_id
  from delegation.split s
  join delegation.part p on p.lead_turn_id = s.lead_turn_id and p.call_id = s.call_id
  where s.lead_session_id = any($1::text[])
  union
  select p.task_id, p.session_id
  from below b
  join delegation.split s on s.lead_session_id = b.session_id
  join delegation.part p on p.lead_turn_id = s.lead_turn_id and p.call_id = s.call_id
)
select coalesce(task_id, '') as task_id, coalesce(session_id, '') as session_id
from below;
