-- The session is already locked. Never create a conversation or a next turn.
-- A held turn can consume this correction on wake, not before.
with live as (
  select session_id from sessions.turn
  where session_id = $1 and turn_id = $2 and state = 'running' and stop_requested_at is null
  for update
), advanced as (
  update sessions.session set last_sequence = last_sequence + 1
  where session_id in (select session_id from live)
  returning session_id, last_sequence
)
insert into sessions.message
  (session_id, sequence, request_key, body, automated, delivery, target_turn_id)
select session_id, last_sequence, 'task-comment/' || last_sequence::text, $3, true, 'current', $2
from advanced returning sequence;
