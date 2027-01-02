-- Who has a role now that may write in this scope.
select person
from (
  select distinct on (person) person, role
  from rights.role_change
  where scope = $1
  order by person, change desc
) latest
where role in ('member', 'lead')
order by person;
