-- The full history of a turn in order.
select sequence, kind, body
from history.event
where turn_id = $1
order by sequence;
