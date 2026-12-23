update tasks.task
set status = $2
where task_id = $1;
