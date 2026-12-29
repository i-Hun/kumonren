-- As if the turn had ended an hour ago.
update sessions.turn set finished_at = clock_timestamp() - interval '1 hour'
where turn_id = $1 and state <> 'running';
