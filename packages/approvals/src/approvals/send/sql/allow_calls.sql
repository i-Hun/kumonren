-- The yes for a list becomes a yes for each of its calls, of the same person. It
-- lasts as long as the question could. One statement, because a transaction has
-- five seconds and a list may have a thousand calls.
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
  call.id,
  turn_id,
  call.tool_name,
  call.input,
  call.digest,
  approvers,
  'approved',
  decided_by,
  decided_at,
  created_at,
  clock_timestamp() + (expires_at - created_at)
from approvals.request
cross join unnest($2::text[], $3::text[], $4::text[], $5::text[])
  as call (id, tool_name, input, digest)
where request_id = $1;
