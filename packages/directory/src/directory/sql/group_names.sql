-- The groups of these people, one row for each membership.
select m.entry_id, g.name
from directory.membership m
join directory.team_group g on g.id = m.group_id
where m.entry_id = any($1::text[])
order by m.entry_id, g.name;
