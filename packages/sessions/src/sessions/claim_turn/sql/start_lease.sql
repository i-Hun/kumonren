-- Reserve the key permanently. A concurrent different key can win the
-- sandbox's unique index, in which case this whole transaction rolls back.
with reserved as (
  insert into sessions.claim_request (claim_key, turn_id)
  values ($2, $1)
  returning claim_key
)
update sessions.turn
set
  claim_key = (select claim_key from reserved),
  sandbox_name = $5,
  claim_number = $3,
  -- Give the new owner time to restore the journal. Neither a replay of the
  -- claim nor a renewal comes here. A takeover alone resolves no warning.
  progress_at = clock_timestamp(),
  waiting_until = null,
  lease_expires_at = clock_timestamp() + make_interval(secs => $4::int)
where turn_id = $1;
