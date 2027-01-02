-- The active roles of one person in one row.
select
  coalesce(array_agg(latest.scope order by latest.scope), '{}') as scopes,
  coalesce(array_agg(latest.role order by latest.scope), '{}') as roles
from (
  select distinct on (scope) scope, role
  from rights.role_change
  where person = $1
  order by scope, change desc
) latest
where latest.role is not null;
