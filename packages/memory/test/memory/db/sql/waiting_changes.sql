select record_id from memory.index_change
where record_id = any($1::text[]);
