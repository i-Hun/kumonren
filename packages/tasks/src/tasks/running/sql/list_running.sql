-- The running tasks of one assignee on every board, oldest first.
select board_id, task_id
from tasks.task
where status = 'running' and assignee = $1
order by created_at, task_id
limit 100;
