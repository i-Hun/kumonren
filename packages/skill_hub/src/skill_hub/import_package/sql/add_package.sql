insert into skill_hub.package
  (id, scope, kind, url, commit_id, path, sha256, left_out, servers, imported_by)
values ($1, $2, $3, $4, $5, $6, $7, $8::text::jsonb, $9::text::jsonb, $10)
