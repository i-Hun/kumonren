-- A matching inbox key alone is not proof that the scheduler admitted it.
select r.slot
from triggers.run r
join triggers.conversation_loop l on l.trigger_id = r.trigger_id and l.active_slot = r.slot
join triggers.trigger t on t.id = r.trigger_id
where r.trigger_id = $1 and r.slot = $2 and r.session_id = $3 and r.message_sequence = $4
  and l.terminal_reason is null and t.removed_at is null and not t.paused;
