-- Hides the messages that are there. The row lock puts this before or after a
-- new message, never beside it.
update sessions.session
set removed_through = last_sequence
where session_id = $1;
