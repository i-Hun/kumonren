-- An empty id means every key of the owner, an empty owner too means all.
update api_keys.key
set revoked_at = clock_timestamp()
where revoked_at is null
  and ($1 = '' or id = $1)
  and ($2 = '' or owner = $2)
returning id;
