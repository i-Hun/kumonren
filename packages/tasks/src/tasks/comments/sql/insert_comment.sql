with notify_origin as (
  insert into tasks.notice (task_id, claim_no, event, comment_id)
  select t.task_id, t.claim_no, 'question', $2 from tasks.task t
  join tasks.origin o on o.task_id = t.task_id
  where t.task_id = $1 and $4 = 'question'
  on conflict do nothing
)
insert into tasks.comment (
  task_id, comment_id, author, kind, body, turn_id, question_id
) values ($1, $2, $3, $4, $5, nullif($6, ''), nullif($7, ''))
on conflict do nothing;
