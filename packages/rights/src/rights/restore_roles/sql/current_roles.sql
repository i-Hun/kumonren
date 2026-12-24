-- The role that every person has now, by scope and person.
select r.scope, r.person, r.role
from rights.role_change r
where r.role is not null
  and not exists (
    select 1
    from rights.role_change later
    where later.scope = r.scope and later.person = r.person
      and later.change > r.change
  )
order by r.scope, r.person;
