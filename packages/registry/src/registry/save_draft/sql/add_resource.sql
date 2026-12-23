-- The first draft creates the record. Two first drafts at the same moment
-- wait here for each other.
insert into registry.resource (scope, kind, name)
select $1::text, $2::text, $3::text
where $1 = any($4)
on conflict (scope, kind, name) do nothing;
