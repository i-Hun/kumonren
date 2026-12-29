update tasks.task
set
  status = 'running',
  board_position = case when status = 'running' then board_position end,
  claim_no = claim_no + 1,
  -- Fence the previous attempt, including a new claim by the same worker.
  -- An unpinned task keeps its null version.
  change_version = change_version + 1,
  lease_until = clock_timestamp() + $2::int * interval '1 second'
where task_id = $1
returning claim_no;
