-- The texts of these tasks go. The cards stay on their board.
with claims as (
  update tasks.claim
  set result = case when result is not null then '[erased]' end,
    note = case when note is not null then '[erased]' end,
    owner_answer = case when owner_answer is not null then '[erased]' end,
    block_note = case when block_note is not null then '[erased]' end
  where task_id = any($1::text[])
),
cycles as (
  update tasks.cycle set gaps = null, output = null
  where task_id = any($1::text[])
)
update tasks.task
set title = '[erased]', body = '',
  block_note = case when block_note is not null then '[erased]' end
where task_id = any($1::text[]);
