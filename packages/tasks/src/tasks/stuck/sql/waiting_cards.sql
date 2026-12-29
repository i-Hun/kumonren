-- Independent waits; questions still have to be open in their owner package.
select t.task_id, o.session_id, t.claim_no,
  case when t.assignee = 'draft' then 'idea'
       when t.status = 'running' then 'question'
       else t.status end as event,
  coalesce(t.block_note, '') as note,
  coalesce(r.turn_id, '') as turn_id
from tasks.task t
join tasks.origin o on o.task_id = t.task_id
left join tasks.thread_run r on t.status = 'running'
  and r.task_id = t.task_id and r.claim_no = t.claim_no
where t.board_id = $1 and (
  (t.assignee = 'draft' and t.status in ('todo', 'ready')) or
  (t.assignee = 'agent' and (
    (t.status = 'blocked' and t.block_code is distinct from 'run_stopped'
      and t.block_code is distinct from 'agent_quarantined'
      and t.block_code is distinct from 'restored') or
    (t.status = 'running' and t.lease_until > clock_timestamp() and r.turn_id is not null) or
    (t.status = 'review' and t.review_required and not t.agent_review)
  ))
)
order by t.created_at, t.task_id;
