-- The newest version of every record of these scopes, whatever its state.
select
  v.scope,
  v.name,
  v.version,
  v.state,
  v.sha256,
  v.author,
  v.changed_by,
  v.changed_at at time zone 'utc' as changed_at
from registry.resource_version v
where v.kind = $1
  and v.scope = any($2)
  and not exists (
    select 1
    from registry.resource_version later
    where later.scope = v.scope and later.kind = v.kind
      and later.name = v.name and later.version > v.version
  )
order by v.scope, v.name;
