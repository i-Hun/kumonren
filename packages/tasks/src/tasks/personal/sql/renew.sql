-- Only the very same still-running, bound attempt may bridge a hub outage. The
-- lease is written again only when less than half of it is left.
with run as (
  select t.task_id, t.lease_until
  from tasks.task t join tasks.thread_run r
    on r.task_id = t.task_id and r.claim_no = t.claim_no
  where t.task_id = $1 and t.status = 'running'
    and t.claim_no = $2 and t.assignee = 'agent' and t.board_id = 'person/' || r.starter
    and r.turn_id = $3
), renewed as (
  update tasks.task t set lease_until = clock_timestamp() + $4::int * interval '1 second'
  from run where t.task_id = run.task_id and t.status = 'running' and t.claim_no = $2
    and run.lease_until < clock_timestamp() + $4::int * interval '1 second' / 2
)
select task_id from run;
