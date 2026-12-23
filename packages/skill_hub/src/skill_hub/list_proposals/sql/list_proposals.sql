-- Proposals to skills of these scopes, and those that these scopes sent and
-- whose skill they may still use.
select
  p.id,
  p.scope,
  p.name,
  p.from_scope,
  p.base,
  p.sha256,
  p.note,
  p.proposed_by,
  p.proposed_at at time zone 'utc' as proposed_at,
  p.version,
  p.answer,
  p.decided_by
from skill_hub.proposal p
where p.scope = any($1)
  or (p.scope, p.name, p.from_scope) in (
    select s.scope, s.name, s.with_scope
    from skill_hub.shared s
    where s.with_scope = any($1)
  )
order by p.proposed_at, p.id;
