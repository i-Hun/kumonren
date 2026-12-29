-- Expire the lease and keep its fence, as a release does.
update sessions.turn
set
  -- A turn that was never claimed has no lease.
  lease_expires_at = case when claim_key is not null
    then least(lease_expires_at, clock_timestamp()) end,
  waiting_until = null
where turn_id = $1 and state = 'running';
