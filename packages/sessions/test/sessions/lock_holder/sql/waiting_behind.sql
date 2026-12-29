-- A second waiter can be blocked by the holder or by the first waiter's tuple lock.
select pid from pg_stat_get_activity(null)
where pid <> $1
  and pg_backend_pid() = any(pg_blocking_pids($1))
  and pg_blocking_pids(pid) && array[pg_backend_pid(), $1]
limit 1;
