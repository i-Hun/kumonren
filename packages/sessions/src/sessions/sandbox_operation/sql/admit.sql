-- A fresh statement after both locks: the lease may have expired while waiting.
-- A new claim can inspect or interrupt older work, but cannot add to it.
insert into sessions.sandbox_operation
  (operation_id, sandbox_name, turn_id, claim_number, action)
select $1, t.sandbox_name, t.turn_id, t.claim_number, $2::text
from sessions.turn t
where t.turn_id = $3 and t.session_id = $4 and t.claim_number = $5
  and t.sandbox_name = $6 and t.sandbox_name <> ''
  and t.state = 'running' and t.lease_expires_at > clock_timestamp()
  and (
    $2 = 'state'
    or ($2 = 'stop' and t.stop_requested_at is not null)
    or ($2 in ('command', 'start') and t.stop_requested_at is null)
  )
  and not exists (
    select 1 from sessions.sandbox_operation pending
    where pending.sandbox_name = t.sandbox_name and pending.finished_at is null
      and (pending.turn_id <> t.turn_id
        or (pending.claim_number <> t.claim_number and $2 in ('command', 'start')))
  )
on conflict (operation_id) do nothing
returning operation_id;
