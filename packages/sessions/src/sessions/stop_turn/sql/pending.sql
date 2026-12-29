select turn_id from sessions.turn
where turn_id = any($1::text[]) and state = 'running' and stop_requested_at is not null;
