-- A fresh snapshot after pausing also sees runs fired while acquiring the locks.
with stopped as (
  update triggers.conversation_loop
  set terminal_reason = 'agent_quarantined'
  where trigger_id = any($1::text[]) and terminal_reason is null
)
update triggers.run set state = 'refused', note = 'agent_quarantined', ended_at = now()
where state = 'due' and trigger_id = any($1::text[]);
