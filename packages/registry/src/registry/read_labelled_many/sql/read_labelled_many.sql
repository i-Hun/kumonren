-- `read_labelled` for many records of one kind in one statement: the version
-- under a label of each wanted record that the caller may use, with its text.
select
  v.scope,
  v.name,
  v.version,
  v.state,
  v.sha256,
  v.author,
  v.changed_by,
  v.changed_at at time zone 'utc' as changed_at,
  v.body
from registry.resource_version v
where v.kind = $1
  and v.scope = any($2)
  and (v.scope, v.name) in (
    select wanted.scope, wanted.name
    from unnest($3::text[], $4::text[]) as wanted (scope, name)
  )
  and v.version = (
    select l.version
    from registry.resource_label l
    where l.scope = v.scope and l.kind = v.kind and l.name = v.name
      and l.label = $5
    order by l.move desc
    limit 1
  );
