-- Locks the oldest running turn that no engine holds: it was never claimed, or
-- the lease of its claim ran out.
select t.turn_id
from sessions.turn t
where t.state = 'running'
  and (t.claim_key is null or t.lease_expires_at <= clock_timestamp())
order by t.created_at, t.turn_id
limit 1
for update of t skip locked;
