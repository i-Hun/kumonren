-- The last change of the role of one person in one scope.
select change, role, changed_by
from rights.role_change
where scope = $1 and person = $2
order by change desc
limit 1;
