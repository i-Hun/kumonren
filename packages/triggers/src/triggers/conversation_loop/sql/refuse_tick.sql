-- Only an unsent tick can fail delivery. A stale sender cannot end an
-- admitted tick or cancel a schedule that was paused while it asked permission.
with refused as (
  update triggers.run r
  set state = 'refused', note = $3, ended_at = now()
  from triggers.trigger t
  where r.trigger_id = $1 and r.slot = $2 and r.state = 'due'
    and t.id = r.trigger_id and not t.paused and t.removed_at is null
  returning r.trigger_id
)
update triggers.conversation_loop l
set terminal_reason = $3
from refused r
where l.trigger_id = r.trigger_id and l.terminal_reason is null;
