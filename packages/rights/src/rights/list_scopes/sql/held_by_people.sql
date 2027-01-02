-- The active roles in one row per person who has any.
select latest.person,
       coalesce(array_agg(latest.scope order by latest.scope), '{}') as scopes,
       coalesce(array_agg(latest.role order by latest.scope), '{}') as roles
from (
  select distinct on (person, scope) person, scope, role
  from rights.role_change
  where person = any($1::text[])
  order by person, scope, change desc
) latest
where latest.role is not null
group by latest.person;
