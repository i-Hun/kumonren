-- One version in any state with its text.
select
  version,
  state,
  sha256,
  author,
  changed_by,
  changed_at at time zone 'utc' as changed_at,
  body
from registry.resource_version
where scope = $1 and kind = $2 and name = $3 and scope = any($4)
  and version = $5;
