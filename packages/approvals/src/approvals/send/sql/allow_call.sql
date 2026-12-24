-- The yes for a list becomes a yes for one of its calls, of the same person. It
-- lasts as long as the question could.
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
  $2::text,
  turn_id,
  $3::text,
  $4::text,
  $5::text,
  approvers,
  'approved',
  decided_by,
  decided_at,
  created_at,
  clock_timestamp() + (expires_at - created_at)
from approvals.request
where request_id = $1;
