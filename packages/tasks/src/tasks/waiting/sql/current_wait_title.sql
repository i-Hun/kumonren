-- Recheck the selected attempt, entry and starter after the poller's lease renewal.
select t.title
from tasks.task t
join tasks.thread_run r on r.task_id = t.task_id and r.claim_no = t.claim_no
where t.task_id = $1 and t.board_id = $2 and t.claim_no = $3
  and (extract(epoch from t.waiting_since) * 1000000)::bigint = $4
  and r.starter = $5
  and t.board_id like 'team/%' and t.waiting_notified_at is null
  and tasks.person_wait(t) is not null;
