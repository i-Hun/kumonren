-- One request at a time asks. One that died leaves the turn to the next after
-- $2 seconds, longer than any call to the provider lasts. A session that was
-- confirmed meanwhile needs no question.
update people.browser_session
set asking_since = clock_timestamp()
where id = $1
  and confirmed_at < clock_timestamp() - make_interval(secs => $3)
  and (
    asking_since is null
    or asking_since < clock_timestamp() - make_interval(secs => $2)
  )
returning true as mine;
