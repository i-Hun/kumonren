-- Preserve the original people and deadline. An unanswered question or an
-- unused automatic answer can still be decided by one of those people.
with question as (
  select request_id, state, decided_by, array_remove(approvers, $2::text) as humans
  from approvals.request
  where request_id = $1
  for update
), changed as (
  update approvals.request as r
  set approvers = q.humans,
    state = case when q.decided_by = $2 then 'open' else r.state end,
    decided_by = nullif(r.decided_by, $2),
    decided_at = case when q.decided_by = $2 then null else r.decided_at end
  from question as q
  where r.request_id = q.request_id
    and $2 = any (r.approvers)
    and q.state in ('open', 'approved')
    and cardinality(q.humans) > 0
)
select coalesce((select cardinality(humans) > 0 from question), false) as eligible;
