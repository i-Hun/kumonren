select request_id
from usage.reservation
where turn_id = $1 and state in ('sent', 'settled');
