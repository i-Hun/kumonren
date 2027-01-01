-- Lock the trigger before its run. A stale worker must not pause a trigger
-- after the run was already stopped by a revision or an ordinary pause. One
-- with nothing left to start stays as it is: it can still be run by hand.
with locked as (
  select id from triggers.trigger
  where id = $1 and person_id = $2 and removed_at is null
  for update
), refused as (
  update triggers.run
  set state = 'refused', ended_at = now(), note = $4
  from locked
  where trigger_id = locked.id and slot = $3 and state = 'due'
  returning trigger_id
), paused as (
  update triggers.trigger
  set paused = true
  from refused
  where id = refused.trigger_id and $3 >= 0
    and (next_at is not null or check_kind is not null)
)
select trigger_id from refused;
