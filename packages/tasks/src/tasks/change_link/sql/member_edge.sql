-- Whether the child is a project and the parent one of its parts that is not
-- cancelled. Such a link lasts as long as the part does.
select exists(
  select 1 from tasks.plan_card p join tasks.task t on t.task_id = p.task_id
  where p.task_id = $1 and p.project_id = $2 and p.task_id <> p.project_id
    and t.status <> 'cancelled'
) as member;
