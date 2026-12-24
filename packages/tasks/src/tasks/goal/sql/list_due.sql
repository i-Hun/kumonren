-- The ready cards whose start is due, on every board.
select t.board_id, t.task_id, p.start_at, p.start_by
from tasks.plan p
join tasks.task t on t.task_id = p.task_id
where p.start_at <= $1 and t.status = 'ready' and t.claim_no = p.start_claim
order by p.start_at, t.task_id
limit 100;
