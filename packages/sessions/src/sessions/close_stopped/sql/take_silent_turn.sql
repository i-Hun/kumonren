-- Locks the turn that waits longest for an engine that must stop and is silent:
-- the lease of its claim ran out.
select t.turn_id
from sessions.turn t
where t.state = 'running'
  and t.stop_requested_at is not null
  and (t.claim_key is null or t.lease_expires_at <= clock_timestamp())
order by t.stop_requested_at, t.turn_id
limit 1
for update of t skip locked;
