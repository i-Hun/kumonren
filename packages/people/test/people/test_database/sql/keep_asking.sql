-- A request that began to ask the provider so many seconds ago and died.
update people.browser_session
set asking_since = clock_timestamp() - make_interval(secs => $2)
where id = $1;
