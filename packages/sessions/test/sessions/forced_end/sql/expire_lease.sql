-- Move the database deadline instead of sleeping through the silence window.
update sessions.turn set lease_expires_at = clock_timestamp()
where turn_id = $1 and state = 'running' and claim_key is not null;
