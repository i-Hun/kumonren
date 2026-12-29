select o.task_id, o.session_id
from tasks.origin o join tasks.task t on t.task_id = o.task_id
where t.board_id = $1 and t.task_id = any($2::text[]);
