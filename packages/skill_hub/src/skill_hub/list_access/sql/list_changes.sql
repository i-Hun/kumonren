-- Every change of the access to one skill.
select
  with_scope,
  change,
  given,
  changed_by,
  changed_at at time zone 'utc' as changed_at
from skill_hub.access
where scope = $1 and name = $2
order by with_scope, change;
