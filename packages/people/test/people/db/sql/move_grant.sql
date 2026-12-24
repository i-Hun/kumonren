-- Somebody with the database puts the grant of one person at another.
update people.background_grant
set sealed = (select sealed from people.background_grant where person_id = $1)
where person_id = $2;
