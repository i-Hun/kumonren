-- A test writes a role without the rules of the module.
insert into rights.role_change (scope, person, change, role, changed_by)
values ($1, 'ann', 1, $2, 'test');
