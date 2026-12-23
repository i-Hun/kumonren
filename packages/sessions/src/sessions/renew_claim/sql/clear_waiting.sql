update sessions.turn
set waiting_until = null
where turn_id = $1;
