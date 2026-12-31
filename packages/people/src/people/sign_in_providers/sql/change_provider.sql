-- No row when somebody else changed or removed the provider, or when the issuer
-- is another one: its people would become others.
update people.sign_in_provider set
  label = $4, client_id = $5, sealed_secret = $6, scopes = $7, params = $8,
  required_claim = $9, admits_everybody = $10, enabled = $11,
  revision = nextval('people.provider_revision'), changed_at = clock_timestamp()
where name = $1 and issuer = $2 and revision = $3
returning revision;
