-- After a lock this is its own statement, so that it sees what was written
-- while the lock was awaited. Squirrel has no timestamptz, hence the cast.
select
  version,
  state,
  sha256,
  author,
  changed_by,
  changed_at at time zone 'utc' as changed_at
from registry.resource_version
where scope = $1 and kind = $2 and name = $3 and scope = any($4)
order by version;
