select l.trigger_id
from triggers.conversation_loop l join triggers.trigger t on t.id = l.trigger_id
where l.trigger_id = $1 and l.active_slot = $2 and l.terminal_reason is null
  and t.removed_at is null and not t.paused;
