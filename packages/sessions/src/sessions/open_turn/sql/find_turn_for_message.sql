-- The turn of this message, if any.
select turn_id
from sessions.turn
where session_id = $1 and message_sequence = $2;
