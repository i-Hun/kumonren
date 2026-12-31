-- No row when the name is taken.
insert into models.provider
  (name, kind, address, region, project, sign_in, role, sealed_key, models)
values ($1, $2, $3, $4, $5, $6, $7, $8, $9)
on conflict (name) do nothing
returning revision;
