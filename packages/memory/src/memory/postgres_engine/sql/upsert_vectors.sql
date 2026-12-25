insert into memory.vector (record_id, scope, embedding)
select record_id, scope, embedding
from unnest($1::text[], $2::text[], $3::bytea[]) as new (record_id, scope, embedding)
on conflict (record_id) do update
set scope = excluded.scope, embedding = excluded.embedding;
