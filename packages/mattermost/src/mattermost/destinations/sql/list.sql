-- An empty id or team stands for any.
select d.id, d.surface, d.room_id, d.root_id, d.team_id,
  coalesce(r.name, '') as room_name
from mattermost.destination d
left join mattermost.room r on r.room_id = d.room_id and r.surface = d.surface
where ($1 = '' or d.id = $1) and ($2 = '' or d.team_id = $2)
order by d.created_at, d.id;
