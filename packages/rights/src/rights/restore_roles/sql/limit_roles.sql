-- Withdraws every role that is not among the kept ones, and lowers a lead or an
-- operator who is kept as less. Nothing is granted or raised.
insert into rights.role_change (scope, person, change, role, changed_by)
select r.scope, r.person, r.change + 1,
  case
    when k.role = 'member' and r.scope <> 'company' then k.role
    when k.role in ('auditor', 'operator') and r.scope = 'company' then k.role
  end,
  $4::text
from rights.role_change r
left join unnest($1::text[], $2::text[], $3::text[]) as k(scope, person, role)
  on k.scope = r.scope and k.person = r.person
where r.role is not null
  and not exists (
    select 1
    from rights.role_change later
    where later.scope = r.scope and later.person = r.person
      and later.change > r.change
  )
  and (
    k.role is null
    or (r.role = 'lead' and k.role <> 'lead')
    or (r.role = 'operator' and k.role = 'auditor')
  )
returning scope, person, coalesce(role, '') as role;
