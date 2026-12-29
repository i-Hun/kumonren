-- The version under this label of every record that the caller may use: all
-- records of whole scopes, and single records of other scopes.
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
  and (
    v.scope = any($2)
    or (v.scope, v.name) in (
      select single.scope, single.name
      from unnest($3::text[], $4::text[]) as single (scope, name)
    )
  )
  and v.version = (
    select l.version
    from registry.resource_label l
    where l.scope = v.scope and l.kind = v.kind and l.name = v.name
      and l.label = $5
    order by l.move desc
    limit 1
  )
order by v.scope, v.name;
