select $1::int = any(pg_blocking_pids($2::int)) as blocked;
