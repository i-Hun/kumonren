select record_id, scope, embedding from memory.vector
where scope = any($1::text[]);
