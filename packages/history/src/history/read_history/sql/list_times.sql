-- When each event of a turn was recorded. Squirrel has no timestamptz, so the
-- time is cast to a timestamp at UTC; the pog decoder reads a timestamp as UTC.
select sequence, created_at at time zone 'utc' as created_at
from history.event
where turn_id = $1
order by sequence;
