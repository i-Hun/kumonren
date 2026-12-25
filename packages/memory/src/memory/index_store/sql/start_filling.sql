update memory.index_state
set stage = 'filling'
where lease_holder = $1 and engine = $2 and stage = 'empty';
