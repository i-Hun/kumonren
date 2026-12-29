-- Read a call and its parts in one snapshot: a legacy call can change keys.
-- All scans use the same projection, grouped by call, earliest deadline first.
select
  s.lead_turn_id,
  s.call_id,
  s.lead_session_id,
  s.person,
  s.team,
  s.digest,
  s.lead_agent,
  s.lead_model,
  s.background,
  s.generation,
  to_char(s.deadline at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
    as deadline,
  coalesce(s.closed_at, statement_timestamp()) >= s.deadline as expired,
  s.closed_at is not null as closed,
  p.position, p.task_id, p.session_id, p.title, p.instructions, p.agent
from delegation.split s
join delegation.part p on p.lead_turn_id = s.lead_turn_id and p.call_id = s.call_id
where ($1::text = 'call' and s.lead_turn_id = $2 and s.call_id = $3)
   or ($1 = 'executor' and (s.lead_turn_id, s.call_id) = (
     select lead_turn_id, call_id from delegation.part where session_id = $2
   ))
   or ($1 = 'led' and s.lead_session_id = $2)
   or ($1 = 'open' and s.closed_at is null)
   or ($1 = 'background' and s.closed_at is null and s.background and s.lead_turn_id = $2)
order by s.deadline, s.lead_turn_id, s.call_id, p.position;
