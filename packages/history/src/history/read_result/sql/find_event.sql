-- One event of a turn by its number.
select sequence, kind, body
from history.event
where turn_id = $1 and sequence = $2;
