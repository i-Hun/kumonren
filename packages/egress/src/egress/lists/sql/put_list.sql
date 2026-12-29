insert into egress.list (scope, hosts)
values ($1, $2)
on conflict (scope) do update
set hosts = excluded.hosts, changed_at = clock_timestamp();
