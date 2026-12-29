-- A transaction-local label also covers jobs inserted on this connection.
select jobs.fence(set_config('application_name', 'kumonren:' || $1::bigint, true))
       = pg_backend_pid() as holder;
