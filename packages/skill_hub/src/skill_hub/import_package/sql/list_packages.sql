-- The newest imports of these scopes.
select id, scope, kind, url, commit_id, path, sha256, left_out::text as left_out,
  servers::text as servers, imported_by,
  imported_at at time zone 'utc' as imported_at
from skill_hub.package
where scope = any($1::text[])
order by imported_at desc, id
limit 100
