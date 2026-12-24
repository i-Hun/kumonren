-- Reservations that hold money and were not sent for `$1` seconds, oldest
-- first. One pass takes at most a thousand.
select request_id
from usage.reservation
where
  state = 'reserved'
  and created_at < clock_timestamp() - make_interval(secs => $1)
order by created_at
limit 1000;
