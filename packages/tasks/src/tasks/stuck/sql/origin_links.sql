-- Take the same first binding as task_of, then walk only reachable sessions.
-- UNION visits each session once, including in a cycle.
with recursive links(session_id, origin) as (
  select null::text, unnest($2::text[])
  union
  select l.origin, o.session_id
  from links l
  join lateral (
    select r.task_id from tasks.thread_run r
    join tasks.task t on t.task_id = r.task_id and t.board_id = $1
    where r.session_id = l.origin
    order by r.claim_no limit 1
  ) bound on true
  join tasks.origin o on o.task_id = bound.task_id
)
select coalesce(session_id, '') as session_id, coalesce(origin, '') as origin
from links where session_id is not null;
