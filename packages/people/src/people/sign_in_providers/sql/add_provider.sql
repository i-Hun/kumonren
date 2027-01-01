-- No row when the name or the issuer is taken.
insert into people.sign_in_provider (
  name, label, issuer, client_id, sealed_secret, scopes, params, required_claim,
  admits_everybody, enabled
)
values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
on conflict do nothing
returning revision;
