select p.project_id, p.held
from tasks.plan_card p join tasks.task t on t.task_id = p.task_id
where t.board_id = $1 and p.task_id = $2;
