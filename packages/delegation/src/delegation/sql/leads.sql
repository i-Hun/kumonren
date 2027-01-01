-- The conversations that led to each of these parts: the one that split it off,
-- and so on where that one is a part itself. A part is named by its card or its
-- conversation. Closed splits count too.
with recursive above(name, session_id) as (
  select n.name, s.lead_session_id
  from unnest($1::text[]) as n(name)
  join delegation.part p on p.task_id = n.name or p.session_id = n.name
  join delegation.split s on s.lead_turn_id = p.lead_turn_id and s.call_id = p.call_id
  union
  select a.name, s.lead_session_id
  from above a
  join delegation.part p on p.session_id = a.session_id
  join delegation.split s on s.lead_turn_id = p.lead_turn_id and s.call_id = p.call_id
)
select coalesce(name, '') as name, coalesce(session_id, '') as session_id
from above;
