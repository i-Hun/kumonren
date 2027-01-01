-- The running tasks of one assignee on every board, oldest first: all of them,
-- or those with a goal.
select t.board_id, t.task_id
from tasks.task t
where t.status = 'running' and t.assignee = $1
  and (not $2::boolean or exists (
    select 1 from tasks.plan p where p.task_id = t.task_id and p.mode = 'goal'
  ))
order by t.created_at, t.task_id;
