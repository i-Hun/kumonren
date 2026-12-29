-- Locks the turn and tells whether its journal has a final event.
select final_sequence
from audit.turn_counter
where turn_id = $1
for update;
