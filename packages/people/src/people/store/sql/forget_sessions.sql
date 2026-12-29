-- Sessions that are over and that no request will end any more.
delete from people.browser_session
where started_at < clock_timestamp() - make_interval(secs => $1)
  or seen_at < clock_timestamp() - make_interval(secs => $2)
returning person_id;
