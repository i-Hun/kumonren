-- The first event of one kind in each of these turns. The time is cast to a
-- timestamp at UTC.
select distinct on (turn_id) turn_id, sequence, kind, facts,
  created_at at time zone 'utc' as created_at
from audit.event
where turn_id = any($1::text[]) and kind = $2
order by turn_id, sequence;
