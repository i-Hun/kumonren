-- No row when somebody else changed or removed the provider.
update models.provider set
  kind = $3, address = $4, region = $5, project = $6, sign_in = $7,
  role = $8, sealed_key = $9, models = $10,
  revision = nextval('models.provider_revision'), changed_at = clock_timestamp()
where name = $1 and revision = $2
returning revision;
