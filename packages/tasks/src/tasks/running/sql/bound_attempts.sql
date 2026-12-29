-- One snapshot across the transition from scheduled to claimed. A deferred
-- start can already have a conversation before its first message or claim.
select t.board_id, t.task_id, p.start_claim + 1 as claim_no,
       p.start_by as starter, '' as worker_id
from tasks.plan p join tasks.task t on t.task_id = p.task_id
where t.board_id = any($1::text[]) and t.assignee = $2
  and t.status in ('todo', 'ready') and p.start_at is not null
  and t.claim_no = p.start_claim
union all
select t.board_id, t.task_id, t.claim_no, '', c.worker_id
from tasks.task t join tasks.claim c on c.task_id = t.task_id and c.claim_no = t.claim_no
where t.board_id = any($1::text[]) and t.assignee = $2 and t.status = 'running';
