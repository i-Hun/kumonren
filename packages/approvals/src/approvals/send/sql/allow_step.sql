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
  approvers,
  'approved',
  decided_by,
  decided_at,
  created_at,
  decided_at + (expires_at - created_at)
from approvals.request
where request_id = $1 and turn_id = $2 and state = 'used'
  and clock_timestamp() < decided_at + (expires_at - created_at)
on conflict (request_id) do nothing;
