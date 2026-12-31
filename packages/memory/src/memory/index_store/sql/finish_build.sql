update memory.index_state
set stage = 'ready'
where lease_holder = $1 and engine = $2 and stage = 'filling'
returning (select count(*) from memory.record where agent is null) as records;
