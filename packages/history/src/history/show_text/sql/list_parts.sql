-- The parts of a turn between two numbers, both included.
select number, body
from history.text_part
where turn_id = $1 and number between $2 and $3
order by number;
