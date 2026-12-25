-- Sets where the program of a key hears of its turns, with a new secret.
insert into webhooks.address (key_id, url, salt)
values ($1, $2, $3)
on conflict (key_id) do update
set
  url = excluded.url,
  salt = excluded.salt,
  failing_since = null,
  paused_until = null;
