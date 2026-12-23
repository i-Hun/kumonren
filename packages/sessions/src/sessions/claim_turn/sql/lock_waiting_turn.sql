-- Refresh eligibility after taking the parent lock. A candidate seen in an
-- older snapshot might now have a live lease, a stop request or an answer.
select turn_id from sessions.turn
where turn_id = $1 and state = 'running' and stop_requested_at is null
  and (sandbox_name is null or sandbox_name = $2)
  and (claim_key is null or lease_expires_at <= clock_timestamp())
  and (waiting_until is null or waiting_until <= clock_timestamp())
for update skip locked;
