-- Bind only the message accepted for this run, in the inbox transaction.
update triggers.run
set session_id = $3, message_sequence = $4
where trigger_id = $1 and slot = $2 and state = 'due';
