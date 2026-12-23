-- Skills of other scopes that one of these scopes may use now. Squirrel takes
-- a column of a view for one that may be null, so the names come from the table.
select distinct a.scope, a.name
from skill_hub.access a
join skill_hub.shared s
  on s.scope = a.scope and s.name = a.name and s.with_scope = a.with_scope
where s.with_scope = any($1);
