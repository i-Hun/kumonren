-- Every event of the turn: a checkpoint is checked against all of them.
select sequence, kind, body
from history.event
where turn_id = $1
order by sequence;
