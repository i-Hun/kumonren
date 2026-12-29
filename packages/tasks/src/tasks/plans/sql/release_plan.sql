update tasks.plan_card p set held = false
from tasks.task t
where t.task_id = p.task_id and t.board_id = $1 and p.project_id = $2 and p.held;
