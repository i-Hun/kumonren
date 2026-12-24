update memory.index_state
set lease_holder = $1,
  lease_until = clock_timestamp() + make_interval(secs => $2)
where lease_until is null or lease_until < clock_timestamp()
returning engine, stage;
