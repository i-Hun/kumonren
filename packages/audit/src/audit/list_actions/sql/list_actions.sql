-- The time is cast as in `list_events`: squirrel has no timestamptz.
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
where id > $1
order by id
limit $2;
