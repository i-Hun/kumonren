-- One line, and whether the one before it is done. The first has none before.
select
  step.digest,
  step.wanted,
  coalesce(step.number = 1 or before.done_at is not null, false) as may_go,
  step.looks,
  coalesce(step.look_at > clock_timestamp(), false) as waits
from mcp_calls.step
left join mcp_calls.step before
  on before.turn_id = step.turn_id
  and before.list_id = step.list_id
  and before.number = step.number - 1
where step.turn_id = $1 and step.list_id = $2 and step.number = $3;
