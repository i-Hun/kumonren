-- A row that a hub from before this column wrote.
update tasks.task
set created_review_required = null
where task_id = $1;
