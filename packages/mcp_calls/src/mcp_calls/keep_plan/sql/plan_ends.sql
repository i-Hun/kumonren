-- How far each plan of a turn came, the oldest first. Lines go in order, so the
-- first one that is not done is the last that was tried.
select
  step.list_id,
  count(*)::integer as calls,
  count(step.done_at)::integer as done,
  coalesce(
    (array_agg(step.tool order by step.number)
      filter (where step.done_at is null))[1],
    ''
  ) as tool,
  coalesce(max(step.stopped), '') as stopped
from mcp_calls.step
where step.turn_id = $1
group by step.list_id
order by min(step.done_at), step.list_id;
