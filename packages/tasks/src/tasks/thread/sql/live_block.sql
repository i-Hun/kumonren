select coalesce(t.declared_turn = r.turn_id, false) as blocked
from tasks.thread_run r join tasks.task t on t.task_id = r.task_id and t.claim_no = r.claim_no
where t.board_id = $1 and r.session_id = $2 and r.turn_id = $3 and r.starter = $4
  and t.assignee = 'agent' and t.status = 'running'
  and (t.declared_turn = r.turn_id or t.lease_until > clock_timestamp());
