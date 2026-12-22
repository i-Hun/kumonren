-- The counter of one turn: the number of its last event and of its final one.
select last_sequence, final_sequence
from audit.turn_counter
where turn_id = $1;
