-- The next request of each open browser asks the provider: none may live on an
-- older word.
update people.browser_session
set confirmed_at = least(
  confirmed_at,
  clock_timestamp() - make_interval(secs => $2)
)
where person_id = $1;
