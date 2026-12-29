-- The cards whose start is due, on every board, the most urgent first: ready ones, and those that a hub
-- claimed for the schedule and did not finish to start. Those that did not start
-- at the last try come last within their priority, the one tried longest ago first.
select t.board_id, t.task_id, p.start_at, p.start_by, p.start_claim
from tasks.plan p
join tasks.task t on t.task_id = p.task_id
-- A personal card is dispatched with the other cards of its board.
where t.board_id like 'team/%' and p.start_at <= $1 and (
  (t.status = 'ready' and t.claim_no = p.start_claim)
  or (t.status = 'running' and t.claim_no = p.start_claim + 1)
)
order by t.priority desc, coalesce(p.start_tried, 0), p.start_at, t.task_id
limit 100;
