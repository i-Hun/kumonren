-- Who is an administrator now.
select a.person
from rights.role_change a
where a.scope = 'company'
  and a.role = 'lead'
  and not exists (
    select 1
    from rights.role_change later
    where later.scope = a.scope and later.person = a.person
      and later.change > a.change
  )
order by a.person;
