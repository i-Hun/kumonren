update tasks.claim
set owner_answer = $3
where task_id = $1 and claim_no = $2;
