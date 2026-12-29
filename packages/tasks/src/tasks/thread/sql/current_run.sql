select r.claim_no, r.session_id, r.turn_id, r.starter
from tasks.thread_run r join tasks.task t on t.task_id = r.task_id and t.claim_no = r.claim_no
where t.status = 'running' and t.lease_until > clock_timestamp()
  and t.board_id = $1 and t.task_id = $2;
