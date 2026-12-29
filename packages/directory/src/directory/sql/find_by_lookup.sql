-- Also one that was removed.
select
  id,
  user_name,
  coalesce(external_id, '') as external_id,
  coalesce(subject, '') as subject,
  name,
  active,
  shut,
  removed
from directory.entry
where lookup = $1;
