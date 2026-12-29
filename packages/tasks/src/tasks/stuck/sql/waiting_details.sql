-- Match active questions to their first posting and exclude occurrences
-- already handed over. Old digests matter only if the agent acted.
with candidates as (
  select t.task_id, coalesce(posted.comment_id, '') as comment_id, t.claim_no
  from unnest($2::text[], $3::text[]) requested(task_id, question_id)
  join tasks.task t on t.board_id = $1 and t.task_id = requested.task_id
  left join lateral (
    select c.comment_id from tasks.comment c
    where c.task_id = t.task_id and c.kind = 'question'
      and c.question_id = requested.question_id
    order by c.position limit 1
  ) posted on requested.question_id <> ''
  where requested.question_id = '' or posted.comment_id is not null
), unhanded as materialized (
  select c.task_id, c.comment_id,
    array(
      select h.reason_digest from tasks.handed h where h.task_id = c.task_id
        and exists (select 1 from tasks.tried d where d.task_id = c.task_id)
    ) as digests
  from candidates c
  where not exists (
    select 1 from tasks.handed h
    where h.task_id = c.task_id and h.claim_no = c.claim_no and h.comment_id = c.comment_id
  )
)
select u.task_id, u.comment_id, u.digests,
  case when cardinality(u.digests) > 0 then coalesce((
    select a.result from tasks.claim a where a.task_id = u.task_id and a.result is not null
    order by a.claim_no desc limit 1
  ), '') else '' end as last_result,
  case when cardinality(u.digests) > 0 then array(
    select c.comment_id || '/' || c.version::text from tasks.comment c
    where c.task_id = u.task_id and c.kind in ('person', 'answer') order by c.position
  ) else array[]::text[] end as said
from unhanded u;
