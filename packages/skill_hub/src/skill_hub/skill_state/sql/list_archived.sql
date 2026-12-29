-- The skills of these scopes that are archived now.
select scope, name, run_id, changed_by,
  changed_at at time zone 'utc' as changed_at
from (
  select distinct on (scope, name) *
  from skill_hub.archive
  where scope = any($1::text[])
  order by scope, name, change desc
) as last
where archived
order by scope, name;
