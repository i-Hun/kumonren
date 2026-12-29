-- The texts of these tasks go. The cards stay on their board.
with claims as (
  update tasks.claim
  set result = case when result is not null then '[erased]' end,
    note = case when note is not null then '[erased]' end,
    run_failure = null,
    block_note = case when block_note is not null then '[erased]' end,
    notice_code = null
  where task_id = any($1::text[])
),
cycles as (
  update tasks.cycle set gaps = null, output = null
  where task_id = any($1::text[])
),
handed as (
  delete from tasks.handed where task_id = any($1::text[])
),
tried as (
  delete from tasks.tried where task_id = any($1::text[])
)
update tasks.task
set title = '[erased]', body = '',
  -- A non-null version prevents even a delayed first pin after erasure.
  change_operation = null, change_standing = null, change_state = '', change_version = coalesce(change_version, 0),
  block_note = case when block_note is not null then '[erased]' end,
  block_code = null
where task_id = any($1::text[]);
