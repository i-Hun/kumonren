-- Erase the work but keep the link to the turn that pays for it, and the agent of
-- each part, because the card of a part can run again.
with erased as (
  update delegation.command c set response = ''
  from delegation.part p join delegation.split s
    on p.lead_turn_id = s.lead_turn_id and p.call_id = s.call_id
  where c.task_id = p.task_id
    and (s.lead_session_id = any($1::text[]) or p.session_id = any($1::text[]))
)
update delegation.part p
set title = '', instructions = ''
from delegation.split s
where s.lead_turn_id = p.lead_turn_id and s.call_id = p.call_id
  and (s.lead_session_id = any($1::text[]) or p.session_id = any($1::text[]));
