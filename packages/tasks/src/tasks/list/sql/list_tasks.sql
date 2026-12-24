-- The tasks of one board: unfinished ones first, in the order of creation, then
-- done and cancelled ones, newest first. At most 100 rows.
select
  task.task_id,
  task.title,
  task.body,
  task.review_required,
  task.status,
  task.claim_no,
  task.assignee,
  task.assignment_no,
  task.block_reason,
  task.block_note,
  array(
    select link.parent_id
    from tasks.link as link
    where link.child_id = task.task_id
    order by link.parent_id
  ) as parents
from tasks.task as task
where task.board_id = $1
order by
  task.status in ('done', 'cancelled'),
  case when task.status not in ('done', 'cancelled') then task.created_at end,
  task.created_at desc,
  task.task_id
limit 100;
