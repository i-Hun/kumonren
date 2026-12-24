-- An empty assignee stands for nobody.
update tasks.task
set assignee = nullif($2, ''), review_required = $3
where task_id = $1;
