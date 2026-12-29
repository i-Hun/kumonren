-- Money of one turn recorded after its final event, in order. Squirrel has no
-- timestamptz, so the time is cast to a timestamp at UTC; the pog decoder reads
-- a timestamp as UTC.
select
  sequence,
  kind,
  facts,
  created_at at time zone 'utc' as created_at
from audit.late_event
where turn_id = $1
order by sequence;
