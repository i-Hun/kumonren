-- Holds the entry of this record: a change of the record waits for it.
select record_id from memory.index_change where record_id = $1 for update;
