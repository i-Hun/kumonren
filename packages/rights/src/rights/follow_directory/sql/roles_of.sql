-- The last change of the role of these people in every scope, and who made it.
select distinct on (person, scope) person, scope, role, changed_by, change
from rights.role_change
where person = any($1::text[])
order by person, scope, change desc;
