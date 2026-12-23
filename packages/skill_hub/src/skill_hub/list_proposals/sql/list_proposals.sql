-- Proposals to skills of the scopes $1, and those that these scopes sent while
-- one of the scopes $2 may still use the skill.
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
  or (
    p.from_scope = any($1)
    and (
      p.scope = any($2)
      or (p.scope, p.name) in (
        select s.scope, s.name
        from skill_hub.shared s
        where s.with_scope = any($2)
      )
    )
  )
order by p.proposed_at, p.id;
