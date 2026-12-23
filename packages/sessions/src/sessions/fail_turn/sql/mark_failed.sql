-- Marks the turn failed with its code.
update sessions.turn
set state = 'failed', failure_code = $2, finished_at = clock_timestamp()
where turn_id = $1
returning session_id;
