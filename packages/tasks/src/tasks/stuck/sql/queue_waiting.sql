-- A stale offer must not enqueue a changed claim, origin or kind of wait.
-- Delivery continues to recheck questions and settings under their own rules.
insert into tasks.notice (task_id, claim_no, event, comment_id)
select t.task_id, t.claim_no, q.event, q.comment_id
from unnest($2::text[], $3::int[], $4::text[], $5::text[], $6::text[])
  q(task_id, claim_no, event, comment_id, session_id)
join tasks.task t on t.task_id = q.task_id and t.claim_no = q.claim_no and t.board_id = $1
join tasks.origin o on o.task_id = t.task_id and o.session_id = q.session_id
where (case q.event
  when 'idea' then t.assignee = 'draft' and t.status in ('todo', 'ready')
  when 'blocked' then t.assignee = 'agent' and t.status = 'blocked'
    and t.block_code is distinct from 'run_stopped'
    and t.block_code is distinct from 'agent_quarantined'
    and t.block_code is distinct from 'restored'
  when 'review' then t.assignee = 'agent' and t.status = 'review'
    and t.review_required and not t.agent_review
  when 'question' then t.assignee = 'agent' and t.status = 'running'
    and t.lease_until > clock_timestamp() and exists (
      select 1 from tasks.thread_run r join tasks.comment c
        on c.task_id = r.task_id and c.turn_id = r.turn_id
      where r.task_id = t.task_id and r.claim_no = t.claim_no
        and c.kind = 'question' and c.comment_id = q.comment_id
    )
  else false end)
  and not exists (
    select 1 from tasks.handed h
    where h.task_id = t.task_id and h.claim_no = t.claim_no and h.comment_id = q.comment_id
  )
order by t.task_id
for no key update of t
on conflict (task_id, claim_no, event, comment_id) do nothing
returning task_id;
