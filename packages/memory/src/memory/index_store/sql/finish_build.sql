update memory.index_state
set ready = true
where lease_holder = $1 and engine = $2
returning (select count(*) from memory.record) as records;
