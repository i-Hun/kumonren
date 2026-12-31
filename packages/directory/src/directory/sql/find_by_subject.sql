-- Who of those that the directory has now signs in as this subject.
select
  id,
  user_name,
  coalesce(external_id, '') as external_id,
  coalesce(subject, '') as subject,
  name,
  active,
  shut
from directory.entry
where subject = $1 and not removed;
