update memory.index_state
set lease_holder = null, lease_until = null
where lease_holder = $1;
