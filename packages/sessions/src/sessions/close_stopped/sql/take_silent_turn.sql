-- Lock the session first; the closer rechecks the lease under the turn lock.
select t.turn_id
from sessions.session s
join sessions.turn t on t.session_id = s.session_id
where t.state = 'running'
  and t.stop_requested_at is not null
  and (t.claim_key is null or t.lease_expires_at <= clock_timestamp())
order by t.stop_requested_at, t.turn_id
limit 1
for update of s skip locked;
