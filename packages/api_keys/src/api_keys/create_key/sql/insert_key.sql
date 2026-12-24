insert into api_keys.key (id, digest, owner, name, access, created_by, expires_at)
values ($1, $2, $3, $4, $5, $6, clock_timestamp() + make_interval(days => $7))
returning id, owner, name, access, created_by,
  floor(extract(epoch from created_at))::bigint as created_at,
  floor(extract(epoch from expires_at))::bigint as expires_at,
  revoked_at is null and expires_at > clock_timestamp() as live;
