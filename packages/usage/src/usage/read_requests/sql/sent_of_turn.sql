-- Also the sent requests that their provider refused.
select request_id
from usage.reservation
where turn_id = $1
  and (state in ('sent', 'settled') or (state = 'released' and sent_at is not null));
