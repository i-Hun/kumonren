-- The server drops a silent peer after about 25 seconds, also while an answer
-- to it waits to be acknowledged. A Unix socket ignores these.
select set_config('tcp_keepalives_idle', '10', false) as idle,
       set_config('tcp_keepalives_interval', '5', false) as probe_interval,
       set_config('tcp_keepalives_count', '3', false) as probes,
       set_config('tcp_user_timeout', '25000', false) as unacknowledged;
