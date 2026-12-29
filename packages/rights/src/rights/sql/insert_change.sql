-- An empty text means no role: the person is out.
insert into rights.role_change (scope, person, change, role, changed_by)
values ($1, $2, $3, nullif($4, ''), $5);
