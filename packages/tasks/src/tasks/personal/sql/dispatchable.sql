-- A restart after the claim reuses its deterministic opening. A turn
-- that was already bound never gets a second opening, even after erasure.
select t.board_id, t.task_id, t.claim_no, t.status,
  -- The owner once put the card back to work: the retries after it are theirs too.
  exists (select 1 from tasks.claim a where a.task_id = t.task_id
    and a.owner_answer in ('unblocked', 'sent_back')) as returned
from tasks.task t left join tasks.claim c on c.task_id = t.task_id and c.claim_no = t.claim_no
left join tasks.board_model b on b.board_id = t.board_id
where t.board_id like 'person/%' and t.assignee = 'agent'
  -- The review step starts a returned card, and a stopped one stays stopped.
  and not (t.agent_review and (t.review_stop is not null
    or coalesce(c.owner_answer, '') = 'sent_back'))
  and not exists (select 1 from tasks.plan_card p where p.task_id = t.task_id and p.held)
  and (
  -- An erased card has no work left.
  (t.status = 'ready' and not (t.title = '[erased]' and t.body = '')
    and coalesce(t.card_model, b.model, t.chat_model) is not null)
  or (t.status = 'running' and not c.opened and c.worker_id = 'agent/' || substr(t.board_id, 8))
)
-- A card waits until its time.
and not exists (
  select 1 from tasks.plan p
  where p.task_id = t.task_id
    and p.start_at > extract(epoch from clock_timestamp())
)
order by t.priority desc, t.board_position, t.created_at, t.task_id;
