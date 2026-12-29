select task_id
from tasks.task
where task_id = $1
for update;
