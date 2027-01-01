-- The sandbox was seen stopped after the take $1, so nothing that was open at
-- the take runs any more. What is younger belongs to somebody else. $2 is the
-- same as for the take.
update sessions.sandbox_operation o
set finished_at = clock_timestamp()
from sessions.sandbox_operation own
where own.operation_id = $1 and own.finished_at is null
  and o.sandbox_name = own.sandbox_name and o.finished_at is null
  and (o.operation_id = own.operation_id
    or o.admitted_at < own.admitted_at - make_interval(secs => $2::int))
returning o.operation_id;
