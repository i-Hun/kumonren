-- A turn that nobody asked to stop fails. The caller holds both locks.
update sessions.turn
set state = 'failed', failure_code = 'restored', finished_at = clock_timestamp()
where turn_id = $1 and state = 'running' and stop_requested_at is null
returning session_id;
