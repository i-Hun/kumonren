-- Observe the other transaction at our lock before committing this one.
select pid from pg_stat_get_activity(null)
where pg_backend_pid() = any(pg_blocking_pids(pid))
limit 1;
