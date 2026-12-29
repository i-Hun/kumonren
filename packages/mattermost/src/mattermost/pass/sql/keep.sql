-- Runs the lease from now again, while nobody else has taken it.
update mattermost.pass
set until = clock_timestamp() + make_interval(secs => $2::int / 1000.0)
where holder = $1
returning holder;
