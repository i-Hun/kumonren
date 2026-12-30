-- Read the current flags after acquiring the trigger lock, not in its snapshot.
select l.spend_micro, r.loop_spend_blocked,
  (coalesce(l.active_slot = r.slot, false) and l.terminal_reason is null
    and t.removed_at is null and not t.paused) as active
from triggers.run r
join triggers.conversation_loop l on l.trigger_id = r.trigger_id
join triggers.trigger t on t.id = r.trigger_id
where r.trigger_id = $1 and r.slot = $2;
