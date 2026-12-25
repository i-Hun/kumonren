-- Written before the message is stored: an engine may claim its turn at once.
update triggers.run
set session_id = $3, message = $4
where trigger_id = $1 and slot = $2;
