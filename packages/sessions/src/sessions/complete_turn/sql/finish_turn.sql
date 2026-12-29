-- Marks the turn done.
update sessions.turn
set state = 'done', finished_at = clock_timestamp()
where turn_id = $1
returning session_id;
