-- Synchronize with the claim blocked on our audit counter, not a timer.
select pid from pg_stat_get_activity(null)
where pg_backend_pid() = any(pg_blocking_pids(pid))
limit 1;
