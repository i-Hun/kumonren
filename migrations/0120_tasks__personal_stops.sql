-- Owner: packages/tasks. A stop follows the exact opening, not its conversation.
alter table tasks.thread_run add column stop_pending_at timestamptz;

-- Old hubs may have committed cancellation without reaching the session.
update tasks.thread_run r set stop_pending_at = now()
from tasks.task t join tasks.claim c on c.task_id = t.task_id and c.claim_no = t.claim_no
where r.task_id = t.task_id and r.claim_no = t.claim_no
  and t.status = 'cancelled' and t.assignee = 'agent' and t.board_id = 'person/' || r.starter
  and c.opened and c.outcome = 'cancelled' and c.worker_id = 'agent/' || r.starter;

create index personal_stops on tasks.thread_run (stop_pending_at, task_id)
  where stop_pending_at is not null;
