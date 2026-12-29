-- Only a time that is set gets older.
update people.background_grant
set
  asking_since = asking_since - make_interval(secs => $2),
  silent_at = silent_at - make_interval(secs => $3)
where person_id = $1;
