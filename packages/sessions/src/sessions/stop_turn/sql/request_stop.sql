-- Stores the wish to stop for the engine that holds the turn.
update sessions.turn
set stop_requested_at = clock_timestamp()
where turn_id = $1;
