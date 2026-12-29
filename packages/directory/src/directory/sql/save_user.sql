insert into directory.entry
  (id, user_name, external_id, lookup, subject, name, active, shut)
values ($1, $2, nullif($3, ''), $4, nullif($5, ''), $6, $7, $8)
on conflict (id) do update
set
  user_name = excluded.user_name,
  external_id = excluded.external_id,
  lookup = excluded.lookup,
  subject = excluded.subject,
  name = excluded.name,
  active = excluded.active,
  shut = excluded.shut,
  removed = false;
