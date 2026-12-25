-- The last change of the role of one person in every scope, and who made it.
select distinct on (scope) scope, role, changed_by, change
from rights.role_change
where person = $1
order by scope, change desc;
