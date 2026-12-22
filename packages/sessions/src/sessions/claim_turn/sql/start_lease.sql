-- Gives the locked turn to the claiming engine for a limited time.
update sessions.turn
set
  claim_key = $2,
  claim_number = $3,
  lease_expires_at = clock_timestamp() + make_interval(secs => $4::int)
where turn_id = $1;
