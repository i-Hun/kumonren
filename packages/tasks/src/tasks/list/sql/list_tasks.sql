-- The full board follows manual positions. The short list stays chronological.
select
  task.task_id,
  task.title,
  task.body,
  task.card_model,
  task.chat_model,
  setting.model as board_model,
  claim.model,
  claim.model_source,
  (select count(*) from tasks.comment c where c.task_id = task.task_id) as comment_count,
  task.review_required,
  task.status,
  task.claim_no,
  coalesce(task.lease_until <= clock_timestamp(), false) as lease_expired,
  task.assignee,
  task.assignment_no,
  task.block_reason,
  task.block_note,
  task.block_code,
  array(
    select link.parent_id
    from tasks.link as link
    where link.child_id = task.task_id
    order by link.parent_id
  ) as parents,
  task.agent_review,
  task.priority
from tasks.task as task
left join tasks.board_model setting on setting.board_id = task.board_id
left join tasks.claim claim on claim.task_id = task.task_id and claim.claim_no = task.claim_no
where task.board_id = $1
order by
  task.status in ('done', 'cancelled'),
  case when $2::boolean then task.board_position end,
  case when task.status not in ('done', 'cancelled') then task.created_at end,
  task.created_at desc,
  task.task_id
limit case when not $2 then 100 end;
