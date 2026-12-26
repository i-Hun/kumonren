-- Whose conversation a session is, its team, and the role that this person has
-- now in every scope: one row for each scope, or one without a scope. A session
-- that nobody started here belongs to the person $2 and to no team.
select
  coalesce(s.person, $2::text) as person,
  s.team,
  held.scope,
  held.role
from (values (1)) one
left join rights.session s on s.session_id = $1
left join lateral (
  select distinct on (r.scope) r.scope, r.role
  from rights.role_change r
  where r.person = coalesce(s.person, $2::text)
  order by r.scope, r.change desc
) held on true;
