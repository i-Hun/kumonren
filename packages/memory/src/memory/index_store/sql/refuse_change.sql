-- A record that changed again is another question to the engine.
update memory.index_change set refused = true
where record_id = $1 and version = $2;
