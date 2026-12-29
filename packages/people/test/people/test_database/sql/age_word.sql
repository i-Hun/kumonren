update people.person
set confirmed_at = clock_timestamp() - make_interval(secs => $2)
where id = $1;
