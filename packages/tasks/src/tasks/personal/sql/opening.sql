select c.opened, coalesce(r.session_id, '') as session_id, coalesce(r.turn_id, '') as turn_id
from tasks.claim c join tasks.task t on t.task_id = c.task_id
left join tasks.thread_run r on r.task_id = c.task_id and r.claim_no = c.claim_no
where t.board_id = $1 and t.task_id = $2 and c.claim_no = $3;
