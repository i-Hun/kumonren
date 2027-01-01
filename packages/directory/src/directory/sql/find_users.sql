-- A page of those that the directory has now. An empty value or list asks for
-- nothing.
select
  id,
  user_name,
  coalesce(external_id, '') as external_id,
  coalesce(subject, '') as subject,
  name,
  active,
  shut
from directory.entry
where not removed
  and ($1::text[] = '{}' or id = any($1))
  and ($2 = '' or lower(user_name) = lower($2))
  and ($3 = '' or external_id = $3)
order by created_at, id
offset $4 limit $5;
