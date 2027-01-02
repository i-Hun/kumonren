-- Recent waits and the starter of each current attempt, oldest first.
select t.task_id, t.board_id, t.title, t.status, r.starter,
  (extract(epoch from t.waiting_since) * 1000000)::bigint as since
from tasks.task t
join tasks.thread_run r on r.task_id = t.task_id and r.claim_no = t.claim_no
where t.board_id like 'team/%'
  and t.waiting_since > statement_timestamp() - interval '1 day'
  and tasks.person_wait(t) is not null
order by t.waiting_since, t.task_id;
