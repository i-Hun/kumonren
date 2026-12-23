-- A second team with this name writes nothing.
insert into rights.scope (scope, created_by)
values ($1, $2)
on conflict (scope) do nothing;
