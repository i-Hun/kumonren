-- The row stays without a token, so that no sign-in asks for a new one.
insert into people.background_grant as g (person_id, sealed)
values ($1, null)
on conflict (person_id) do update
set sealed = null, asking_since = null, silent_at = null;
