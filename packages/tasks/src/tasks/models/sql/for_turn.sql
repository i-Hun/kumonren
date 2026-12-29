-- A turn may work on several cards. All its bindings must agree, including
-- the one for an expired lease that settlement has not yet recovered.
select distinct coalesce(case when r.review then coalesce(p.model, c.model) else c.model end, '') as model,
  case when r.review then 'review' else coalesce(p.purpose, 'card') end as purpose,
  case when r.review then coalesce(p.source, 'card')
       when p.model = c.model then p.source
       else coalesce(c.model_source, 'card') end as source
from (
  select task_id, claim_no, starter, false as review from tasks.thread_run where turn_id = $1
  union all
  select task_id, claim_no, null, true as review from tasks.claim
  where verification_turn = $1 or review_turn = $1
) r
join tasks.claim c on c.task_id = r.task_id and c.claim_no = r.claim_no
join tasks.task t on t.task_id = c.task_id
left join tasks.model_pin p on p.board_id = t.board_id and (
  (r.review and p.purpose = 'review' and p.operation =
    case when c.verification_turn = $1 then c.verification_session else c.review_session end)
  -- The board moves the run on recovery and resume. Only the worker
  -- continuing the first assignment inherits its purpose, not a new start.
  or (not r.review and p.purpose in ('subagent', 'specialist') and p.operation = c.task_id
      and (c.claim_no = 1 or c.worker_id = 'agent/' || r.starter || '/1'))
);
