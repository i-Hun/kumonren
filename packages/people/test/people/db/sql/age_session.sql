-- As if the session of this digest had begun, was last used and was confirmed so
-- many seconds ago.
update people.browser_session
set
  started_at = clock_timestamp() - make_interval(secs => $2),
  seen_at = clock_timestamp() - make_interval(secs => $3),
  confirmed_at = clock_timestamp() - make_interval(secs => $4)
where id = $1;
