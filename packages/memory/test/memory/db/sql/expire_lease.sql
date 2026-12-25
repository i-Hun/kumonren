update memory.index_state
set lease_until = clock_timestamp() - interval '1 second'
where lease_until is not null;
