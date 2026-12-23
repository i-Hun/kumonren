-- Marks the turn stopped and keeps the time of the first request to stop.
update sessions.turn
set
  state = 'stopped',
  stop_requested_at = coalesce(stop_requested_at, clock_timestamp()),
  finished_at = clock_timestamp()
where turn_id = $1
returning session_id;
