update tasks.task
set
  status = 'running',
  claim_no = claim_no + 1,
  lease_until = clock_timestamp() + $2::int * interval '1 second'
where task_id = $1
returning claim_no;
