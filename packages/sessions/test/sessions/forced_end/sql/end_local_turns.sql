-- Frees the sandbox "local" from the turns that earlier tests left running.
update sessions.turn
set state = 'failed', failure_code = 'forced', finished_at = clock_timestamp()
where state = 'running' and sandbox_name = 'local';
