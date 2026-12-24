update tasks.claim
set note = $3
where task_id = $1 and claim_no = $2;
