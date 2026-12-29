-- One proposal with its text, for the same people as in the list.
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
  p.decided_by,
  p.body
from skill_hub.proposal p
where p.id = $1
  and (
    p.scope = any($2)
    or (
      p.from_scope = any($2)
      and (
        p.scope = any($3)
        or (p.scope, p.name) in (
          select s.scope, s.name
          from skill_hub.shared s
          where s.with_scope = any($3)
        )
      )
    )
  );
