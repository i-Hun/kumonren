select record_id, author, source_id, text,
  created_at at time zone 'utc' as created_at,
  updated_at at time zone 'utc' as updated_at
from memory.record
where team = $1
order by created_at, record_id;
