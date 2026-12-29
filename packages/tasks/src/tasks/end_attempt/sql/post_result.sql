-- A previous hub may have committed the reply before finishing. Only an
-- identical post for this turn can be kept in place of the new one.
with added as (
  insert into tasks.comment (task_id, comment_id, author, kind, body, turn_id)
  values ($1, $2, 'agent', 'agent', $3, $4)
  on conflict do nothing
  returning comment_id
)
select exists (select 1 from added) as posted, exists (
  select 1 from tasks.comment
  where task_id = $1 and comment_id = $2 and author = 'agent' and kind = 'agent'
    and body = $3 and turn_id = $4
) as repeated;
