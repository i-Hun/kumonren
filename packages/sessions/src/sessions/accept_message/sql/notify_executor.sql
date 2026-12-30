-- The caller holds the target session. A completion can reach a waiting lead,
-- but a peer message requires both claims to be live at this append. Peer
-- callers already hold both sessions and both turns in their transaction.
with lead as materialized (
  select turn_id, lease_expires_at from sessions.turn
  where session_id = $1 and turn_id = $2 and state = 'running'
    and stop_requested_at is null
  for update
), stamped as materialized (
  select lead.*, clock_timestamp() as checked_at from lead
), target as (
  select stamped.turn_id from stamped
  where $5::text = '' or (
    stamped.lease_expires_at > stamped.checked_at
    and exists (
      select 1 from sessions.turn sender
      where sender.turn_id = $5 and sender.claim_number = $6
        and sender.state = 'running' and sender.stop_requested_at is null
        and sender.lease_expires_at > stamped.checked_at
    )
  )
), added as (
  insert into sessions.message
    (session_id, sequence, request_key, body, automated, delivery, target_turn_id, turn_only)
  select s.session_id, s.last_sequence + 1, $3, $4, true, 'current', target.turn_id, true
  from sessions.session s cross join target
  where s.session_id = $1
  on conflict (session_id, request_key) do nothing
  returning sequence
), advanced as (
  update sessions.session set last_sequence = added.sequence
  from added where session_id = $1
  returning last_sequence
)
select exists (select 1 from advanced) or exists (
  select 1 from sessions.message
  where session_id = $1 and request_key = $3 and body = $4
    and turn_only and target_turn_id = $2
) as accepted
from target;
