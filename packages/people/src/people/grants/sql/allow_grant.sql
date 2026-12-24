delete from people.background_grant where person_id = $1 and sealed is null;
