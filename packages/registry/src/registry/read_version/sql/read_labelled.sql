-- The version under a label. One statement, so a move at the same moment
-- gives the old version or the new one and never a mix.
select
  v.version,
  v.state,
  v.sha256,
  v.author,
  v.changed_by,
  v.changed_at at time zone 'utc' as changed_at,
  v.body
from registry.resource_version v
where v.scope = $1 and v.kind = $2 and v.name = $3 and v.scope = any($4)
  and v.version = (
    select l.version
    from registry.resource_label l
    where l.scope = $1 and l.kind = $2 and l.name = $3 and l.label = $5
    order by l.move desc
    limit 1
  );
