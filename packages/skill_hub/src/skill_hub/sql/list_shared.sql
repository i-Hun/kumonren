-- Skills of other scopes that one of these scopes may use now, and, marked,
-- the archived ones among all that these scopes may use. One statement, because
-- every list asks. Squirrel takes a column of a view for one that may be null,
-- so the names come from the table.
with shared as (
  select distinct a.scope, a.name
  from skill_hub.access a
  join skill_hub.shared s
    on s.scope = a.scope and s.name = a.name and s.with_scope = a.with_scope
  where s.with_scope = any($1)
),
latest as (
  select distinct on (scope, name) scope, name, archived
  from skill_hub.archive
  where scope = any($1) or scope in (select scope from shared)
  order by scope, name, change desc
)
select scope, name, false as archived from shared
union all
select scope, name, true as archived from latest where archived;
