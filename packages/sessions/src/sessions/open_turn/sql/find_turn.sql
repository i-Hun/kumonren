-- The turn with this id, if any.
select session_id, message_sequence
from sessions.turn
where turn_id = $1;
