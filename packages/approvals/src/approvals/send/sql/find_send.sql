select request_id, result
from approvals.send
where turn_id = $1 and call_id = $2;
