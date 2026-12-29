-- The newest first.
select id, scope, kind, skills, state,
  report::text as report,
  changes::text as changes,
  model,
  started_at at time zone 'utc' as started_at
from skill_hub.curator_run
where scope = any($1::text[])
order by started_at desc, id
limit $2;
