select position, task_id, session_id, title
from delegation.part
where lead_turn_id = $1
order by position;
