-- A record that changed again has another version and stays.
delete from memory.index_change as change
using unnest($1::text[], $2::bigint[]) as done (record_id, version)
where change.record_id = done.record_id and change.version = done.version;
