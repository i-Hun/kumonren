-- A run that has ended stays as it is.
update triggers.run
set state = $3, note = nullif($4, ''), conversation = nullif($5, ''), ended_at = now()
where trigger_id = $1 and slot = $2 and state = 'due';
