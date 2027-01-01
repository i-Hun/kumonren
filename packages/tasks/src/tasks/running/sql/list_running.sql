-- The running tasks of one assignee on every board, oldest first: all, or with
-- $3 those with a goal. `turn_id` is the turn of its run. It is empty where the
-- task has to be looked at whatever a turn does: none is bound, a review limits
-- the run, or less than half of a lease of $2 seconds is left.
select t.board_id, t.task_id,
  case
    when t.agent_review
      or t.lease_until < clock_timestamp() + $2::int * interval '1 second' / 2
    then ''
    else coalesce(r.turn_id, '')
  end as turn_id
from tasks.task t
left join tasks.thread_run r on r.task_id = t.task_id and r.claim_no = t.claim_no
where t.status = 'running' and t.assignee = $1
  and (not $3::boolean or exists (
    select 1 from tasks.plan p where p.task_id = t.task_id and p.mode = 'goal'
  ))
order by t.created_at, t.task_id;
