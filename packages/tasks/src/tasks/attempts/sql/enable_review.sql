-- Only in the transaction that created the task, never on replay.
update tasks.task set agent_review = true, review_class = $3
where board_id = $1 and task_id = $2 and claim_no = 0;
