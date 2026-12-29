-- The message of the turn request, if it exists.
select target_turn_id
from sessions.message
where session_id = $1 and sequence = $2;
