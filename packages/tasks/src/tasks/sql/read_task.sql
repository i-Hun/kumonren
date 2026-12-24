-- After a lock this is its own statement, so that the state and the clock are
-- read when the wait is over.
select
  task.title,
  task.body,
  task.review_required,
  task.created_parents,
  task.assignee,
  task.assignment_no,
  task.created_assignee,
  coalesce(
    task.created_review_required, task.review_required
  ) as created_review_required,
  task.status,
  task.claim_no,
  coalesce(task.lease_until <= clock_timestamp(), false) as lease_expired,
  -- A second read of the clock: the lease may have ended since the first one.
  greatest(
    floor(extract(epoch from task.lease_until - clock_timestamp())), 0
  )::int as seconds_left,
  task.block_reason,
  task.block_note,
  array(
    select link.parent_id
    from tasks.link as link
    where link.child_id = task.task_id
    order by link.parent_id
  ) as parents,
  exists (
    select 1
    from tasks.link as link
    join tasks.task as parent on parent.task_id = link.parent_id
    where link.child_id = task.task_id and parent.status <> 'done'
  ) as unfinished_parents
from tasks.task as task
where task.board_id = $1 and task.task_id = $2;
