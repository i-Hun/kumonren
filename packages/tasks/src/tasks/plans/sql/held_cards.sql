select p.project_id, left(project.title, 512) as title, p.task_id
from tasks.plan_card p
join tasks.task t on t.task_id = p.task_id
join tasks.task project on project.task_id = p.project_id
where t.board_id = $1 and p.held and t.status not in ('done', 'cancelled')
order by project.created_at, p.project_id, t.created_at, p.task_id;
