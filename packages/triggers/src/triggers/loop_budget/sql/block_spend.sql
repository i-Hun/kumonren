update triggers.run
set loop_spend_blocked = true
where trigger_id = $1 and slot = $2;
