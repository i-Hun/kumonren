select coalesce(declared_reason, '') as reason
from tasks.task
where board_id = $1 and task_id = $2 and declared_turn = $3;
