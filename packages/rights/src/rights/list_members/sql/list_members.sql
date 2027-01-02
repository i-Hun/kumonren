-- Everybody who has or had a role in one scope, and whether they have one now.
select distinct on (person) person, role is not null as is_member
from rights.role_change
where scope = $1
order by person, change desc;
