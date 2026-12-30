-- A repeat changes nothing and still finds it, even across concurrent removals.
with found as (
  select id, removed_at is null as live
  from triggers.trigger
  where id = $1 and person_id = $2
  for update
), removed as (
  update triggers.trigger t
  set removed_at = now(), next_at = null
  from found
  where t.id = found.id and found.live
  returning t.id
), cancelled as (
  update triggers.conversation_loop l
  set terminal_reason = coalesce(l.terminal_reason, 'cancelled')
  from removed r where l.trigger_id = r.id
)
select exists(select 1 from removed) as changed
from found;
