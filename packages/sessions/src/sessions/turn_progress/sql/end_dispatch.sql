-- A late response cannot end another owner's window.
update sessions.turn_dispatch d set deadline = null
from sessions.turn t
where d.turn_id = $1 and d.call_id = $2 and d.deadline is not null
  and t.turn_id = d.turn_id and t.claim_number = d.claim_number
returning d.turn_id;
