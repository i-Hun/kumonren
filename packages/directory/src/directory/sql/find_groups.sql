-- An empty value asks for nothing.
select
  g.id,
  g.name,
  coalesce(g.external_id, '') as external_id,
  coalesce(string_agg(m.entry_id, ' ' order by m.entry_id), '') as members
from directory.team_group g
left join directory.membership m on m.group_id = g.id
where ($1 = '' or g.id = $1)
  and ($2 = '' or lower(g.name) = lower($2))
  and ($3 = '' or g.external_id = $3)
group by g.id
order by g.created_at, g.id;
