-- The parts of a project that never started or have failed, held for the
-- change. One that came back after an attempt goes on.
select t.task_id, t.claim_no
from tasks.plan_card p join tasks.task t on t.task_id = p.task_id
where t.board_id = $1 and p.project_id = $2 and p.task_id <> p.project_id
  and (t.status = 'blocked' or (t.status in ('todo', 'ready') and t.claim_no = 0))
order by t.task_id
for update of t;
