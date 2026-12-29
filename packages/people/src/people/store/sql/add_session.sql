-- An empty refresh token means that the provider gave none.
insert into people.browser_session (id, person_id, refresh_token)
values ($1, $2, nullif($3::bytea, ''::bytea));
