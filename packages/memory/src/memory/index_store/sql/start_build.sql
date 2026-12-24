update memory.index_state
set engine = $2, ready = false
where lease_holder = $1;
