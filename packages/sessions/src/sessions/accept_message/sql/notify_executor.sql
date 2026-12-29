-- The caller holds the session lock. A waiting lead is still running; never
-- wake it or fall back to a different turn. A retry advances no sequence.
with lead as (
  select turn_id from sessions.turn
  where session_id = $1 and turn_id = $2 and state = 'running'
    and stop_requested_at is null
  for update
), added as (
  insert into sessions.message
    (session_id, sequence, request_key, body, automated, delivery, target_turn_id, turn_only)
  select s.session_id, s.last_sequence + 1, $3, $4, true, 'current', lead.turn_id, true
  from sessions.session s cross join lead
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
from lead;
