-- A single snapshot. Read claims and cycles separately so that several cycles
-- of one claim never multiply its answer. Newest first within each task so
-- that its final claim opens the group.
with period as (
  select ($2::text || '-01')::date::timestamp as first_day
), completed as (
  select task.task_id, task.claim_no,
    floor(extract(epoch from task.completed_at - task.created_at))::bigint as seconds
  from tasks.task as task
  join tasks.claim as last_claim
    on last_claim.task_id = task.task_id and last_claim.claim_no = task.claim_no
  cross join period
  where task.board_id = $1 and task.status = 'done'
    and task.completed_at >= period.first_day at time zone 'UTC'
    and task.completed_at < (period.first_day + interval '1 month') at time zone 'UTC'
    and last_claim.outcome = 'finished'
    -- The importer closes already completed cards under the card id itself.
    and not (task.task_id like 'import-%' and last_claim.claim_key = task.task_id)
)
select c.task_id, c.seconds, claim.claim_no, claim.worker_id,
  coalesce(claim.owner_answer, '') as owner_answer, coalesce(claim.model, '') as model,
  coalesce(claim.verification_turn, '') as verification_turn,
  coalesce(claim.review_turn, '') as review_turn, false as is_cycle,
  0 as cycle_no, '' as session_id, 0 as message_sequence, '' as turn_id
from completed as c
join tasks.claim as claim on claim.task_id = c.task_id and claim.claim_no <= c.claim_no
union all
select c.task_id, c.seconds, cycle.claim_no, '', '', '', '', '', true,
  cycle.cycle_no, cycle.session_id,
  coalesce(cycle.message_sequence, 0), coalesce(cycle.turn_id, '')
from completed as c
join tasks.cycle as cycle on cycle.task_id = c.task_id and cycle.claim_no <= c.claim_no
order by task_id desc, is_cycle, claim_no desc, cycle_no desc;
