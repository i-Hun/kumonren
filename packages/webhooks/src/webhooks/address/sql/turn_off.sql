-- The program of this key hears nothing any more. The row is there afterwards in
-- any case, so whoever sets an address at the same moment waits for this change.
insert into webhooks.address (key_id, url, salt)
values ($1, null, null)
on conflict (key_id) do update
set url = null, salt = null;
