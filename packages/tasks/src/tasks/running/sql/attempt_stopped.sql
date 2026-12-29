select 1 as stopped from tasks.stopped_attempt
where task_id = $1 and claim_no = $2 and starter = $3;
