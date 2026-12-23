select count(*)::int as found
from tasks.task
where board_id = $1 and task_id = any($2::text[]);
