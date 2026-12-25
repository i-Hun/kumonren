delete from memory.vector where record_id = any($1::text[]);
