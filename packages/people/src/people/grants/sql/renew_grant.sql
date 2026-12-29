-- Nothing when the person withdrew the grant while the provider was asked.
update people.background_grant
set sealed = $2, asking_since = null, silent_at = null
where person_id = $1 and sealed is not null and asking_since is not null
returning true as renewed;
