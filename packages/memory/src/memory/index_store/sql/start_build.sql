update memory.index_state
set engine = $2, stage = 'empty'
where lease_holder = $1;
