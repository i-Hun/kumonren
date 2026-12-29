-- No row: the board has no such task. A task without an attempt gives one row
-- without a claim.
select
  claim.claim_no,
  claim.worker_id,
  claim.result,
  claim.note,
  claim.run_failure,
  claim.block_note,
  claim.notice_code,
  claim.owner_answer,
  claim.model,
  claim.verification_turn,
  claim.review_turn
from tasks.task as task
left join tasks.claim as claim on claim.task_id = task.task_id
where task.board_id = $1 and task.task_id = $2
order by claim.claim_no;
