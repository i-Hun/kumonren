-- Rotate through long-running turns without starving new results.
with found as (
  select r.trigger_id, r.slot
  from triggers.conversation_loop l
  join triggers.trigger t on t.id = l.trigger_id
  join triggers.run r on r.trigger_id = l.trigger_id and r.slot = l.active_slot
  where not t.paused or l.terminal_reason is not null
  order by r.looked_at nulls first, r.planned_at
  limit 100
  for update of r skip locked
), looked as (
  update triggers.run r set looked_at = now()
  from found f where r.trigger_id = f.trigger_id and r.slot = f.slot
  returning r.trigger_id, r.slot, r.message_sequence, r.loop_spend_blocked
)
select l.trigger_id, r.slot, l.session_id, coalesce(r.message_sequence, 0) as sequence,
  l.max_ticks, l.spend_micro, l.min_seconds, l.max_seconds,
  l.interval_seconds, l.completed_ticks, l.stop_condition, l.reply_digest,
  l.terminal_reason, r.loop_spend_blocked
from looked r join triggers.conversation_loop l on l.trigger_id = r.trigger_id
where l.active_slot = r.slot;
