-- The last turn that a person opened, and every turn after it.
with target as (
  select coalesce(m.position, m.sequence) as slot
  from sessions.turn t
  join sessions.message m on m.session_id = t.session_id and m.sequence = t.message_sequence
  where t.session_id = $1 and t.undone_by is null and not m.automated
  order by slot desc
  limit 1
)
update sessions.turn t set undone_by = $2
from sessions.message m, target
where t.session_id = $1 and t.undone_by is null
  and m.session_id = t.session_id and m.sequence = t.message_sequence
  and coalesce(m.position, m.sequence) >= target.slot
returning t.turn_id;
