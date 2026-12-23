-- The row lock orders every change of one task. Nothing else is read here: this
-- statement may read the clock before it waits for the lock.
select task_id
from tasks.task
where board_id = $1 and task_id = $2
for update;
