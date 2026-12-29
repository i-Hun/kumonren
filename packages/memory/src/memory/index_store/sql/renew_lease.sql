update memory.index_state
set lease_until = clock_timestamp() + make_interval(secs => $2)
where lease_holder = $1;
