select g.name
from directory.membership m
join directory.team_group g on g.id = m.group_id
where m.entry_id = $1
order by g.name;
