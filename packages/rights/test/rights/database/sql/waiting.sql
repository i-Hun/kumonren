-- Synchronize with the change that waits for our lock, not with a timer.
select pid from pg_stat_get_activity(null)
where pg_backend_pid() = any(pg_blocking_pids(pid))
limit 1;
