-- Moves the session to its newest message.
update sessions.session
set last_sequence = $2
where session_id = $1;
