-- Every change of the roles in one scope.
select
  person,
  change,
  role,
  changed_by,
  changed_at at time zone 'utc' as changed_at
from rights.role_change
where scope = $1
order by person, change;
