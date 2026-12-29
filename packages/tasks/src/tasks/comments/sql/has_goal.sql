select exists (
  select 1 from tasks.plan where task_id = $1 and mode = 'goal'
) as has_goal;
