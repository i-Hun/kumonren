-- Also one that was removed before anybody signed in. No row when it was known
-- already, or the directory does not know the person. `before` is who it meant
-- until now: what the directory decided about them does not pass on.
update directory.entry as entry
set subject = $2, shut = entry.shut and previous.subject is null
from (
  select id, subject from directory.entry where lookup = $1 for update
) as previous
where entry.id = previous.id and entry.subject is distinct from $2
returning coalesce(previous.subject, '') as before;
