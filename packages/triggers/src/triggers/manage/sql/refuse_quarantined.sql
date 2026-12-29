-- A fresh snapshot after pausing also sees runs fired while acquiring the locks.
update triggers.run set state = 'refused', note = 'agent_quarantined', ended_at = now()
where state = 'due' and trigger_id = any($1::text[]);
