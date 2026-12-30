-- Only the hub resolving the current receipt can advance the loop. A
-- concurrent removal wins over a verdict and cannot acquire a new next time.
with finished as (
  update triggers.conversation_loop l
  set active_slot = null, completed_ticks = completed_ticks + 1,
    interval_seconds = $4, reply_digest = nullif($5, ''),
    terminal_reason = coalesce(terminal_reason, case when exists (
      select 1 from triggers.run r
      where r.trigger_id = $1 and r.slot = $2 and r.loop_spend_blocked
    ) then 'spend_limit' else nullif($6, '') end)
  where l.trigger_id = $1 and l.active_slot = $2
  returning l.trigger_id, l.terminal_reason
), ended as (
  update triggers.run r set ended_at = now()
  from finished f where r.trigger_id = f.trigger_id and r.slot = $2
)
update triggers.trigger t
set next_at = case when f.terminal_reason is null then to_timestamp($3::bigint) end,
  next_wall = case when f.terminal_reason is null then $3::bigint end
from finished f where t.id = f.trigger_id;
