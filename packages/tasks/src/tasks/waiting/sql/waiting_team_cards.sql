-- Unhandled waits and the starter of each current attempt, oldest first.
select t.task_id, t.board_id, t.status, r.starter, t.claim_no,
  (extract(epoch from t.waiting_since) * 1000000)::bigint as since
from tasks.task t
join tasks.thread_run r on r.task_id = t.task_id and r.claim_no = t.claim_no
where t.board_id like 'team/%' and t.assignee = 'agent'
  and t.status in ('blocked', 'review')
  and t.waiting_since is not null and t.waiting_notified_at is null
  and tasks.person_wait(t) is not null
order by t.waiting_since, t.task_id;
