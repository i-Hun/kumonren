-- Takes the sandbox that has waited longest for the end of work whose turn no
-- longer runs it. Every open operation there has to be older than $1 seconds:
-- a younger one may still end by itself, or is an earlier take. The new
-- operation keeps every other turn out while the sandbox is being stopped, also
-- if the old ones are reported finished meanwhile. Turn before operation, as
-- everywhere.
with stuck as (
  select o.sandbox_name, min(o.turn_id) as turn_id
  from sessions.sandbox_operation o
  join sessions.turn t on t.turn_id = o.turn_id
  where o.finished_at is null
  group by o.sandbox_name
  having bool_and(
    o.admitted_at < clock_timestamp() - make_interval(secs => $1::int)
    -- A lease that ended never lives again: the next claim has a new number. A
    -- turn that waits for a person has none.
    and (t.state <> 'running' or t.claim_number <> o.claim_number
      or t.lease_expires_at <= clock_timestamp())
  )
  order by min(o.admitted_at), o.sandbox_name
  limit 1
), parent as (
  select t.turn_id, t.session_id, stuck.sandbox_name
  from stuck
  join sessions.turn t on t.turn_id = stuck.turn_id
  for key share of t skip locked
), held as (
  -- Waits for a finish that is being written, and then finds nothing.
  select parent.turn_id, parent.sandbox_name, o.claim_number
  from parent
  join sessions.sandbox_operation o on o.sandbox_name = parent.sandbox_name
  where o.finished_at is null
  for update of o
), taken as (
  insert into sessions.sandbox_operation
    (operation_id, sandbox_name, turn_id, claim_number, action)
  select replace(gen_random_uuid()::text, '-', ''), held.sandbox_name,
    held.turn_id, min(held.claim_number), 'stop'
  from held
  group by held.sandbox_name, held.turn_id
  returning operation_id, sandbox_name, turn_id
)
select taken.operation_id, taken.sandbox_name, taken.turn_id, parent.session_id
from taken
join parent on parent.turn_id = taken.turn_id;
