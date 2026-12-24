select record_id, person, team, author, source_id, turn_id, text,
  created_at at time zone 'utc' as created_at,
  updated_at at time zone 'utc' as updated_at
from memory.record
where record_id = any($1::text[])
  and coalesce(team, 'person/' || person) = any($2::text[]);
