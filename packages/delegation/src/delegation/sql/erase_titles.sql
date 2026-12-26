-- The titles of the parts that these conversations made or were.
update delegation.part p
set title = ''
from delegation.split s
where s.lead_turn_id = p.lead_turn_id
  and (s.lead_session_id = any($1::text[]) or p.session_id = any($1::text[]));
