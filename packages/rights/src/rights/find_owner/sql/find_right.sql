-- The owner, team and active roles in one row to avoid a socket read per role.
select
  coalesce(s.person, $2::text) as person,
  s.team,
  held.scopes,
  held.roles
from (values (1)) one
left join rights.session s on s.session_id = $1
cross join lateral (
  select
    coalesce(array_agg(latest.scope order by latest.scope), '{}') as scopes,
    coalesce(array_agg(latest.role order by latest.scope), '{}') as roles
  from (
    select distinct on (r.scope) r.scope, r.role
    from rights.role_change r
    where r.person = coalesce(s.person, $2::text)
    order by r.scope, r.change desc
  ) latest
  where latest.role is not null
) held;
