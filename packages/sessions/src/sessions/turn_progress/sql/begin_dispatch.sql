-- Both claim locks are held. A repeat cannot move the deadline.
insert into sessions.turn_dispatch (turn_id, call_id, claim_number, deadline)
select turn_id, $2, claim_number, clock_timestamp() + make_interval(secs => $3::int)
from sessions.turn where turn_id = $1
on conflict do nothing
returning turn_id;
