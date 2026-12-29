select p.task_id, s.person
from delegation.part p
join delegation.split s on s.lead_turn_id = p.lead_turn_id and s.call_id = p.call_id
where s.closed_at is null
  and (
    p.session_id = any($1::text[])
    or coalesce(nullif(p.agent, ''), split_part(s.lead_agent, ':', 1)) = $2::text
  );
