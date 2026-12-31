-- Written with the inbox entry: an engine may claim its turn as soon as it commits.
update triggers.run
set session_id = $3, message = $4
where trigger_id = $1 and slot = $2;
