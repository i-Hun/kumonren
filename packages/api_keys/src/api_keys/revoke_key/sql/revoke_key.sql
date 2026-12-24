-- A repeat changes nothing.
update api_keys.program_key
set revoked_at = coalesce(revoked_at, now())
where id = $1 and person_id = $2
returning revoked_at = now() as changed;
