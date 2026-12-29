-- The complete log for one exact action and target, within the caller's view.
select
  id,
  actor,
  coalesce(on_behalf_of, '') as on_behalf_of,
  name,
  target,
  outcome,
  facts,
  created_at at time zone 'utc' as created_at
from audit.action
where name = $1 and target = $2 and actor = $3
  and on_behalf_of is not distinct from nullif($4, '') and outcome = $5
order by id desc;
