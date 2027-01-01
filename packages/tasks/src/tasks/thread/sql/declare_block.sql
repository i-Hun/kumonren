with locked as (
  select t.task_id, t.declared_turn, t.lease_until
  from tasks.task t
  where t.board_id = $1 and t.task_id = $2 and t.claim_no = $3
    and t.status = 'running' and t.lease_until > clock_timestamp()
    and exists (
      select 1
      from tasks.thread_run r
      where r.task_id = t.task_id and r.claim_no = t.claim_no and r.turn_id = $4
    )
  for update of t
), live as (
  -- The lease may have expired while waiting for the lock.
  select task_id, declared_turn
  from locked
  where lease_until > clock_timestamp()
), saved as (
  update tasks.task t
  set declared_turn = $4, declared_reason = $5
  from live
  where t.task_id = live.task_id and live.declared_turn is distinct from $4
  returning t.task_id
)
select task_id from saved
union all
select task_id from live where declared_turn = $4;
