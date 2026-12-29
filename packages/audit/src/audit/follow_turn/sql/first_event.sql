-- The event that opened a turn. The time is cast as in `read_after`.
select kind, facts, created_at at time zone 'utc' as created_at
from audit.event
where turn_id = $1 and sequence = 1;
