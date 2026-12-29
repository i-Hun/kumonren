select record_id, version, refused from memory.index_change
where record_id = any($1::text[])
order by version;
