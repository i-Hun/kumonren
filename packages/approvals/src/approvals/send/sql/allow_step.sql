-- One call of a plan gets a yes of its own when its turn has come. The person said
-- yes to the whole plan, and that lasts as long as the question could.
insert into approvals.request (
  request_id,
  turn_id,
  tool,
  arguments,
  action_digest,
  approvers,
  state,
  decided_by,
  decided_at,
  created_at,
  expires_at
)
select
  $3,
  turn_id,
  $4,
  $5,
  $6,
  case when $7::boolean then array_remove(approvers, decided_by) else approvers end,
  case when $7 then 'open' else 'approved' end,
  case when $7 then null else decided_by end,
  case when $7 then null else decided_at end,
  created_at,
  decided_at + (expires_at - created_at)
from approvals.request
where request_id = $1 and turn_id = $2 and state = 'used'
  and clock_timestamp() < decided_at + (expires_at - created_at)
  and (not $7 or cardinality(array_remove(approvers, decided_by)) > 0)
on conflict (request_id) do nothing;
