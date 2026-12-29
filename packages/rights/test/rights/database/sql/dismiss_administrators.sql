-- The tests share one company: each starts without an administrator.
insert into rights.role_change (scope, person, change, role, changed_by)
select r.scope, r.person, max(r.change) + 1, null, 'test'
from rights.role_change r
where r.scope = 'company'
group by r.scope, r.person;
