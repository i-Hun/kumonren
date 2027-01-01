-- A repeat changes nothing and still finds it, even across concurrent removals.
-- The prompt goes at once. The script stays for a turn that is there already:
-- an engine reads it when it claims the turn. It goes with the last run.
with found as (
  select id, removed_at is null as live
  from triggers.trigger
  where id = $1 and person_id = $2
  for update
), removed as (
  update triggers.trigger t
  set removed_at = now(), next_at = null, prompt = ''
  from found
  where t.id = found.id and found.live
  returning t.id
), cancelled as (
  update triggers.conversation_loop l
  set terminal_reason = coalesce(l.terminal_reason, 'cancelled'), stop_condition = null
  from removed r where l.trigger_id = r.id
)
select exists(select 1 from removed) as changed
from found;
