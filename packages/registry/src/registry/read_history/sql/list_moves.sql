-- Every move of every label of one record.
select
  label,
  move,
  version,
  moved_by,
  moved_at at time zone 'utc' as moved_at
from registry.resource_label
where scope = $1 and kind = $2 and name = $3 and scope = any($4)
order by label, move;
