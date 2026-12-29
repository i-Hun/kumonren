-- The turn is free from the answer on, or from the deadline if that passed
-- first, so the time it waited does not count as time in the queue.
update sessions.turn
set waiting_until = null,
  lease_expires_at = case
    when claim_key is not null and waiting_until is not null
    then greatest(lease_expires_at, least(waiting_until, clock_timestamp()))
    else lease_expires_at
  end
where turn_id = $1 and waiting_until is not null and pause_reason is null
  and ($2::boolean or waiting_until = nullif($3::text, '')::timestamptz);
