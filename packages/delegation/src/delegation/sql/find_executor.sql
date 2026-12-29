select p.session_id from delegation.part p
where p.task_id = $1 and p.lead_turn_id = $2;
