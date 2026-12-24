update tasks.claim
set result = $3
where task_id = $1 and claim_no = $2;
