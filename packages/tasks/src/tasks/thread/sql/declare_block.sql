update tasks.task
set declared_turn = $4, declared_reason = $5
where board_id = $1 and task_id = $2 and claim_no = $3
returning task_id;
