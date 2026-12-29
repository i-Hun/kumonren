-- `asking_since` stays: nobody asks about this person again for a while.
update people.background_grant
set silent_at = clock_timestamp()
where person_id = $1 and sealed is not null and asking_since is not null;
