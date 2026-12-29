-- After a restore: the backup does not know which keys were revoked since.
update api_keys.program_key
set revoked_at = now()
where revoked_at is null;
