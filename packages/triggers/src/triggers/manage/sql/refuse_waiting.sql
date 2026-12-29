-- Runs that were not sent yet do not start once their trigger is stopped.
update triggers.run
set state = 'refused', ended_at = now(),
  note = case when slot = $2 then $3::text else 'stopped' end
where state = 'due' and ($1 = '' or trigger_id = $1);
