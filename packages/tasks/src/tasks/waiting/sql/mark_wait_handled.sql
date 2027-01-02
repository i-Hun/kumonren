-- A receipt for the old wait must not mark a new wait on the same task.
update tasks.task t
set waiting_notified_at = clock_timestamp()
where t.task_id = $1 and t.board_id = $2 and t.claim_no = $3
  and (extract(epoch from t.waiting_since) * 1000000)::bigint = $4
  and t.board_id like 'team/%' and t.waiting_notified_at is null
  and tasks.person_wait(t) is not null
  and exists (select 1 from tasks.thread_run r
    where r.task_id = t.task_id and r.claim_no = t.claim_no and r.starter = $5);
