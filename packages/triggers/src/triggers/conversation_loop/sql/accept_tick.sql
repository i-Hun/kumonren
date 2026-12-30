-- The trigger row is already locked. This joins the ordinary inbox commit.
with claimed as (
  update triggers.conversation_loop l
  set active_slot = $2
  where l.trigger_id = $1 and l.session_id = $3 and l.active_slot is null
    and l.terminal_reason is null
    and exists (
      select 1 from triggers.trigger t where t.id = l.trigger_id
        and not t.paused and t.removed_at is null
    )
    and exists (
      select 1 from triggers.run r where r.trigger_id = l.trigger_id
        and r.slot = $2 and r.state = 'due'
    )
  returning l.trigger_id
)
update triggers.run r
set state = 'sent', session_id = $3, message_sequence = $4, conversation = t.conversation
from claimed c join triggers.trigger t on t.id = c.trigger_id
where r.trigger_id = c.trigger_id and r.slot = $2;
