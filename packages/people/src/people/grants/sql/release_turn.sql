-- Nothing was asked, so the next caller may try at once.
update people.background_grant
set asking_since = null
where person_id = $1 and sealed = $2;
