-- Only the grant that was asked about: nothing when the person withdrew it or a
-- newer one came while the provider was asked.
update people.background_grant
set sealed = $2, asking_since = null, silent_at = null
where person_id = $1 and sealed = $3
returning true as renewed;
