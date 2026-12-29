-- The lead holds its own session and turn, never a child's. Lock open calls
-- in one order, then read executor ends in a fresh statement after the wait.
select p.session_id, p.task_id, s.deadline <= clock_timestamp() as expired,
  coalesce((select a.turn_id from delegation.attempt a
    where a.task_id = p.task_id order by ordinal desc limit 1), p.initial_id) as attempt
from delegation.split s
join delegation.part p on p.lead_turn_id = s.lead_turn_id and p.call_id = s.call_id
where s.lead_turn_id = $1 and s.background and s.closed_at is null
order by s.call_id, p.position
for update of s;
