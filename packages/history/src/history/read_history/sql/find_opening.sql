-- The first event of a turn. Its batch holds the replay input of the opening.
select kind, body
from history.event
where turn_id = $1
order by sequence
limit 1;
