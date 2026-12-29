update sessions.machine_call d set answer = $3
from sessions.machine_choice c
where d.delivery_id = $1 and d.delivered and d.answer is null
  and d.deadline > clock_timestamp() and d.choice_id = c.choice_id and c.machine_id = $2;
