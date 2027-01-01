-- The last change of the role of each of these people in every scope. No role:
-- out.
select distinct on (person, scope) person, scope, role
from rights.role_change
where person = any($1::text[])
order by person, scope, change desc;
