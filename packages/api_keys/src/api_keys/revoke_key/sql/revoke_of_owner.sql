-- Every key that an owner has, also one that ended by itself.
update api_keys.program_key
set revoked_at = now()
where owner = $1 and revoked_at is null
returning id;
