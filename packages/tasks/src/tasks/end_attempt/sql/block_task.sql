update tasks.task
set status = 'blocked', lease_until = null, block_reason = $2, block_note = $3
where task_id = $1;
