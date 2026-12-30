-- Runs that were not sent yet do not start once their trigger is stopped.
update triggers.run
set state = 'refused', ended_at = now(), note = 'stopped'
where state = 'due' and ($1 = '' or trigger_id = $1);
