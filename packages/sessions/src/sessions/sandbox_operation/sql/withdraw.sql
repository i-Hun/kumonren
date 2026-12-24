-- Closes an admission that the launcher did not hear about, or stores it closed,
-- so that one that is still on its way finds its id spent. The lease, the claim
-- and the state of the turn do not matter: nothing runs by this.
insert into sessions.sandbox_operation as stored
  (operation_id, sandbox_name, turn_id, claim_number, action, finished_at)
select $1, $6::text, t.turn_id, $5, $2::text, clock_timestamp()
from sessions.turn t
where t.turn_id = $3 and t.session_id = $4 and $6 <> ''
  and $2 in ('command', 'start', 'stop', 'state')
on conflict (operation_id) do update set finished_at = excluded.finished_at
where stored.finished_at is null and stored.sandbox_name = excluded.sandbox_name
  and stored.turn_id = excluded.turn_id and stored.action = excluded.action
  and stored.claim_number = excluded.claim_number
returning operation_id;
