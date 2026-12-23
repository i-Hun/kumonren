-- The last change of the role of one person in every scope. No role: out.
select distinct on (scope) scope, role
from rights.role_change
where person = $1
order by scope, change desc;
