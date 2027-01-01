-- An empty $2 leaves the refresh token as it is. Nothing when a newer token came
-- while the provider was asked with $3: then the turn is not this request's.
update people.browser_session
set
  asking_since = null,
  refresh_token = coalesce(nullif($2::bytea, ''::bytea), refresh_token)
where id = $1 and refresh_token = $3;
