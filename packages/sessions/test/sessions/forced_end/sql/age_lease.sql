-- As if the turn had begun two hours ago and its last claim had ended an hour
-- ago.
update sessions.turn
set created_at = clock_timestamp() - interval '2 hours',
  lease_expires_at = clock_timestamp() - interval '1 hour'
where turn_id = $1 and claim_key is not null;
