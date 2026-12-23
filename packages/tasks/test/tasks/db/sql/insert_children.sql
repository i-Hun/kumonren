-- Many waiting children of one task at once, without a call for each.
with child as (
  insert into tasks.task (
    task_id, board_id, title, body, review_required, created_parents, status
  )
  select $1::text || '/' || number, $2::text, 'Title', '', false, '{}', 'todo'
  from generate_series(1, $3::int) as number
  returning task_id, board_id
)
insert into tasks.link (parent_id, child_id, board_id)
select $1::text, child.task_id, child.board_id
from child;
