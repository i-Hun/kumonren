-- Conversations without an owner belong to the local user under their id.
select chosen.id as session_id, coalesce(s.person, $2::text) as person,
       coalesce(s.team, '') as scope, coalesce(s.name, chosen.id) as name
from unnest($1::text[]) as chosen(id)
left join rights.session s on s.session_id = chosen.id;
